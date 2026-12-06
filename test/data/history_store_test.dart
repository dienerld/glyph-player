import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/history_identity.dart';
import 'package:glyph_player/data/stream_entry.dart';

void seed(Db db, String id) {
  final run = db.beginRun();
  db.upsertBatch([
    StreamEntry(
      type: StreamType.movie,
      id: id,
      name: 'Filme (2020) [HD]',
      group: 'Filmes',
      logo: '',
      url: 'https://example.invalid/user/secret',
    ),
  ], run);
  db.finishRun(run);
}

void main() {
  test(
    'local by default; enabling backfills and coalesces progress without credentials',
    () {
      final db = Db.memory();
      seed(db, 'private-token');
      db.saveProgress('movie', 'private-token', 50000, 100000, DateTime(2026));
      expect(db.historyOutbox, isEmpty);
      db.enableHistory('account-a');
      expect(db.historyOutbox, hasLength(1));
      db.saveProgress('movie', 'private-token', 60000, 100000, DateTime(2026));
      expect(db.historyOutbox, hasLength(1));
      expect(db.historyOutbox.single['state']['position_ms'], 60000);
      expect(jsonEncode(db.historyOutbox), isNot(contains('secret')));
      expect(jsonEncode(db.historyOutbox), isNot(contains('private-token')));
      expect(() => db.enableHistory('account-b'), throwsStateError);
      db.close();
    },
  );
  test(
    'ACK never drops newer local changes, and advances their own base revision',
    () {
      final db = Db.memory();
      seed(db, 'a');
      db.enableHistory('account');
      db.saveProgress('movie', 'a', 50000, 100000, DateTime(2026));
      final sent = db.historyOutbox.single;
      db.saveProgress('movie', 'a', 60000, 100000, DateTime(2026));
      final row = HistoryRecord(
        key: sent['content_key'],
        identity: HistoryIdentity.fromJson(sent['descriptor']),
        state: Map<String, dynamic>.from(sent['state']),
        revision: 1,
      );
      db.ackHistory(sent, {'outcome': 'applied', 'row': row.toJson()});
      expect(db.historyOutbox, hasLength(1));
      expect(db.historyOutbox.single['expected_revision'], 1);
      expect(db.historyOutbox.single['state']['position_ms'], 60000);
      db.close();
    },
  );
  test(
    'different provider ids restore remotely without feedback; conflicts preserve local progress',
    () {
      final a = Db.memory(), b = Db.memory();
      seed(a, 'a');
      seed(b, 'other-id');
      a.enableHistory('account');
      b.enableHistory('account');
      a.saveProgress('movie', 'a', 50000, 100000, DateTime(2026));
      final sent = a.historyOutbox.single;
      final record = HistoryRecord(
        key: sent['content_key'],
        identity: HistoryIdentity.fromJson(sent['descriptor']),
        state: Map<String, dynamic>.from(sent['state']),
        revision: 1,
      );
      b.receiveHistory([record], [], 1);
      expect(b.progressOf('movie', 'other-id')!.positionMs, 50000);
      expect(b.historyOutbox, isEmpty);
      b.saveProgress('movie', 'other-id', 60000, 100000, DateTime(2026));
      final pending = b.historyOutbox.single;
      final remote = HistoryRecord(
        key: record.key,
        identity: record.identity,
        state: {...record.state, 'position_ms': 70000},
        revision: 2,
      );
      b.ackHistory(pending, {'outcome': 'conflict', 'row': remote.toJson()});
      expect(b.progressOf('movie', 'other-id')!.positionMs, 60000);
      expect(b.historyConflicts, hasLength(1));
      b.resolveHistoryConflict(record.key, useCloud: true);
      expect(b.progressOf('movie', 'other-id')!.positionMs, 70000);
      expect(b.historyOutbox, isEmpty);
      a.close();
      b.close();
    },
  );
  test('active playback does not inherit another device revision silently', () {
    final db = Db.memory();
    seed(db, 'a');
    db.enableHistory('account');
    db.beginHistoryPlayback('movie', 'a');
    final identity = HistoryIdentity.of(db.channels('movie', 'Filmes').single);
    final record = HistoryRecord(
      key: identity.key,
      identity: identity,
      state: {
        'position_ms': 70000,
        'duration_ms': 100000,
        'finished': false,
        'hidden': false,
        'played_at': 1000,
      },
      revision: 1,
    );
    db.receiveHistory([record], [], 1);
    expect(db.progressOf('movie', 'a'), isNull);
    db.saveProgress('movie', 'a', 30000, 100000, DateTime(2026));
    expect(db.historyOutbox.single['expected_revision'], 0);
    db.endHistoryPlayback('movie', 'a');
    db.close();
  });
  test(
    'series visibility follows the latest server revision, not episode order or old clocks',
    () {
      final a = Db.memory(), b = Db.memory();
      for (final db in [a, b]) {
        final run = db.beginRun();
        db.upsertBatch([
          for (final ep in [1, 2])
            StreamEntry(
              type: StreamType.series,
              id: 'e$ep',
              name: 'Serie (2020) S01E0$ep',
              seriesName: 'Serie (2020)',
              season: 1,
              episode: ep,
              group: 'Series',
              logo: '',
              url: 'https://example.invalid/private',
            ),
        ], run);
        db.finishRun(run);
        db.enableHistory('user');
      }
      a.saveProgress('series', 'e1', 40000, 100000, DateTime(2026, 1, 2));
      a.saveProgress('series', 'e2', 30000, 100000, DateTime(2026, 1, 1));
      a.hideSeries('Series', 'Serie (2020)', DateTime(2026, 1, 3));
      final records = [
        for (var i = 0; i < a.historyOutbox.length; i++)
          HistoryRecord(
            key: a.historyOutbox[i]['content_key'],
            identity: HistoryIdentity.fromJson(
              a.historyOutbox[i]['descriptor'],
            ),
            state: Map<String, dynamic>.from(a.historyOutbox[i]['state']),
            revision: i + 1,
          ),
      ];
      b.receiveHistory(records, [], 2);
      expect(b.continueSeries(), isEmpty);
      final next = HistoryRecord(
        key: records.first.key,
        identity: records.first.identity,
        state: {
          ...records.first.state,
          'hidden': false,
          'played_at': DateTime(2026, 1, 4).millisecondsSinceEpoch,
        },
        revision: 3,
      );
      b.receiveHistory([next], [], 3);
      b.reapplyHistory();
      expect(b.continueSeries(), hasLength(1));
      a.close();
      b.close();
    },
  );
  test(
    'missing year is kept separate until an account association is confirmed',
    () {
      final a = Db.memory(), b = Db.memory();
      for (final pair in [(a, 'a'), (b, 'b')]) {
        final run = pair.$1.beginRun();
        pair.$1.upsertBatch([
          StreamEntry(
            type: StreamType.movie,
            id: pair.$2,
            name: 'Sem Ano',
            group: 'Filmes',
            logo: '',
            url: 'private',
          ),
        ], run);
        pair.$1.finishRun(run);
        pair.$1.enableHistory('user');
      }
      a.saveProgress('movie', 'a', 40000, 100000, DateTime(2026));
      final event = a.historyOutbox.single;
      expect(event['content_key'], startsWith('unmatched:'));
      final record = HistoryRecord(
        key: event['content_key'],
        identity: HistoryIdentity.fromJson(event['descriptor']),
        state: Map<String, dynamic>.from(event['state']),
        revision: 1,
      );
      b.receiveHistory([record], [], 1);
      expect(b.progressOf('movie', 'b'), isNull);
      b.receiveHistory([], [
        {
          'fingerprint': record.identity.fingerprint,
          'content_key': record.key,
          'descriptor': record.identity.toJson(),
        },
      ], 1);
      expect(b.progressOf('movie', 'b')!.positionMs, 40000);
      a.close();
      b.close();
    },
  );
  test('canonical remapping cannot leave an orphan pending event behind', () {
    final db = Db.memory();
    final run = db.beginRun();
    db.upsertBatch([
      for (final name in ['A', 'B'])
        StreamEntry(
          type: StreamType.movie,
          id: name,
          name: '$name (2020)',
          group: 'Filmes',
          logo: '',
          url: 'private',
        ),
    ], run);
    db.finishRun(run);
    db.enableHistory('user');
    db.saveProgress('movie', 'A', 40000, 100000, DateTime(2026));
    db.saveProgress('movie', 'B', 50000, 100000, DateTime(2026));
    final sent = db.historyOutbox.first, canonical = db.historyOutbox.last;
    final remote = HistoryRecord(
      key: canonical['content_key'],
      identity: HistoryIdentity.fromJson(canonical['descriptor']),
      state: {
        ...Map<String, dynamic>.from(canonical['state']),
        'position_ms': 70000,
      },
      revision: 1,
    );
    db.ackHistory(sent, {'outcome': 'conflict', 'row': remote.toJson()});
    expect(db.historyOutbox, hasLength(1));
    expect(db.historyOutbox.single['content_key'], remote.key);
    db.resolveHistoryConflict(remote.key, useCloud: true);
    expect(db.historyOutbox, isEmpty);
    expect(db.progressOf('movie', 'A')!.positionMs, 70000);
    expect(db.progressOf('movie', 'B')!.positionMs, 70000);
    db.close();
  });
  test('reused provider id cannot transfer progress to a different movie', () {
    final db = Db.memory();
    seed(db, 'reused');
    db.enableHistory('user');
    db.saveProgress('movie', 'reused', 50000, 100000, DateTime(2026));
    final old = db.historyOutbox.single;
    final run = db.beginRun();
    db.upsertBatch([
      StreamEntry(
        type: StreamType.movie,
        id: 'reused',
        name: 'Outro Filme (2022)',
        group: 'Filmes',
        logo: '',
        url: 'private',
      ),
    ], run);
    db.finishRun(run);
    db.reapplyHistory();
    expect(db.progressOf('movie', 'reused'), isNull);
    expect(
      db.historyOutbox.any(
        (event) => event['content_key'] == old['content_key'],
      ),
      isTrue,
    );
    expect(db.detachedHistory.single.positionMs, 50000);
    db.saveProgress('movie', 'reused', 30000, 100000, DateTime(2026));
    expect(db.historyOutbox, hasLength(2));
    expect(
      db.historyOutbox.map((event) => event['content_key']).toSet(),
      hasLength(2),
    );
    db.close();
  });
  test(
    'a paused checkpoint cannot keep writing or conflict with a handoff until playback moves',
    () {
      final db = Db.memory();
      seed(db, 'a');
      db.enableHistory('user');
      db.saveProgress('movie', 'a', 45000, 100000, DateTime(2026));
      final sent = db.historyOutbox.single;
      final first = HistoryRecord(
        key: sent['content_key'],
        identity: HistoryIdentity.fromJson(sent['descriptor']),
        state: Map<String, dynamic>.from(sent['state']),
        revision: 1,
      );
      db.ackHistory(sent, {'outcome': 'applied', 'row': first.toJson()});
      db.beginHistoryPlayback('movie', 'a');
      db.saveProgress('movie', 'a', 45000, 100000, DateTime(2026, 1, 2));
      expect(db.historyOutbox, isEmpty);
      final later = HistoryRecord(
        key: first.key,
        identity: first.identity,
        state: {...first.state, 'position_ms': 70000},
        revision: 2,
      );
      db.receiveHistory([later], [], 2);
      db.saveProgress('movie', 'a', 45000, 100000, DateTime(2026, 1, 3));
      expect(db.historyOutbox, isEmpty);
      db.saveProgress('movie', 'a', 46000, 100000, DateTime(2026, 1, 4));
      expect(db.historyOutbox.single['expected_revision'], 1);
      db.endHistoryPlayback('movie', 'a');
      db.close();
    },
  );
  test(
    'closing an unchanged paused session adopts the cached remote checkpoint',
    () {
      final db = Db.memory();
      seed(db, 'a');
      db.enableHistory('user');
      db.saveProgress('movie', 'a', 45000, 100000, DateTime(2026));
      final sent = db.historyOutbox.single;
      final first = HistoryRecord(
        key: sent['content_key'],
        identity: HistoryIdentity.fromJson(sent['descriptor']),
        state: Map<String, dynamic>.from(sent['state']),
        revision: 1,
      );
      db.ackHistory(sent, {'outcome': 'applied', 'row': first.toJson()});
      db.beginHistoryPlayback('movie', 'a');
      final remote = HistoryRecord(
        key: first.key,
        identity: first.identity,
        state: {...first.state, 'position_ms': 70000},
        revision: 2,
      );
      db.receiveHistory([remote], [], 2);
      db.saveProgress('movie', 'a', 45000, 100000, DateTime(2026, 1, 2));
      db.endHistoryPlayback('movie', 'a');
      expect(db.historyOutbox, isEmpty);
      expect(db.progressOf('movie', 'a')!.positionMs, 70000);
      db.close();
    },
  );
  test(
    'offline quality variants resume the same pending checkpoint without generating another event',
    () {
      final db = Db.memory();
      final run = db.beginRun();
      db.upsertBatch([
        for (final quality in ['HD', '4K'])
          StreamEntry(
            type: StreamType.movie,
            id: quality,
            name: 'Filme (2020) [$quality]',
            group: 'Filmes',
            logo: '',
            url: 'private',
          ),
      ], run);
      db.finishRun(run);
      db.enableHistory('user');
      db.saveProgress('movie', 'HD', 45000, 100000, DateTime(2026));
      final event = db.historyOutbox.single['event_id'];
      db.beginHistoryPlayback('movie', '4K');
      expect(db.progressOf('movie', '4K')!.positionMs, 45000);
      db.saveProgress('movie', '4K', 45000, 100000, DateTime(2026, 1, 2));
      expect(db.historyOutbox.single['event_id'], event);
      db.endHistoryPlayback('movie', '4K');
      db.close();
    },
  );
}
