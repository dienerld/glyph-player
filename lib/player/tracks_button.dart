import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../ui/theme.dart';
import 'media_tracks.dart';

typedef _Pick = ({TrackKind kind, MediaTrack? track});

/// Control bar button that lists the audio and subtitle tracks of the file.
/// Dimmed when there is nothing to choose.
class TracksButton extends StatelessWidget {
  const TracksButton({super.key, required this.tracks});
  final MediaTracks tracks;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tracks,
    builder: (context, _) => Tooltip(
      message: tracks.hasChoice
          ? 'Áudio e legendas'
          : 'Este vídeo não tem outros áudios nem legendas',
      child: MaterialDesktopCustomButton(
        icon: Icon(
          Icons.subtitles_outlined,
          color: tracks.hasChoice
              ? null
              : Tokens.textDim.withValues(alpha: 0.4),
        ),
        onPressed: () {
          if (tracks.hasChoice) _open(context);
        },
      ),
    ),
  );

  Future<void> _open(BuildContext context) async {
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final position = RelativeRect.fromRect(
      button.localToGlobal(Offset.zero, ancestor: overlay) & button.size,
      Offset.zero & overlay.size,
    );
    final audio = await tracks.selected(TrackKind.audio);
    final subtitle = await tracks.selected(TrackKind.subtitle);
    if (!context.mounted) return;
    final pick = await showMenu<_Pick>(
      context: context,
      position: position,
      items: [
        ..._section('Áudio', TrackKind.audio, audio),
        const PopupMenuDivider(color: Tokens.line),
        ..._section('Legendas', TrackKind.subtitle, subtitle),
      ],
    );
    if (pick != null) await tracks.choose(pick.kind, pick.track);
  }

  List<PopupMenuEntry<_Pick>> _section(
    String title,
    TrackKind kind,
    String selected,
  ) {
    CheckedPopupMenuItem<_Pick> item(MediaTrack? t, String label) =>
        CheckedPopupMenuItem(
          value: (kind: kind, track: t),
          checked: selected == (t?.id ?? noTrack),
          child: Text(label),
        );
    return [
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text(
          title,
          style: const TextStyle(color: Tokens.textDim, fontSize: 12),
        ),
      ),
      if (kind == TrackKind.subtitle) item(null, 'Desativadas'),
      for (final (i, t) in tracks.of(kind).indexed) item(t, t.label(i + 1)),
    ];
  }
}
