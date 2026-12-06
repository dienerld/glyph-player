import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'history_identity.dart';

class HistorySyncFailure implements Exception {
  const HistorySyncFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract class HistoryVault {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureHistoryVault implements HistoryVault {
  const SecureHistoryVault();
  static const _storage = FlutterSecureStorage();
  static const _key = 'glyph_history_session_v1';
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class HistorySession {
  HistorySession({
    required this.userId,
    required this.email,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });
  final String userId, email, accessToken, refreshToken;
  final DateTime expiresAt;
  factory HistorySession.fromAuth(Map<String, dynamic> json) => HistorySession(
    userId: json['user']['id'] as String,
    email: json['user']['email'] as String? ?? '',
    accessToken: json['access_token'] as String,
    refreshToken: json['refresh_token'] as String,
    expiresAt: DateTime.fromMillisecondsSinceEpoch(
      ((json['expires_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch ~/ 1000 +
                  (json['expires_in'] as num).toInt()) *
          1000,
    ),
  );
  factory HistorySession.fromJson(Map<String, dynamic> json) => HistorySession(
    userId: json['user_id'],
    email: json['email'],
    accessToken: json['access_token'],
    refreshToken: json['refresh_token'],
    expiresAt: DateTime.fromMillisecondsSinceEpoch(json['expires_at']),
  );
  Map<String, dynamic> toJson() => {
    'user_id': userId,
    'email': email,
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_at': expiresAt.millisecondsSinceEpoch,
  };
}

/// Uses Supabase's documented Auth and PostgREST APIs. Administrative keys are
/// never used by this client. The public project key is supplied at build time.
class HistoryRemote {
  HistoryRemote({
    required this.url,
    required this.publicKey,
    required this.vault,
    http.Client? client,
  }) : client = client ?? http.Client();
  final String url, publicKey;
  final HistoryVault vault;
  final http.Client client;
  HistorySession? session;
  Future<void>? _refreshing;
  bool get configured {
    final uri = Uri.tryParse(url);
    return publicKey.isNotEmpty &&
        uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        uri.query.isEmpty &&
        uri.fragment.isEmpty &&
        (uri.path.isEmpty || uri.path == '/');
  }

  Future<void> restore() async {
    if (!configured) return;
    final saved = await vault.read();
    if (saved == null) return;
    try {
      final json = jsonDecode(saved) as Map<String, dynamic>;
      if (json['project'] != url) return;
      session = HistorySession.fromJson(json);
    } on FormatException {
      await vault.clear();
    }
  }

  Future<void> _save(HistorySession value) async {
    await vault.write(jsonEncode({...value.toJson(), 'project': url}));
    session = value;
  }

  Future<dynamic> _request(
    String path,
    Map<String, dynamic> body, {
    String? token,
  }) async {
    if (!configured) {
      throw const HistorySyncFailure(
        'A sincronização não foi configurada nesta compilação.',
      );
    }
    try {
      final response = await client
          .post(
            Uri.parse('$url/$path'),
            headers: {
              'apikey': publicKey,
              'Content-Type': 'application/json',
              if (token != null) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 429) {
          throw const HistorySyncFailure(
            'Muitas tentativas. Aguarde antes de tentar novamente.',
          );
        }
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw const HistorySyncFailure(
            'Sessão inválida ou acesso recusado. Entre novamente.',
          );
        }
        if (path.startsWith('auth/')) {
          throw const HistorySyncFailure(
            'Não foi possível autenticar. Confira o código e tente novamente.',
          );
        }
        throw const HistorySyncFailure(
          'Não foi possível sincronizar. Seu histórico continua salvo neste dispositivo.',
        );
      }
      return response.body.isEmpty ? null : jsonDecode(response.body);
    } on HistorySyncFailure {
      rethrow;
    } catch (_) {
      throw const HistorySyncFailure(
        'Sem conexão com a nuvem. Seu histórico continua salvo neste dispositivo.',
      );
    }
  }

  Future<void> requestCode(String email) async {
    await _request('auth/v1/otp', {'email': email.trim(), 'create_user': true});
  }

  Future<void> verifyCode(String email, String code) async {
    final result = await _request('auth/v1/verify', {
      'email': email.trim(),
      'token': code.trim(),
      'type': 'email',
    });
    await _save(HistorySession.fromAuth(Map<String, dynamic>.from(result)));
  }

  Future<void> ensureSession() async {
    final current = session;
    if (current == null) {
      throw const HistorySyncFailure('Entre na sua conta para sincronizar.');
    }
    if (current.expiresAt.isAfter(
      DateTime.now().add(const Duration(minutes: 1)),
    )) {
      return;
    }
    if (_refreshing != null) return _refreshing;
    final refreshing = () async {
      final result = await _request('auth/v1/token?grant_type=refresh_token', {
        'refresh_token': current.refreshToken,
      });
      // Signing out while this request runs must not restore a removed session.
      if (identical(session, current)) {
        await _save(HistorySession.fromAuth(Map<String, dynamic>.from(result)));
      }
    }();
    _refreshing = refreshing;
    try {
      await refreshing;
    } finally {
      _refreshing = null;
    }
    if (session == null) throw const HistorySyncFailure('Entre novamente.');
  }

  Future<void> signOut() async {
    final old = session;
    session = null;
    await vault.clear();
    if (old != null) {
      try {
        await _request(
          'auth/v1/logout?scope=local',
          {},
          token: old.accessToken,
        );
      } catch (_) {
        /* local logout works offline */
      }
    }
  }

  Future<Map<String, dynamic>> rpc(
    String name,
    Map<String, dynamic> body,
  ) async {
    await ensureSession();
    return Map<String, dynamic>.from(
      await _request('rest/v1/rpc/$name', body, token: session!.accessToken),
    );
  }

  Future<Map<String, dynamic>> pull(int cursor) =>
      rpc('glyph_pull', {'p_after': cursor});
  Future<Map<String, dynamic>> push(Map<String, dynamic> event) =>
      rpc('glyph_push', {
        'p_event_id': event['event_id'],
        'p_content_key': event['content_key'],
        'p_expected_revision': event['expected_revision'],
        'p_descriptor': event['descriptor'],
        'p_state': event['state'],
        'p_can_match': HistoryIdentity.fromJson(
          Map<String, dynamic>.from(event['descriptor']),
        ).metadataComplete,
        'p_fingerprint': HistoryIdentity.fromJson(
          Map<String, dynamic>.from(event['descriptor']),
        ).fingerprint,
      });
  Future<HistoryRecord> link(
    HistoryIdentity identity,
    String target,
    String expected, {
    String? sourceKey,
  }) async => HistoryRecord.fromJson(
    await rpc('glyph_link', {
      'p_fingerprint': identity.fingerprint,
      'p_target': target,
      'p_descriptor': identity.toJson(),
      'p_expected': expected,
      'p_source_key': sourceKey,
    }),
  );
  void close() => client.close();
}
