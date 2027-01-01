import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// An audio or subtitle track of the open file.
@immutable
class MediaTrack {
  const MediaTrack(this.id, {this.language, this.title, this.codec});
  final String id;
  final String? language, title, codec;

  /// Subtitles stored as pictures (Blu-ray, DVD, TV), which have no text.
  bool get isImage => const {
    'hdmv_pgs_subtitle',
    'dvd_subtitle',
    'dvb_subtitle',
    'xsub',
  }.contains(codec);

  /// "Português · Dublado"; [number] names a track the file says nothing about.
  String label(int number) {
    final code = _baseLanguage(language);
    final name = code == null ? null : _languageNames[code] ?? language;
    final t = title?.trim() ?? '';
    return [
      ?name,
      if (t.isNotEmpty && t.toLowerCase() != name?.toLowerCase()) t,
      if (name == null && t.isEmpty) 'Faixa $number',
    ].join(' · ');
  }
}

/// The kinds of track the user can pick. [property] is mpv's selector and
/// [setting] where the last choice is kept.
enum TrackKind {
  audio('aid', 'audio_track'),
  subtitle('sid', 'subtitle_track');

  const TrackKind(this.property, this.setting);
  final String property, setting;
}

/// Id of "no subtitles".
const noTrack = 'no';

/// What to remember about a choice. Ids change from file to file, so it is the
/// language and the title. Null when the track has neither.
String? encodeChoice(MediaTrack? track) {
  if (track == null) return noTrack;
  final language = _baseLanguage(track.language);
  final title = track.title?.trim() ?? '';
  if (language == null && title.isEmpty) return null;
  return jsonEncode({'language': language, 'title': title});
}

/// The id among [tracks] that best fits a saved [choice]: same language and
/// title, else same language; by title alone if it had no language. Null when
/// nothing fits, which leaves the file's own default.
String? matchChoice(List<MediaTrack> tracks, String? choice) {
  if (choice == null || choice == noTrack) return choice;
  final Object? saved;
  try {
    saved = jsonDecode(choice);
  } on FormatException {
    return null;
  }
  if (saved is! Map) return null;
  final language = saved['language'], title = saved['title'];
  final sameLanguage = tracks.where(
    (t) => _baseLanguage(t.language) == language,
  );
  for (final t in sameLanguage) {
    if ((t.title?.trim() ?? '') == title) return t.id;
  }
  return language == null ? null : sameLanguage.firstOrNull?.id;
}

/// Audio and subtitle tracks of the file being played, and the user's choice,
/// which is applied again to every file opened afterwards.
class MediaTracks extends ChangeNotifier {
  MediaTracks({
    required Stream<Tracks> tracks,
    required Future<void> Function(String name, String value) setProperty,
    required Future<String> Function(String name) getProperty,
    required String? Function(String key) setting,
    required void Function(String key, String value) saveSetting,
  }) : _set = setProperty,
       _get = getProperty,
       _setting = setting,
       _save = saveSetting {
    _sub = tracks.listen(_onTracks);
  }

  factory MediaTracks.of(
    Player player, {
    required String? Function(String key) setting,
    required void Function(String key, String value) saveSetting,
  }) {
    final native = player.platform as NativePlayer;
    return MediaTracks(
      tracks: player.stream.tracks,
      setProperty: native.setProperty,
      getProperty: native.getProperty,
      setting: setting,
      saveSetting: saveSetting,
    );
  }

  final Future<void> Function(String name, String value) _set;
  final Future<String> Function(String name) _get;
  final String? Function(String key) _setting;
  final void Function(String key, String value) _save;
  late final StreamSubscription<Tracks> _sub;

  List<MediaTrack> _audio = const [], _subtitles = const [];

  /// Kinds whose saved choice was not applied to the current file yet.
  Set<TrackKind> _pending = TrackKind.values.toSet();
  bool _disposed = false;

  List<MediaTrack> of(TrackKind kind) =>
      kind == TrackKind.audio ? _audio : _subtitles;

  /// Whether the file gives the user anything to choose.
  bool get hasChoice => _audio.length > 1 || _subtitles.isNotEmpty;

  /// Call before opening another file: mpv would keep the track number of the
  /// current one. The choice is applied once the new tracks are known.
  Future<void> prepare() async {
    _pending = {}; // until the current file's tracks are gone
    for (final kind in TrackKind.values) {
      await _set(kind.property, 'auto');
    }
  }

  void _onTracks(Tracks tracks) {
    _audio = [
      for (final t in tracks.audio)
        if (_isReal(t.id))
          MediaTrack(t.id, language: t.language, title: t.title),
    ];
    _subtitles = [
      for (final t in tracks.subtitle)
        if (_isReal(t.id))
          MediaTrack(
            t.id,
            language: t.language,
            title: t.title,
            codec: t.codec,
          ),
    ];
    if (_audio.isEmpty && _subtitles.isEmpty) {
      _pending = TrackKind.values.toSet();
    }
    notifyListeners();
    unawaited(_applySaved());
  }

  static bool _isReal(String id) => id != 'auto' && id != 'no';

  Future<void> _applySaved() async {
    for (final kind in _pending.toList()) {
      if (of(kind).isEmpty) continue;
      final id = matchChoice(of(kind), _setting(kind.setting));
      if (id == null) continue;
      _pending.remove(kind);
      await _set(kind.property, id);
    }
    await _showImages();
  }

  /// Text subtitles are drawn by the app and hidden in mpv. Picture ones can
  /// only be drawn by mpv, so they are turned on there.
  Future<void> _showImages() async {
    if (_disposed || _subtitles.isEmpty) return;
    final id = await selected(TrackKind.subtitle);
    final image = _subtitles.any((t) => t.id == id && t.isImage);
    if (!_disposed) await _set('sub-visibility', image ? 'yes' : 'no');
  }

  /// Id of the track in use, whoever picked it; [noTrack] for none.
  Future<String> selected(TrackKind kind) => _get(kind.property);

  /// Switches to [track] (null turns the kind off) and remembers it.
  Future<void> choose(TrackKind kind, MediaTrack? track) async {
    _pending.remove(kind);
    final choice = encodeChoice(track);
    if (choice != null) _save(kind.setting, choice);
    await _set(kind.property, track?.id ?? noTrack);
    await _showImages();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub.cancel();
    super.dispose();
  }
}

/// Two-letter code without the region ("por", "pt-BR" and "pob" are "pt").
/// Null when unknown.
String? _baseLanguage(String? code) {
  final base = code?.toLowerCase().split(RegExp('[-_]')).first.trim() ?? '';
  if (base.isEmpty || base == 'und') return null;
  return _shortCodes[base] ?? base;
}

const _shortCodes = {
  'por': 'pt', 'pob': 'pt', 'ptb': 'pt', 'eng': 'en', 'spa': 'es', //
  'fre': 'fr', 'fra': 'fr', 'ger': 'de', 'deu': 'de', 'ita': 'it',
  'jpn': 'ja', 'kor': 'ko', 'chi': 'zh', 'zho': 'zh', 'rus': 'ru',
  'ara': 'ar', 'hin': 'hi', 'tur': 'tr', 'pol': 'pl', 'dut': 'nl',
  'nld': 'nl', 'swe': 'sv', 'nor': 'no', 'dan': 'da', 'fin': 'fi',
};

const _languageNames = {
  'pt': 'Português', 'en': 'Inglês', 'es': 'Espanhol', 'fr': 'Francês', //
  'de': 'Alemão', 'it': 'Italiano', 'ja': 'Japonês', 'ko': 'Coreano',
  'zh': 'Chinês', 'ru': 'Russo', 'ar': 'Árabe', 'hi': 'Hindi',
  'tr': 'Turco', 'pl': 'Polonês', 'nl': 'Holandês', 'sv': 'Sueco',
  'no': 'Norueguês', 'da': 'Dinamarquês', 'fi': 'Finlandês',
};
