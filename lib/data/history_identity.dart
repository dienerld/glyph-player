import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'database.dart';
import 'movie_title.dart';
import 'series_title.dart';
import 'title_fold.dart';

String historyEventId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String normalizeHistoryTitle(String title) => foldTitle(title)
    .replaceAll(RegExp(r'[^a-z0-9\u0080-\uffff]+'), ' ')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');

class HistoryIdentity {
  const HistoryIdentity({
    required this.kind,
    required this.title,
    this.year = 0,
    this.season = 0,
    this.episode = 0,
    this.tmdbId,
  });
  final String kind, title;
  final int year, season, episode;
  final int? tmdbId;
  factory HistoryIdentity.of(Channel item) {
    final series = parseSeriesName(item.name);
    final movie = parseMovieTitle(
      item.type == 'series' ? series.name : item.name,
    );
    return HistoryIdentity(
      kind: item.type,
      title: movie.title,
      year: movie.year ?? 0,
      season: item.type == 'series' ? series.season : 0,
      episode: item.type == 'series' ? series.episode : 0,
    );
  }
  factory HistoryIdentity.fromJson(Map<String, dynamic> json) =>
      HistoryIdentity(
        kind: json['kind'] as String,
        title: json['title'] as String,
        year: (json['year'] as num?)?.toInt() ?? 0,
        season: (json['season'] as num?)?.toInt() ?? 0,
        episode: (json['episode'] as num?)?.toInt() ?? 0,
        tmdbId: (json['tmdb_id'] as num?)?.toInt(),
      );
  // Episode lists commonly omit the release year. Exact normalized series,
  // season and episode can match across providers; an available year remains
  // part of the fingerprint, keeping known remakes separate. Movies still
  // require a year or a confirmed account association.
  bool get metadataComplete =>
      normalizeHistoryTitle(title).isNotEmpty &&
      ((kind == 'movie' && year > 0) || (kind == 'series' && episode > 0));
  String get fingerprint =>
      'title:${sha256.convert(utf8.encode(jsonEncode([kind, normalizeHistoryTitle(title), year, season, episode])))}';
  String get key => tmdbId == null
      ? fingerprint
      : 'tmdb:$kind:$tmdbId${kind == 'series' ? ':s$season:e$episode' : ''}';
  HistoryIdentity withTmdb(int id) {
    if (id <= 0) throw ArgumentError('ID TMDB inválido');
    return HistoryIdentity(
      kind: kind,
      title: title,
      year: year,
      season: season,
      episode: episode,
      tmdbId: id,
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'title': title,
    'year': year,
    'season': season,
    'episode': episode,
    if (tmdbId != null) 'tmdb_id': tmdbId,
  };
  String get label =>
      '$title${year > 0 ? ' ($year)' : ''}${kind == 'series' ? ' · T$season E$episode' : ''}';
  bool compatible(HistoryIdentity other) =>
      kind == other.kind &&
      (kind != 'series' ||
          (season == other.season && episode == other.episode));
}

class HistoryRecord {
  HistoryRecord({
    required this.key,
    required this.identity,
    required this.state,
    required this.revision,
    this.redirect,
  });
  final String key;
  final HistoryIdentity identity;
  final Map<String, dynamic> state;
  final int revision;
  final String? redirect;
  factory HistoryRecord.fromJson(Map<String, dynamic> json) => HistoryRecord(
    key: json['content_key'] as String,
    identity: HistoryIdentity.fromJson(
      Map<String, dynamic>.from(json['descriptor'] as Map),
    ),
    state: Map<String, dynamic>.from(json['state'] as Map),
    revision: (json['revision'] as num).toInt(),
    redirect: json['redirect_to'] as String?,
  );
  Map<String, dynamic> toJson() => {
    'content_key': key,
    'descriptor': identity.toJson(),
    'state': state,
    'revision': revision,
    'redirect_to': redirect,
  };
  int get positionMs => (state['position_ms'] as num).toInt();
  int get durationMs => (state['duration_ms'] as num).toInt();
}
