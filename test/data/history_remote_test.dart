import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:glyph_player/data/history_remote.dart';
import 'history_sync_test.dart' show MemoryVault;

void main() {
  test(
    'OTP, secure session persistence and RPC transport keep auth out of payloads',
    () async {
      final vault = MemoryVault();
      final sent = <http.Request>[];
      final remote = HistoryRemote(
        url: 'https://example.supabase.co',
        publicKey: 'public-key',
        vault: vault,
        client: MockClient((r) async {
          sent.add(r);
          if (r.url.path.endsWith('/verify')) {
            return http.Response(
              jsonEncode({
                'user': {'id': 'account', 'email': 'a@example.invalid'},
                'access_token': 'secret-access',
                'refresh_token': 'secret-refresh',
                'expires_in': 3600,
              }),
              200,
            );
          }
          if (r.url.path.endsWith('/glyph_pull')) {
            return http.Response('{"items":[],"aliases":[],"head":0}', 200);
          }
          return http.Response('{}', 200);
        }),
      );
      await remote.requestCode('a@example.invalid');
      await remote.verifyCode('a@example.invalid', '123456');
      expect(vault.value, contains('secret-refresh'));
      await remote.pull(0);
      final rpc = sent.last;
      expect(rpc.headers['Authorization'], 'Bearer secret-access');
      expect(rpc.body, isNot(contains('secret')));
      await remote.signOut();
      expect(vault.value, isNull);
      expect(remote.session, isNull);
      expect(sent.last.url.query, 'scope=local');
      remote.close();
    },
  );
  test(
    'expired session is refreshed once, and network failures never expose responses',
    () async {
      var refreshes = 0;
      final remote = HistoryRemote(
        url: 'https://example.supabase.co',
        publicKey: 'public-key',
        vault: MemoryVault(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/token')) {
            refreshes++;
            return http.Response(
              jsonEncode({
                'user': {'id': 'account', 'email': 'a@example.invalid'},
                'access_token': 'new-access',
                'refresh_token': 'new-refresh',
                'expires_in': 3600,
              }),
              200,
            );
          }
          return http.Response('private-server-response', 503);
        }),
      );
      remote.session = HistorySession(
        userId: 'account',
        email: 'a@example.invalid',
        accessToken: 'old',
        refreshToken: 'refresh',
        expiresAt: DateTime(2000),
      );
      await Future.wait([remote.ensureSession(), remote.ensureSession()]);
      expect(refreshes, 1);
      await expectLater(
        remote.pull(0),
        throwsA(
          isA<HistorySyncFailure>().having(
            (e) => e.message,
            'safe message',
            isNot(contains('private-server-response')),
          ),
        ),
      );
      remote.close();
    },
  );
}
