import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/guide.dart';
import 'package:glyph_player/features/live/category_row.dart';
import 'package:glyph_player/features/live/channel_guide.dart';
import 'package:glyph_player/features/live/channel_schedule.dart';
import 'package:glyph_player/player/player_page.dart';
import 'package:glyph_player/state/providers.dart';

Channel channel(String id, {String guideId = ''}) => Channel(
  type: 'live',
  id: id,
  name: 'Canal $id',
  group: 'G',
  logo: '',
  url: 'u',
  guideId: guideId,
);

void main() {
  final now = DateTime.now();
  final guide = {
    'a': NowNext(
      now: Programme(
        start: now.subtract(const Duration(minutes: 30)),
        stop: now.add(const Duration(minutes: 30)),
        title: 'Jornal',
      ),
      next: Programme(
        start: DateTime(2027, 1, 1, 9, 5),
        stop: DateTime(2027, 1, 1, 10),
        title: 'Filme',
      ),
    ),
  };
  final db = Db.memory()
    ..replaceGuide([
      (
        'a',
        Programme(
          start: now.subtract(const Duration(minutes: 30)),
          stop: now.add(const Duration(minutes: 30)),
          title: 'Jornal',
        ),
      ),
      for (var i = 1; i <= 60; i++)
        (
          'a',
          Programme(
            start: now.add(Duration(hours: i)),
            stop: now.add(Duration(hours: i + 1)),
            title: 'Programa $i',
          ),
        ),
    ]);
  tearDownAll(db.close);
  Future<TestGesture> hover(WidgetTester t, Finder target) async {
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(target));
    await t.pumpAndSettle(const Duration(milliseconds: 200));
    return mouse;
  }

  Future<void> pump(WidgetTester t, Widget child) => t.pumpWidget(
    ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        guideProvider.overrideWithValue(guide),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );

  testWidgets('a card shows the programme that is on', (t) async {
    await pump(
      t,
      CategoryRow(
        title: 'G',
        channels: [
          channel('1', guideId: 'a'),
          channel('2'),
        ],
      ),
    );
    expect(find.text('Jornal'), findsOneWidget);
    final bar = t.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.5, 0.01));
  });

  testWidgets('a row without guide keeps its height', (t) async {
    await pump(t, CategoryRow(title: 'G', channels: [channel('2')]));
    final plain = t.getSize(find.byType(ListView)).height;
    await pump(
      t,
      CategoryRow(
        title: 'G',
        channels: [channel('1', guideId: 'a')],
      ),
    );
    expect(t.getSize(find.byType(ListView)).height, plain + 26);
  });

  testWidgets('the player shows now and next, or just the name', (t) async {
    // The height the control bar gives it.
    Widget box(Channel c) => Align(
      child: SizedBox(height: 56, child: PlayerProgrammes(channel: c)),
    );
    await pump(t, box(channel('1', guideId: 'a')));
    expect(find.textContaining('Jornal'), findsOneWidget);
    expect(find.text('A seguir  09:05  Filme'), findsOneWidget);
    await pump(t, box(channel('2')));
    expect(find.text('Canal 2'), findsOneWidget);
    expect(find.textContaining('Agora'), findsNothing);
  });

  testWidgets('the side list shows the programme under the channel', (t) async {
    await pump(
      t,
      QueueList(
        queue: [
          channel('1', guideId: 'a'),
          channel('2'),
        ],
        index: 0,
        onSelect: (_) {},
        guide: guide,
      ),
    );
    expect(find.text('Jornal'), findsOneWidget);
  });

  testWidgets('resting on the player text lists the next four', (t) async {
    await pump(
      t,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          height: 56,
          child: PlayerProgrammes(channel: channel('1', guideId: 'a')),
        ),
      ),
    );
    expect(find.text('Programa 1'), findsNothing);
    await hover(t, find.text('Canal 1'));
    for (var i = 1; i <= 4; i++) {
      expect(find.text('Programa $i'), findsOneWidget);
    }
    expect(find.text('Programa 5'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('the card button opens the whole schedule', (t) async {
    // As on the desktop: tests start in touch mode, which has no hover.
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    await pump(
      t,
      CategoryRow(
        title: 'G',
        channels: [
          channel('1', guideId: 'a'),
          channel('2'),
        ],
      ),
    );
    final mouse = await hover(t, find.text('Canal 2'));
    expect(find.byTooltip('Programação'), findsNothing);
    await mouse.moveTo(t.getCenter(find.text('Canal 1')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Programação'));
    await t.pumpAndSettle();
    expect(find.byType(ScheduleDialog), findsOneWidget);
    expect(find.text('Hoje'), findsOneWidget);
    expect(find.textContaining('Agora, até'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('Programa 60'),
      400,
      scrollable: find.descendant(
        of: find.byType(ScheduleDialog),
        matching: find.byType(Scrollable),
      ),
    );
    await t.tap(find.byTooltip('Fechar'));
    await t.pumpAndSettle();
    expect(find.byType(ScheduleDialog), findsNothing);
  });

  testWidgets('the side list opens the schedule without zapping', (t) async {
    var selected = false;
    await pump(
      t,
      QueueList(
        queue: [
          channel('1', guideId: 'a'),
          channel('2'),
        ],
        index: 1,
        onSelect: (_) => selected = true,
        guide: guide,
      ),
    );
    await t.tap(find.byTooltip('Programação'));
    await t.pumpAndSettle();
    expect(find.byType(ScheduleDialog), findsOneWidget);
    expect(selected, isFalse);
  });

  test('days are named from today', () {
    final now = DateTime(2026, 12, 31, 23);
    expect(dayLabel(DateTime(2026, 12, 31), now), 'Hoje');
    expect(dayLabel(DateTime(2027, 1, 1), now), 'Amanhã');
    expect(dayLabel(DateTime(2027, 1, 2), now), 'Sábado, 02/01');
  });
}
