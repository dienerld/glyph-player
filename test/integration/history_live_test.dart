import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/history_remote.dart';
import 'package:glyph_player/data/history_sync.dart';
import 'package:glyph_player/data/stream_entry.dart';
import '../data/history_sync_test.dart' show MemoryVault;

void main() {
  const path = String.fromEnvironment('GLYPH_SYNC_LIVE_SESSION');
  test(
    'two local SQLite replicas exchange checkpoints through the real managed service',
    () async {
      final config =
          jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
      final a = Db.memory(), b = Db.memory();
      for (final pair in [(a, 'provider-a'), (b, 'provider-b')]) {
        final run = pair.$1.beginRun();
        pair.$1.upsertBatch([
          StreamEntry(
            type: StreamType.movie,
            id: pair.$2,
            name: 'Live integration unique film (2026)',
            group: 'Filmes',
            logo: '',
            url: 'https://example.invalid/private',
          ),
        ], run);
        pair.$1.finishRun(run);
      }
      HistoryRemote remote() =>
          HistoryRemote(
              url: config['SUPABASE_URL'],
              publicKey: config['SUPABASE_PUBLISHABLE_KEY'],
              vault: MemoryVault(),
            )
            ..session = HistorySession.fromAuth(
              Map<String, dynamic>.from(config['session']),
            );
      final ra = remote(), rb = remote();
      a.enableHistory(ra.session!.userId);
      b.enableHistory(rb.session!.userId);
      final sa = HistorySync(a, ra, automatic: false),
          sb = HistorySync(b, rb, automatic: false);
      // Memory vault restore leaves explicitly supplied disposable sessions intact.
      await sa.initialize();
      await sb.initialize();
      try {
        a.saveProgress('movie', 'provider-a', 45000, 100000, DateTime(2026));
        await sa.sync();
        expect(sa.message, isNull);
        expect(a.historyOutbox, isEmpty);
        await sb.sync();
        expect(sb.message, isNull);
        expect(b.progressOf('movie', 'provider-b')!.positionMs, 45000);
        b.saveProgress('movie', 'provider-b', 20000, 100000, DateTime(2026));
        a.saveProgress('movie', 'provider-a', 70000, 100000, DateTime(2026));
        await sa.sync();
        await sb.sync();
        expect(b.historyConflicts, hasLength(1));
        await sb.resolve(b.historyConflicts.single.key, useCloud: false);
        await sa.sync();
        expect(a.progressOf('movie', 'provider-a')!.positionMs, 20000);
      } finally {
        sa.dispose();
        sb.dispose();
        a.close();
        b.close();
      }
    },
    skip: path.isEmpty
        ? 'Run tool/verify_history_sync.py --live-flutter with disposable sessions'
        : false,
  );
}
