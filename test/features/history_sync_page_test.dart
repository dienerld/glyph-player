import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/history_remote.dart';
import 'package:glyph_player/data/history_sync.dart';
import 'package:glyph_player/features/sync/history_sync_page.dart';
import 'package:glyph_player/state/providers.dart';
import 'package:glyph_player/ui/theme.dart';
import '../data/history_sync_test.dart' show FakeRemote, Server, seed, start;

class UiRemote extends FakeRemote {
  UiRemote() : super(Server(), 'user') {
    session = null;
  }
  String? requested;
  @override
  Future<void> requestCode(String email) async {
    requested = email;
  }

  @override
  Future<void> verifyCode(String email, String code) async {
    if (code != '123456') throw const HistorySyncFailure('Código inválido');
    session = HistorySession(
      userId: 'user',
      email: email,
      accessToken: 'test',
      refreshToken: 'test',
      expiresAt: DateTime(2100),
    );
  }

  @override
  Future<void> signOut() async {
    session = null;
  }
}

void main() {
  testWidgets(
    'optional account sends code only on action, signs in and keeps history after logout',
    (t) async {
      final db = Db.memory();
      seed(db, 'a');
      db.saveProgress('movie', 'a', 45000, 100000, DateTime(2026));
      final remote = UiRemote();
      // Use one observable backend for the UI and assertions.
      final controller = HistorySync(db, remote, automatic: false);
      await controller.initialize();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dbProvider.overrideWithValue(db),
            historySyncProvider.overrideWith((ref) => controller),
          ],
          child: MaterialApp(
            theme: buildTheme(),
            home: const HistorySyncPage(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(remote.requested, isNull);
      await t.enterText(find.byType(TextField).first, 'user@example.invalid');
      await t.tap(find.text('Enviar código'));
      await t.pumpAndSettle();
      expect(remote.requested, 'user@example.invalid');
      await t.enterText(find.byType(TextField).at(1), '123456');
      await t.tap(find.text('Entrar e sincronizar'));
      await t.pumpAndSettle();
      expect(find.text('user@example.invalid'), findsOneWidget);
      expect(db.historyOutbox, isEmpty);
      expect(find.text('Filme (2020)'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('Sair neste dispositivo'));
      await t.pumpAndSettle();
      expect(db.progressOf('movie', 'a')!.positionMs, 45000);
      expect(db.historyEnabled, isFalse);
      expect(find.text('Enviar código'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      db.close();
    },
  );
  testWidgets(
    'a renamed title requires an explicit association before cloud progress is applied',
    (t) async {
      final server = Server(), a = Db.memory(), b = Db.memory();
      seed(a, 'a', name: 'Original');
      seed(b, 'b', name: 'Renomeado');
      final first = await start(a, FakeRemote(server, 'user'));
      a.saveProgress('movie', 'a', 45000, 100000, DateTime(2026));
      await first.sync();
      final controller = await start(b, FakeRemote(server, 'user'));
      await controller.sync();
      expect(b.progressOf('movie', 'b'), isNull);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dbProvider.overrideWithValue(b),
            historySyncProvider.overrideWith((ref) => controller),
          ],
          child: MaterialApp(
            theme: buildTheme(),
            home: const HistorySyncPage(),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Associar identidade'));
      await t.pumpAndSettle();
      await t.tap(find.text('Associar título da lista'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Renomeado');
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ListTile, 'Renomeado'));
      await t.pump();
      await t.tap(find.text('Associar'));
      await t.pumpAndSettle();
      await t.tap(find.text('Usar nuvem'));
      await t.pumpAndSettle();
      expect(b.progressOf('movie', 'b')!.positionMs, 45000);
      expect(server.aliases['user'], hasLength(1));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      first.dispose();
      a.close();
      b.close();
    },
  );
}
