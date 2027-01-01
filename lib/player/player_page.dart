import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../data/database.dart';
import '../data/guide.dart';
import '../features/live/channel_guide.dart';
import '../features/live/channel_schedule.dart';
import '../state/providers.dart';
import '../ui/theme.dart';
import 'loading_controls.dart';
import 'mpv_player.dart';
import 'player_connection.dart';

const _panelWidth = 320.0;
const _seekStep = Duration(seconds: 10);
const _edgeDelay = Duration(milliseconds: 300);

/// Narrower than the controls' 16 px margin, so it never covers the
/// fullscreen button.
const _edgeWidth = 12.0;

int zapIndex(int current, int delta, int length) => (current + delta) % length;

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key, required this.queue, required this.index});
  final List<Channel> queue;
  final int index;
  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  late final Player _player = createPlayer();
  late final VideoController _video = VideoController(_player);
  late final PlayerConnection _connection = PlayerConnection.of(_player);
  late final VideoControlsBuilder _videoControls = loadingVideoControls(
    _connection,
    shortcuts: _shortcuts,
  );
  late final Map<ShortcutActivator, VoidCallback> _shortcuts = {
    pressOnce(LogicalKeyboardKey.space): _player.playOrPause,
    const SingleActivator(LogicalKeyboardKey.arrowUp): () => _zap(-1),
    const SingleActivator(LogicalKeyboardKey.arrowDown): () => _zap(1),
    const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
        _seekBy(-_seekStep),
    const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
        _seekBy(_seekStep),
    pressOnce(LogicalKeyboardKey.keyM): () =>
        _player.setVolume(_player.state.volume == 0 ? 100 : 0),
    pressOnce(LogicalKeyboardKey.keyF): () =>
        _videoKey.currentState?.toggleFullscreen(),
    pressOnce(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
  };
  final _videoKey = GlobalKey<VideoState>();
  late int _index = widget.index;

  /// [_index] for the controls, which this page's setState does not rebuild.
  late final _cursor = ValueNotifier(widget.index);
  bool _panel = false;
  bool _chrome = true; // back button, shown while the mouse is active
  Timer? _hide, _edge;
  StreamSubscription<Duration>? _durationSub;

  /// Some "live" entries are really finite videos. mpv reports a duration only
  /// for those, so a known duration switches on the seek controls.
  bool _seekable = false;

  Channel get _current => widget.queue[_index];

  @override
  void initState() {
    super.initState();
    _durationSub = _player.stream.duration.listen((d) {
      final seekable = d > Duration.zero;
      if (seekable != _seekable && mounted) {
        setState(() => _seekable = seekable);
      }
    });
    _open();
    _poke();
  }

  void _open() {
    final c = _current;
    _seekable = false; // re-detected from the new stream's duration
    _connection.open(c.url);
    ref.read(dbProvider).markWatched(c.type, c.id, DateTime.now());
    // Riverpod forbids invalidating from initState; refresh after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.invalidate(recentsProvider);
    });
  }

  /// Shows the back button and hides it again after 2.5 s without activity.
  void _poke() {
    _hide?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _hide = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _chrome = false);
    });
  }

  /// Opens the channel list once the mouse has rested on the right edge.
  void _edgeEnter() {
    _edge?.cancel();
    _edge = Timer(_edgeDelay, () {
      if (mounted) setState(() => _panel = true);
    });
  }

  void _zap(int delta) {
    setState(() => _index = zapIndex(_index, delta, widget.queue.length));
    _cursor.value = _index;
    _open();
    _poke();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _edge?.cancel();
    _durationSub?.cancel();
    _cursor.dispose();
    _connection.dispose();
    _player.dispose();
    super.dispose();
  }

  void _seekBy(Duration delta) {
    if (!_seekable) return;
    final target = _player.state.position + delta;
    _player.seek(target < Duration.zero ? Duration.zero : target);
  }

  /// Live-TV controls: previous/next channel of the group, play/pause, volume,
  /// fullscreen. The default shortcuts are off; [_shortcuts] replaces them.
  MaterialDesktopVideoControlsThemeData _controls({required bool fullscreen}) {
    Widget zapButton(String tip, IconData icon, int delta) => Tooltip(
      message: tip,
      child: MaterialDesktopCustomButton(
        icon: Icon(icon),
        onPressed: () => _zap(delta),
      ),
    );
    final barMargin = EdgeInsets.only(
      left: 16,
      right: !fullscreen && _panel ? _panelWidth + 16 : 16,
    );
    Widget seekButton(String tip, IconData icon, Duration d) => Tooltip(
      message: tip,
      child: MaterialDesktopCustomButton(
        icon: Icon(icon),
        onPressed: () => _seekBy(d),
      ),
    );
    return MaterialDesktopVideoControlsThemeData(
      bufferingIndicatorBuilder: noBufferingIndicator,
      displaySeekBar: _seekable,
      seekBarMargin: barMargin,
      automaticallyImplySkipNextButton: false,
      automaticallyImplySkipPreviousButton: false,
      buttonBarButtonColor: Tokens.text,
      keyboardShortcuts: const {},
      // Beside the back button, which only the window has.
      topButtonBarMargin: barMargin.copyWith(
        top: 8,
        left: fullscreen ? 16 : 64,
      ),
      topButtonBar: [
        Expanded(
          child: ValueListenableBuilder<int>(
            valueListenable: _cursor,
            builder: (_, i, _) => PlayerProgrammes(channel: widget.queue[i]),
          ),
        ),
      ],
      // Keep the bar clear of the channel panel (which is not shown in fullscreen).
      bottomButtonBarMargin: barMargin,
      bottomButtonBar: [
        zapButton('Canal anterior (↑)', Icons.skip_previous, -1),
        if (_seekable)
          seekButton('Voltar 10 s (←)', Icons.replay_10, -_seekStep),
        const MaterialDesktopPlayOrPauseButton(),
        if (_seekable)
          seekButton('Avançar 10 s (→)', Icons.forward_10, _seekStep),
        zapButton('Próximo canal (↓)', Icons.skip_next, 1),
        const MaterialDesktopVolumeButton(),
        if (_seekable) const MaterialDesktopPositionIndicator(),
        const Spacer(),
        const MaterialDesktopFullscreenButton(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(dbProvider);
    final reduce = MediaQuery.of(context).disableAnimations;
    final fav = db.isFavorite(_current.type, _current.id);
    return CallbackShortcuts(
      // Again around the whole page, for when the focus is in the channel panel.
      bindings: {
        ..._shortcuts,
        pressOnce(LogicalKeyboardKey.keyL): () =>
            setState(() => _panel = !_panel),
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: MouseRegion(
          onHover: (_) => _poke(),
          child: Stack(
            children: [
              Positioned.fill(
                child: MaterialDesktopVideoControlsTheme(
                  normal: _controls(fullscreen: false),
                  fullscreen: _controls(fullscreen: true),
                  child: Video(
                    key: _videoKey,
                    controller: _video,
                    controls: _videoControls,
                  ),
                ),
              ),
              Positioned(
                top: 8,
                left: 8,
                child: AnimatedOpacity(
                  opacity: _chrome ? 1 : 0,
                  duration: reduce ? Duration.zero : Tokens.hover,
                  child: IconButton(
                    tooltip: 'Voltar',
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                bottom: 0,
                right: 0,
                width: _edgeWidth,
                child: MouseRegion(
                  opaque: false,
                  onEnter: (_) => _edgeEnter(),
                  onExit: (_) => _edge?.cancel(),
                ),
              ),
              AnimatedPositioned(
                duration: reduce ? Duration.zero : Tokens.slide,
                curve: Tokens.slideCurve,
                top: 0,
                bottom: 0,
                right: _panel ? 0 : -_panelWidth,
                width: _panelWidth,
                child: MouseRegion(
                  onExit: (_) => setState(() => _panel = false),
                  child: Material(
                    color: Tokens.panel.withValues(alpha: 0.94),
                    child: Column(
                      children: [
                        ListTile(
                          title: Text(
                            _current.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            _current.group,
                            maxLines: 1,
                            style: const TextStyle(color: Tokens.textDim),
                          ),
                          trailing: IconButton(
                            tooltip: fav
                                ? 'Remover dos favoritos'
                                : 'Favoritar',
                            icon: Icon(
                              fav ? Icons.star : Icons.star_border,
                              color: fav ? Tokens.accent : null,
                            ),
                            onPressed: () {
                              db.setFavorite(_current.type, _current.id, !fav);
                              ref.invalidate(favoritesProvider);
                              setState(() {});
                            },
                          ),
                        ),
                        const Divider(height: 1, color: Tokens.line),
                        Expanded(
                          child: QueueList(
                            queue: widget.queue,
                            index: _index,
                            guide: ref.watch(guideProvider),
                            onSelect: (i) => _zap(i - _index),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The channel list beside the video. It opens centred on the playing channel
/// and follows it as the channel changes.
class QueueList extends StatefulWidget {
  const QueueList({
    super.key,
    required this.queue,
    required this.index,
    required this.onSelect,
    this.guide = const {},
  });
  final Map<String, NowNext> guide;
  final List<Channel> queue;
  final int index;
  final void Function(int) onSelect;

  @override
  State<QueueList> createState() => _QueueListState();
}

class _QueueListState extends State<QueueList> {
  /// Two lines when the guide knows any of the channels.
  double get _extent =>
      widget.queue.any((c) => widget.guide.containsKey(c.guideId)) ? 64 : 48;
  ScrollController? _scroll;

  double _centred(double viewport) =>
      (widget.index * _extent - (viewport - _extent) / 2).clamp(
        0,
        (widget.queue.length * _extent - viewport).clamp(0, double.infinity),
      );

  @override
  void didUpdateWidget(QueueList old) {
    super.didUpdateWidget(old);
    final c = _scroll;
    if (old.index == widget.index || c == null || !c.hasClients) return;
    final top = widget.index * _extent;
    final viewport = c.position.viewportDimension;
    if (top < c.offset || top + _extent > c.offset + viewport) {
      c.animateTo(
        _centred(viewport),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      _scroll ??= ScrollController(
        initialScrollOffset: _centred(box.maxHeight),
      );
      return ListView.builder(
        controller: _scroll,
        itemExtent: _extent,
        itemCount: widget.queue.length,
        itemBuilder: (_, i) {
          final sel = i == widget.index;
          final programme = widget.guide[widget.queue[i].guideId]?.now;
          return ListTile(
            dense: true,
            tileColor: sel ? Tokens.accentDim : null,
            leading: sel
                ? const Icon(Icons.circle, size: 10, color: Tokens.accent)
                : const SizedBox(width: 10),
            title: Text(
              widget.queue[i].name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: programme == null
                ? null
                : Text(
                    programme.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tokens.textDim),
                  ),
            trailing: widget.guide.containsKey(widget.queue[i].guideId)
                ? IconButton(
                    tooltip: 'Programação',
                    iconSize: 18,
                    color: Tokens.textDim,
                    icon: const Icon(Icons.calendar_today_outlined),
                    onPressed: () => showSchedule(context, widget.queue[i]),
                  )
                : null,
            onTap: () => widget.onSelect(i),
          );
        },
      );
    },
  );
}
