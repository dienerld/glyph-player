import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/history_identity.dart';

Channel movie(String id, String name) => Channel(
  type: 'movie',
  id: id,
  name: name,
  group: 'private',
  logo: 'https://example.invalid/private',
  url: 'https://example.invalid/user/secret/$id',
);
void main() {
  test(
    'episodes can match without a year; incomplete titles and movies cannot',
    () {
      const episode = HistoryIdentity(
        kind: 'series',
        title: 'Gachiakuta',
        season: 1,
        episode: 2,
      );
      expect(episode.metadataComplete, isTrue);
      expect(
        const HistoryIdentity(
          kind: 'series',
          title: 'Gachiakuta',
        ).metadataComplete,
        isFalse,
      );
      expect(
        const HistoryIdentity(
          kind: 'series',
          title: '',
          season: 1,
          episode: 2,
        ).metadataComplete,
        isFalse,
      );
      expect(
        const HistoryIdentity(kind: 'movie', title: 'Filme').metadataComplete,
        isFalse,
      );
      expect(
        episode.key,
        isNot(
          const HistoryIdentity(
            kind: 'series',
            title: 'Gachiakuta',
            year: 2025,
            season: 1,
            episode: 2,
          ).key,
        ),
      );
      expect(
        episode.key,
        isNot(
          const HistoryIdentity(
            kind: 'series',
            title: 'Gachiakuta',
            season: 2,
            episode: 2,
          ).key,
        ),
      );
    },
  );
  test(
    'same metadata shares identity, independent of provider and quality',
    () {
      final a = HistoryIdentity.of(
        movie('private-token-a', 'Ação (2020) [4K]'),
      );
      final b = HistoryIdentity.of(
        movie('private-token-b', 'Acao (2020) [HD]'),
      );
      expect(a.key, b.key);
      expect(a.toJson().toString(), isNot(contains('private')));
      expect(a.toJson().toString(), isNot(contains('secret')));
      expect(a.key, isNot(contains('token')));
    },
  );
  test(
    'remakes and episodes remain separate; TMDB identity requires confirmation',
    () {
      final a = HistoryIdentity.of(movie('a', 'O Filme (1990)'));
      final b = HistoryIdentity.of(movie('b', 'O Filme (2020)'));
      expect(a.key, isNot(b.key));
      expect(a.withTmdb(12).key, 'tmdb:movie:12');
      final ep = Channel(
        type: 'series',
        id: 'secret',
        name: 'Serie S02E03 [HD]',
        group: '',
        logo: '',
        url: '',
      );
      final identity = HistoryIdentity.of(ep);
      expect(identity.season, 2);
      expect(identity.episode, 3);
      expect(identity.withTmdb(42).key, 'tmdb:series:42:s2:e3');
    },
  );
}
