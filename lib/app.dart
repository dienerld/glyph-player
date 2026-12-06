import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'features/shell/app_shell.dart';
import 'features/sync/history_sync_page.dart';
import 'ui/theme.dart';

class GlyphApp extends StatelessWidget {
  const GlyphApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Glyph Player',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    scrollBehavior: const _DragScrollBehavior(),
    home: const HistorySyncBootstrap(child: AppShell()),
  );
}

/// Desktop scrolling defaults to wheel and touch only; also let a mouse drag
/// the horizontal rows.
class _DragScrollBehavior extends MaterialScrollBehavior {
  const _DragScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}
