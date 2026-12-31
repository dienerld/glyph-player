import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/player/loading_controls.dart';

void main() {
  late int presses;
  final nav = GlobalKey<NavigatorState>();

  // The real controls are native; like them, this stand-in takes the focus.
  Widget surface() => Material(
    child: PlayerSurface(
      shortcuts: {pressOnce(LogicalKeyboardKey.space): () => presses++},
      prompt: Align(
        child: TextButton(onPressed: () {}, child: const Text('A seguir')),
      ),
      children: const [Focus(autofocus: true, child: SizedBox.expand())],
    ),
  );

  Future<void> open(WidgetTester t) async {
    presses = 0;
    await t.pumpWidget(MaterialApp(navigatorKey: nav, home: surface()));
    await t.pump();
  }

  Future<void> enterFullscreen(WidgetTester t) async {
    nav.currentState!.push(
      PageRouteBuilder<void>(pageBuilder: (_, _, _) => surface()),
    );
    await t.pumpAndSettle();
  }

  testWidgets('shortcuts work on open, in fullscreen and after leaving it', (
    t,
  ) async {
    await open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, 1);
    await enterFullscreen(t);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, 2);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, 3);
  });

  testWidgets('shortcuts still work with the focus on the prompt', (t) async {
    await open(t);
    Focus.of(t.element(find.text('A seguir'))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, 1);
  });

  testWidgets('holding a toggle key fires once', (t) async {
    await open(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.space);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await t.sendKeyUpEvent(LogicalKeyboardKey.space);
    expect(presses, 1);
  });

  testWidgets('the prompt shows in fullscreen, and only once', (t) async {
    await open(t);
    expect(find.text('A seguir'), findsOneWidget);
    await enterFullscreen(t);
    expect(find.text('A seguir', skipOffstage: false), findsOneWidget);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.text('A seguir'), findsOneWidget);
  });
}
