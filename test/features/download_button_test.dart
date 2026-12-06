import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/media_downloads.dart';
import 'package:glyph_player/features/movies/movie_card.dart';
import 'package:glyph_player/features/movies/movie_details_panel.dart';
import 'package:glyph_player/state/providers.dart';
import 'package:glyph_player/ui/theme.dart';

const movie = Channel(
  type: 'movie',
  id: 'example',
  name: 'O Farol (2019) [4K]',
  group: '',
  logo: '',
  url: 'https://example.invalid/video.mp4',
);

void main() {
  testWidgets(
    'download controls fit the movie card and show progress and completed path',
    (t) async {
      final db = Db.memory();
      final downloads = MediaDownloads(db);
      final tmp = Directory.systemTemp.createTempSync('glyph-widget');
      for (final font in ['Manrope', 'Fraunces']) {
        final loader = FontLoader(font)
          ..addFont(rootBundle.load('assets/fonts/$font.ttf'));
        await t.runAsync(() => loader.load());
      }
      await t.binding.setSurfaceSize(const Size(900, 650));
      addTearDown(() async {
        db.close();
        tmp.deleteSync(recursive: true);
        await t.binding.setSurfaceSize(null);
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dbProvider.overrideWithValue(db),
            mediaDownloadsProvider.overrideWith((ref) => downloads),
          ],
          child: MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: SizedBox(
                      width: 210,
                      height: 128,
                      child: MovieCard(movie: movie),
                    ),
                  ),
                  MovieDetailsPanel(
                    movie: movie,
                    maxHeight: 430,
                    onClose: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byTooltip('Baixar'), findsOneWidget);
      expect(find.text('Baixar'), findsOneWidget);
      expect(t.takeException(), isNull);
      final job = MediaDownload()
        ..received = 50
        ..total = 100;
      downloads.jobs[downloads.key(movie)] = job;
      // Trigger the same notifications a streamed transfer sends.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      downloads.notifyListeners();
      await t.pump();
      expect(find.text('Cancelar download · 50%'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(t.takeException(), isNull);

      await t.tap(find.text('Cancelar download · 50%'));
      expect(job.cancelled, isTrue);
      job.running = false;
      final file = File('${tmp.path}/example.mp4')
        ..writeAsStringSync('example');
      db.setSetting(downloads.key(movie), file.path);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      downloads.notifyListeners();
      await t.pumpAndSettle();
      expect(find.text('Baixado'), findsOneWidget);
      await t.tap(find.text('Baixado'));
      await t.pump();
      expect(find.textContaining(file.path), findsOneWidget);
      expect(find.text('Remover download?'), findsOneWidget);
      await t.tap(find.text('Cancelar'));
      await t.pumpAndSettle();
      expect(file.existsSync(), isTrue);
      expect(downloads.localPath(movie), file.path);
      await t.tap(find.text('Baixado'));
      await t.pumpAndSettle();
      await t.tap(find.text('Remover download'));
      await t.pump();
      // Flush real filesystem events, then the fake clock's microtasks.
      for (var i = 0; i < 100 && downloads.isRemoving(movie); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump();
      }
      expect(downloads.isRemoving(movie), isFalse);
      await t.pumpAndSettle();
      expect(file.existsSync(), isFalse);
      expect(find.text('Baixado'), findsNothing);
      expect(find.text('Baixar'), findsOneWidget);
      expect(find.byTooltip('Baixar'), findsOneWidget);
      expect(
        find.text('Download removido. Você pode baixar novamente.'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      job.client.close();
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
