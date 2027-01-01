import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/changelog.dart';
import '../../state/providers.dart';
import '../../ui/theme.dart';
import '../live/live_home_page.dart';
import '../movies/movie_categories_page.dart';
import '../series/series_home_page.dart';
import '../settings/settings_page.dart';
import 'update_prompt.dart';
import 'whats_new_dialog.dart';

enum _Tab { live, movies, series }

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  _Tab _tab = _Tab.live;
  bool _whatsNewChecked = false;
  Timer? _guideCheck;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final version = ref.read(appVersionProvider).value;
      if (version != null) _maybeShowWhatsNew(version);
      unawaited(ref.read(guideUpdaterProvider.notifier).refreshIfStale());
    });
    // The app may stay open for days.
    _guideCheck = Timer.periodic(
      const Duration(hours: 1),
      (_) => ref.read(guideUpdaterProvider.notifier).refreshIfStale(),
    );
  }

  @override
  void dispose() {
    _guideCheck?.cancel();
    super.dispose();
  }

  Future<void> _maybeShowWhatsNew(String rawVersion) async {
    if (_whatsNewChecked || !mounted) return;
    _whatsNewChecked = true;
    final version = normalizeVersion(rawVersion);
    if (version.isEmpty) return;
    final db = ref.read(dbProvider);
    final lastSeen = normalizeVersion(db.setting(lastSeenVersionKey) ?? '');
    if (lastSeen == version) return;

    String markdown;
    try {
      markdown = await ref.read(changelogProvider.future);
    } catch (_) {
      return;
    }
    db.setSetting(lastSeenVersionKey, version);
    final release = parseChangelogForVersion(markdown, version);
    if (release == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => WhatsNewDialog(release: release),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<String>>(
      appVersionProvider,
      (_, next) => next.whenData(_maybeShowWhatsNew),
    );
    return Scaffold(
      body: Column(
        children: [
          const UpdatePrompt(dismissible: true),
          Expanded(
            child: Row(
              children: [
                _Rail(tab: _tab, onSelect: (t) => setState(() => _tab = t)),
                Expanded(
                  child: switch (_tab) {
                    _Tab.live => const LiveHomePage(),
                    _Tab.movies => const MovieCategoriesPage(),
                    _Tab.series => const SeriesHomePage(),
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.tab, required this.onSelect});
  final _Tab tab;
  final ValueChanged<_Tab> onSelect;

  @override
  Widget build(BuildContext context) => Container(
    width: Tokens.railWidth,
    color: Tokens.panel,
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      children: [
        Image.asset(
          'assets/icon/glyph_mark.png',
          width: 30,
          semanticLabel: 'Glyph Player',
        ),
        const SizedBox(height: 28),
        _RailItem(
          icon: Icons.sensors,
          label: 'Ao vivo',
          active: tab == _Tab.live,
          onTap: () => onSelect(_Tab.live),
        ),
        _RailItem(
          icon: Icons.movie_outlined,
          label: 'Filmes',
          active: tab == _Tab.movies,
          onTap: () => onSelect(_Tab.movies),
        ),
        _RailItem(
          icon: Icons.tv_outlined,
          label: 'Séries',
          active: tab == _Tab.series,
          onTap: () => onSelect(_Tab.series),
        ),
        const Spacer(),
        _RailItem(
          icon: Icons.settings_outlined,
          label: 'Configurações',
          onTap: () => openSettings(context),
        ),
      ],
    ),
  );
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: InkResponse(
      onTap: onTap,
      radius: 26,
      child: SizedBox(
        width: Tokens.railWidth,
        height: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (active)
              const Positioned(
                left: 0,
                child: SizedBox(
                  width: 3,
                  height: 24,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Tokens.accent),
                  ),
                ),
              ),
            Icon(icon, color: active ? Tokens.text : Tokens.textDim),
          ],
        ),
      ),
    ),
  );
}
