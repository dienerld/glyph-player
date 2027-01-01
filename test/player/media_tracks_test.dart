import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/player/media_tracks.dart';
import 'package:media_kit/media_kit.dart';

const _pt = MediaTrack('1', language: 'por');
const _en = MediaTrack('2', language: 'eng', title: 'Original');

void main() {
  test('labels use the language name, then the title, then a number', () {
    expect(_pt.label(1), 'Português');
    expect(_en.label(2), 'Inglês · Original');
    expect(
      const MediaTrack('1', language: 'pt-BR', title: 'Português').label(1),
      'Português',
    );
    expect(const MediaTrack('3', language: 'und').label(3), 'Faixa 3');
    expect(const MediaTrack('3', language: 'xyz').label(3), 'xyz');
  });

  group('matchChoice', () {
    test('finds the language under another code and id', () {
      final saved = encodeChoice(_pt);
      expect(
        matchChoice(const [_en, MediaTrack('7', language: 'pt-BR')], saved),
        '7',
      );
    });

    test('prefers the same title within the language', () {
      const full = MediaTrack('5', language: 'pt', title: 'Completa');
      const forced = MediaTrack('4', language: 'pt', title: 'Forçada');
      expect(matchChoice(const [forced, full], encodeChoice(full)), '5');
    });

    test('falls back to the file default when nothing fits', () {
      expect(matchChoice(const [_en], encodeChoice(_pt)), isNull);
      expect(matchChoice(const [_en], null), isNull);
      expect(matchChoice(const [_en], 'garbage'), isNull);
    });

    test('keeps subtitles off; an unnamed track is not remembered', () {
      expect(matchChoice(const [_pt], encodeChoice(null)), noTrack);
      expect(encodeChoice(const MediaTrack('3')), isNull);
    });
  });

  test('the choice follows to the next file, whatever its track ids', () async {
    final tracks = StreamController<Tracks>(sync: true);
    final settings = <String, String>{};
    final props = <String, String>{'aid': '1', 'sid': 'no'};
    final m = MediaTracks(
      tracks: tracks.stream,
      setProperty: (k, v) async => props[k] = v,
      getProperty: (k) async => props[k]!,
      setting: (k) => settings[k],
      saveSetting: (k, v) => settings[k] = v,
    );
    addTearDown(m.dispose);

    tracks.add(
      const Tracks(
        audio: [
          AudioTrack('auto', null, null),
          AudioTrack('1', null, 'por'),
          AudioTrack('2', null, 'eng'),
        ],
        subtitle: [SubtitleTrack('1', null, 'por', codec: 'hdmv_pgs_subtitle')],
      ),
    );
    await pumpEventQueue();
    expect(props['aid'], '1', reason: 'no saved choice: file default');
    await m.choose(TrackKind.audio, m.of(TrackKind.audio)[1]);
    await m.choose(TrackKind.subtitle, m.of(TrackKind.subtitle).single);
    expect(props, containsPair('aid', '2'));
    expect(props, containsPair('sub-visibility', 'yes'));

    await m.prepare();
    expect(props['aid'], 'auto');
    tracks.add(const Tracks());
    tracks.add(
      const Tracks(
        audio: [AudioTrack('1', null, 'en'), AudioTrack('2', null, 'pt')],
        subtitle: [
          SubtitleTrack('1', null, 'eng', codec: 'subrip'),
          SubtitleTrack('2', null, 'pt-BR', codec: 'subrip'),
        ],
      ),
    );
    await pumpEventQueue();
    expect(props['aid'], '1');
    expect(props['sid'], '2');
    expect(props['sub-visibility'], 'no', reason: 'text is drawn by the app');
  });
}
