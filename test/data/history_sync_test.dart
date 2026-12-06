import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/history_identity.dart';
import 'package:glyph_player/data/history_remote.dart';
import 'package:glyph_player/data/history_sync.dart';
import 'package:glyph_player/data/stream_entry.dart';

class MemoryVault implements HistoryVault {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String text) async {
    value = text;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

class Server {
  final rows = <String, Map<String, HistoryRecord>>{};
  final aliases = <String, Map<String, Map<String, dynamic>>>{};
  final events = <String, Map<String, Map<String, dynamic>>>{};
  final revisions = <String, int>{};
}

class FakeRemote extends HistoryRemote {
  FakeRemote(this.server, this.owner)
    : super(
        url: 'https://example.supabase.co',
        publicKey: 'public-test-key',
        vault: MemoryVault(),
      ) {
    session = HistorySession(
      userId: owner,
      email: 'example@example.invalid',
      accessToken: 'test-access',
      refreshToken: 'test-refresh',
      expiresAt: DateTime(2100),
    );
  }
  final Server server;
  final String owner;
  bool offline = false;
  @override
  Future<void> restore() async {}
  void check() {
    if (offline) throw const HistorySyncFailure('offline');
  }

  @override
  Future<Map<String, dynamic>> pull(int cursor) async {
    check();
    final rows =
        (server.rows[owner]?.values ?? <HistoryRecord>[])
            .where((r) => r.revision > cursor)
            .toList()
          ..sort((a, b) => a.revision.compareTo(b.revision));
    return {
      'items': rows.map((r) => r.toJson()).toList(),
      'aliases': server.aliases[owner]?.values.toList() ?? [],
      'head': server.revisions[owner] ?? 0,
    };
  }

  @override
  Future<Map<String, dynamic>> push(Map<String, dynamic> event) async {
    check();
    final seen = server.events.putIfAbsent(owner, () => {});
    if (seen.containsKey(event['event_id'])) return seen[event['event_id']]!;
    final identity = HistoryIdentity.fromJson(
      Map<String, dynamic>.from(event['descriptor']),
    );
    final aliases = server.aliases.putIfAbsent(owner, () => {});
    final key =
        aliases[identity.fingerprint]?['content_key'] ?? event['content_key'];
    final rows = server.rows.putIfAbsent(owner, () => {});
    final previous = rows[key];
    if ((previous?.revision ?? 0) != event['expected_revision']) {
      return {'outcome': 'conflict', 'row': previous!.toJson()};
    }
    final revision = (server.revisions[owner] ?? 0) + 1;
    server.revisions[owner] = revision;
    final record = HistoryRecord(
      key: key,
      identity: previous?.identity ?? identity,
      state: Map<String, dynamic>.from(event['state']),
      revision: revision,
    );
    rows[key] = record;
    if (identity.metadataComplete) {
      aliases[identity.fingerprint] = {
        'fingerprint': identity.fingerprint,
        'content_key': key,
        'descriptor': identity.toJson(),
      };
    }
    final result = {'outcome': 'applied', 'row': record.toJson()};
    seen[event['event_id']] = result;
    return result;
  }

  @override
  Future<HistoryRecord> link(
    HistoryIdentity identity,
    String target,
    String expected, {
    String? sourceKey,
  }) async {
    check();
    final aliases = server.aliases.putIfAbsent(owner, () => {});
    final old =
        aliases[identity.fingerprint]?['content_key'] ?? identity.fingerprint;
    if (old != expected) throw const HistorySyncFailure('association changed');
    final rows = server.rows.putIfAbsent(owner, () => {});
    final existing = rows[target];
    final source = rows[old] ?? rows[sourceKey];
    final revision = (server.revisions[owner] ?? 0) + 1;
    server.revisions[owner] = revision;
    final record = HistoryRecord(
      key: target,
      identity: existing?.identity ?? identity,
      state:
          existing?.state ??
          source?.state ??
          {
            'position_ms': 0,
            'duration_ms': 0,
            'played_at': 0,
            'hidden': false,
            'finished': false,
          },
      revision: revision,
    );
    rows[target] = record;
    aliases[identity.fingerprint] = {
      'fingerprint': identity.fingerprint,
      'content_key': target,
      'descriptor': identity.toJson(),
    };
    return record;
  }
}

void seed(Db db, String id, {String name = 'Filme (2020)'}) {
  final run = db.beginRun();
  db.upsertBatch([
    StreamEntry(
      type: StreamType.movie,
      id: id,
      name: name,
      group: 'Filmes',
      logo: '',
      url: 'https://example.invalid/private/$id',
    ),
  ], run);
  db.finishRun(run);
}

Future<HistorySync> start(Db db, FakeRemote remote) async {
  db.enableHistory(remote.owner);
  final sync = HistorySync(db, remote, automatic: false);
  await sync.initialize();
  return sync;
}

void main() {
  test(
    'offline progress survives restart and resumes on a different provider id',
    () async {
      final tmp = await Directory.systemTemp.createTemp('glyph-sync');
      final server = Server();
      var a = Db.open('${tmp.path}/a.db');
      seed(a, 'token-a');
      var remote = FakeRemote(server, 'user');
      var sync = await start(a, remote);
      remote.offline = true;
      a.saveProgress('movie', 'token-a', 45000, 100000, DateTime(2026));
      await sync.sync();
      expect(a.historyOutbox, hasLength(1));
      sync.dispose();
      a.close();
      a = Db.open('${tmp.path}/a.db');
      remote = FakeRemote(server, 'user');
      sync = await start(a, remote);
      await sync.sync();
      expect(a.historyOutbox, isEmpty);
      final b = Db.memory();
      seed(b, 'different-provider');
      final sb = await start(b, FakeRemote(server, 'user'));
      await sb.sync();
      expect(b.progressOf('movie', 'different-provider')!.positionMs, 45000);
      expect(b.historyOutbox, isEmpty);
      sync.dispose();
      sb.dispose();
      a.close();
      b.close();
      await tmp.delete(recursive: true);
    },
  );
  test(
    'stale offline session becomes a conflict; choosing local allows a backward seek',
    () async {
      final server = Server(), a = Db.memory(), b = Db.memory();
      seed(a, 'a');
      seed(b, 'b');
      final ra = FakeRemote(server, 'user'), rb = FakeRemote(server, 'user');
      final sa = await start(a, ra), sb = await start(b, rb);
      a.saveProgress('movie', 'a', 50000, 100000, DateTime(2026));
      await sa.sync();
      await sb.sync();
      rb.offline = true;
      b.saveProgress('movie', 'b', 20000, 100000, DateTime(2026));
      a.saveProgress('movie', 'a', 80000, 100000, DateTime(2026));
      await sa.sync();
      rb.offline = false;
      await sb.sync();
      expect(b.historyConflicts, hasLength(1));
      expect(b.progressOf('movie', 'b')!.positionMs, 20000);
      await sb.resolve(b.historyConflicts.single.key, useCloud: false);
      expect(b.historyOutbox, isEmpty);
      await sa.sync();
      expect(a.progressOf('movie', 'a')!.positionMs, 20000);
      sa.dispose();
      sb.dispose();
      a.close();
      b.close();
    },
  );
  test(
    'account isolation, hidden Continue state, and learned names are reused',
    () async {
      final server = Server(),
          a = Db.memory(),
          b = Db.memory(),
          other = Db.memory();
      seed(a, 'a');
      seed(b, 'b', name: 'Outro Nome (2020)');
      seed(other, 'c');
      final sa = await start(a, FakeRemote(server, 'user')),
          sb = await start(b, FakeRemote(server, 'user')),
          sc = await start(other, FakeRemote(server, 'other'));
      a.saveProgress('movie', 'a', 50000, 100000, DateTime(2026));
      a.hideContinue('movie', 'a', DateTime(2026, 1, 2));
      await sa.sync();
      await sc.sync();
      expect(other.progressOf('movie', 'c'), isNull);
      await sb.sync();
      expect(b.progressOf('movie', 'b'), isNull);
      final record = b.historyRecords.single,
          local = HistoryIdentity.of(b.channels('movie', 'Filmes').single);
      server.aliases['user']![local.fingerprint] = {
        'fingerprint': local.fingerprint,
        'content_key': record.key,
        'descriptor': local.toJson(),
      };
      await sb.sync();
      expect(b.progressOf('movie', 'b')!.positionMs, 50000);
      expect(b.continueWatching(), isEmpty);
      expect(
        jsonEncode(
          server.rows.map(
            (k, v) => MapEntry(k, v.map((key, r) => MapEntry(key, r.toJson()))),
          ),
        ),
        isNot(contains('private')),
      );
      sa.dispose();
      sb.dispose();
      sc.dispose();
      a.close();
      b.close();
      other.close();
    },
  );
  test('a restored session cannot enable uploads without activation', () async {
    final db = Db.memory(), server = Server();
    seed(db, 'a');
    db.saveProgress('movie', 'a', 45000, 100000, DateTime(2026));
    final sync = HistorySync(db, FakeRemote(server, 'user'), automatic: false);
    await sync.initialize();
    await sync.sync();
    expect(db.historyEnabled, isFalse);
    expect(server.rows, isEmpty);
    await sync.activate();
    expect(db.historyEnabled, isTrue);
    expect(server.rows['user'], hasLength(1));
    sync.dispose();
    db.close();
  });
}
