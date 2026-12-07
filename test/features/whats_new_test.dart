import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/playlist_url_store.dart';
import 'package:glyph_player/features/shell/app_shell.dart';
import 'package:glyph_player/features/shell/whats_new_dialog.dart';
import 'package:glyph_player/state/providers.dart';
import 'package:glyph_player/ui/theme.dart';

class _NoStore implements PlaylistUrlStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String u) async {}
}

const _changelog = '''
# Changelog

## 0.8.0 - 2026-12-10

- **Novidades pós-atualização:** modal exibido na primeira abertura.
- **Outro ajuste:** melhorias gerais com `código`.

## 0.7.0 - 2026-12-06

- **Histórico na nuvem:** sincronização entre dispositivos.
''';

Widget _app(Db db, String version) => ProviderScope(
  overrides: [
    dbProvider.overrideWithValue(db),
    appPathsProvider.overrideWithValue(
      const AppPaths(dbPath: ':memory:', downloadPath: '/tmp/x'),
    ),
    playlistUrlStoreProvider.overrideWithValue(_NoStore()),
    appVersionProvider.overrideWith((ref) async => version),
    changelogProvider.overrideWith((ref) async => _changelog),
    availableUpdateProvider.overrideWith((ref) async => null),
  ],
  child: MaterialApp(theme: buildTheme(), home: const AppShell()),
);

void main() {
  testWidgets('shows changelog modal on first launch after update', (t) async {
    final db = Db.memory()..setSetting(lastSeenVersionKey, '0.7.0');
    addTearDown(db.close);

    await t.pumpWidget(_app(db, '0.8.0'));
    await t.pumpAndSettle();

    expect(find.byType(WhatsNewDialog), findsOneWidget);
    expect(find.text('Novidades da versão 0.8.0'), findsOneWidget);
    expect(find.text('2026-12-10'), findsOneWidget);
    expect(find.textContaining('Novidades pós-atualização:'), findsOneWidget);
    expect(db.setting(lastSeenVersionKey), '0.8.0');

    await t.tap(find.text('Entendi'));
    await t.pumpAndSettle();
    expect(find.byType(WhatsNewDialog), findsNothing);
  });

  testWidgets('does not show changelog modal when version was already seen', (
    t,
  ) async {
    final db = Db.memory()..setSetting(lastSeenVersionKey, '0.8.0');
    addTearDown(db.close);

    await t.pumpWidget(_app(db, '0.8.0'));
    await t.pumpAndSettle();

    expect(find.byType(WhatsNewDialog), findsNothing);
  });

  testWidgets('does not show modal when version is absent from changelog', (
    t,
  ) async {
    final db = Db.memory()..setSetting(lastSeenVersionKey, '0.8.0');
    addTearDown(db.close);

    await t.pumpWidget(_app(db, '0.9.0'));
    await t.pumpAndSettle();

    expect(find.byType(WhatsNewDialog), findsNothing);
    expect(db.setting(lastSeenVersionKey), '0.9.0');
  });
}
