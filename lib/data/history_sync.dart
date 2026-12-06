import 'dart:async';
import 'package:flutter/foundation.dart';
import 'database.dart';
import 'history_identity.dart';
import 'history_remote.dart';

class HistorySync extends ChangeNotifier {
  HistorySync(this.db, this.remote, {this.onChanged, this.automatic = true});
  final Db db;
  final HistoryRemote remote;
  final VoidCallback? onChanged;
  final bool automatic;
  Timer? _timer;
  Future<void>? _running;
  bool _disposed = false;
  int _generation = 0;
  bool ready = false;
  String? message;
  DateTime? lastSync;
  bool get busy => _running != null;
  bool get configured => remote.configured;
  HistorySession? get session => remote.session;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    try {
      await remote.restore();
      if (_disposed) return;
      if (session != null &&
          db.historyOwner != null &&
          db.historyOwner != session!.userId) {
        await remote.signOut();
        message = 'Entre com a conta vinculada a este histórico.';
      }
    } catch (_) {
      message = 'Não foi possível abrir a sessão no cofre do sistema.';
    }
    if (_disposed) return;
    if (session != null &&
        db.historyEnabled &&
        db.historyOwner == session!.userId) {
      db.reapplyHistory();
      onChanged?.call();
    }
    ready = true;
    _notify();
    if (automatic && configured && session != null && db.historyEnabled) {
      _timer = Timer.periodic(const Duration(seconds: 30), (_) => sync());
      unawaited(sync());
    }
  }

  Future<void> requestCode(String email) => remote.requestCode(email);
  Future<void> signIn(String email, String code) async {
    await remote.verifyCode(email, code);
    await activate();
  }

  Future<void> activate() async {
    if (session == null) throw const HistorySyncFailure('Entre novamente.');
    try {
      db.enableHistory(session!.userId);
    } catch (_) {
      await remote.signOut();
      rethrow;
    }
    db.reapplyHistory();
    onChanged?.call();
    message = null;
    if (automatic && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 30), (_) => sync());
    }
    _notify();
    await sync();
  }

  Future<void> signOut() async {
    _generation++;
    db.disableHistory();
    final task = remote.signOut();
    _notify();
    await task;
    _notify();
  }

  Future<void> sync() {
    if (_disposed || !ready || !db.historyEnabled || session == null) {
      return Future.value();
    }
    if (_running != null) return _running!;
    final generation = _generation, owner = session!.userId;
    if (db.historyOwner != owner) return Future.value();
    final task = _synchronize(generation, owner);
    _running = task;
    _notify();
    return task.whenComplete(() {
      if (identical(_running, task)) {
        _running = null;
        _notify();
      }
    });
  }

  void _check(int generation, String owner) {
    if (_disposed ||
        generation != _generation ||
        !db.historyEnabled ||
        session?.userId != owner) {
      throw const HistorySyncFailure('Sincronização interrompida.');
    }
  }

  Future<void> _synchronize(int generation, String owner) async {
    try {
      var changed = false;
      for (var page = 0; page < 25; page++) {
        final response = await remote.pull(db.historyCursor);
        _check(generation, owner);
        final records = (response['items'] as List)
            .map((r) => HistoryRecord.fromJson(Map<String, dynamic>.from(r)))
            .toList();
        final aliases = (response['aliases'] as List)
            .map((r) => Map<String, dynamic>.from(r))
            .toList();
        final cursor = records.isEmpty
            ? db.historyCursor
            : records.last.revision;
        changed = db.receiveHistory(records, aliases, cursor) || changed;
        if (records.length < 200 ||
            cursor >= (response['head'] as num).toInt()) {
          break;
        }
      }
      final conflicts = db.historyConflicts.map((r) => r.key).toSet();
      for (final event in db.historyOutbox.take(100)) {
        if (conflicts.contains(event['content_key']) ||
            !db.historyOutbox.any(
              (pending) => pending['event_id'] == event['event_id'],
            )) {
          continue;
        }
        final response = await remote.push(event);
        _check(generation, owner);
        db.ackHistory(event, response);
        if (response['outcome'] == 'conflict') {
          conflicts.add(response['row']['content_key'] as String);
        }
        changed = true;
      }
      _check(generation, owner);
      lastSync = DateTime.now();
      message = null;
      if (changed) onChanged?.call();
    } on HistorySyncFailure catch (e) {
      if (!_disposed && generation == _generation) message = e.message;
    } catch (_) {
      if (!_disposed && generation == _generation) {
        message =
            'A sincronização falhou. As alterações locais serão tentadas novamente.';
      }
    }
    _notify();
  }

  Future<void> resolve(String key, {required bool useCloud}) async {
    db.resolveHistoryConflict(key, useCloud: useCloud);
    onChanged?.call();
    _notify();
    await sync();
  }

  Future<void> associate(
    Channel item,
    HistoryIdentity identity,
    String target, {
    required bool useCloud,
  }) async {
    if (busy) await _running;
    final generation = _generation, owner = session?.userId;
    if (owner == null) throw const HistorySyncFailure('Entre novamente.');
    final expected =
        db.historyAliasTarget(identity.fingerprint) ?? identity.fingerprint;
    final record = await remote.link(
      identity,
      target,
      expected,
      sourceKey: db.historyItemKey(item),
    );
    _check(generation, owner);
    db.linkHistoryItem(item, record, useCloud: useCloud);
    onChanged?.call();
    _notify();
    await sync();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    remote.close();
    super.dispose();
  }
}
