import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/history_identity.dart';
import 'package:glyph_player/data/history_sync.dart';
import 'package:glyph_player/data/stream_entry.dart';
import 'package:glyph_player/features/series/series_page.dart';
import 'package:glyph_player/state/providers.dart';
import 'package:glyph_player/ui/theme.dart';
import '../data/history_sync_test.dart' show FakeRemote, Server, start;

void episodes(Db db, String prefix, String group) {
  final run = db.beginRun();
  db.upsertBatch([
    for (var n = 1; n <= 3; n++)
      StreamEntry(
        type: StreamType.series,
        id: '$prefix-$n',
        name: 'Gachiakuta S01E0$n',
        seriesName: 'Gachiakuta',
        season: 1,
        episode: n,
        group: group,
        logo: '',
        url: 'https://example.invalid/$prefix/$n',
      ),
  ], run);
  db.finishRun(run);
}

void main() {
  test(
    'cached unmatched episodes are projected on startup without network or rewatching',
    () async {
      final db = Db.memory();
      db.enableHistory('user');
      db.receiveHistory(
        [
          HistoryRecord(
            key: 'unmatched:11111111-1111-4111-8111-111111111111',
            identity: const HistoryIdentity(
              kind: 'series',
              title: 'Gachiakuta',
              season: 1,
              episode: 1,
            ),
            state: {
              'position_ms': 99000,
              'duration_ms': 100000,
              'played_at': 1,
              'finished': true,
              'hidden': false,
            },
            revision: 1,
          ),
        ],
        [],
        1,
      );
      episodes(db, 'new-provider', 'Animes B');
      expect(db.progressOf('series', 'new-provider-1'), isNull);
      final remote = FakeRemote(Server(), 'user')..offline = true;
      final controller = HistorySync(db, remote, automatic: false);
      await controller.initialize();
      expect(db.progressOf('series', 'new-provider-1')!.positionMs, 99000);
      expect(db.historyOutbox, isEmpty);
      controller.dispose();
      db.close();
    },
  );
  testWidgets(
    'cloud history refreshes watched episodes and progress in the open series view',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1100, 850));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final server = Server(), a = Db.memory(), b = Db.memory();
      episodes(a, 'first-provider', 'Animes A');
      episodes(b, 'other-provider', 'Animes B');
      final sender = await start(a, FakeRemote(server, 'user'));
      b.enableHistory('user');
      final container = ProviderContainer(
        overrides: [
          dbProvider.overrideWithValue(b),
          historyRemoteProvider.overrideWithValue(FakeRemote(server, 'user')),
          tmdbSeriesProvider.overrideWith((ref, name) async => null),
        ],
      );
      final receiver = container.read(historySyncProvider);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildTheme(),
            home: const SeriesPage(
              summary: SeriesSummary('Animes B', 'Gachiakuta', '', 1, 3),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Assistir'), findsOneWidget);

      a.saveProgress(
        'series',
        'first-provider-1',
        99000,
        100000,
        DateTime(2026),
      );
      a.saveProgress(
        'series',
        'first-provider-2',
        45000,
        100000,
        DateTime(2026, 1, 2),
      );
      await sender.sync();
      await receiver.sync();
      await t.pumpAndSettle();

      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .45,
      );
      expect(find.text('Continuar'), findsOneWidget);
      expect(b.continueSeries(), hasLength(1));
      expect(b.progressOf('series', 'other-provider-3'), isNull);
      expect(b.historyOutbox, isEmpty);
      expect(t.takeException(), isNull);

      await t.pumpWidget(const SizedBox.shrink());
      container.dispose();
      sender.dispose();
      a.close();
      b.close();
    },
  );
}
