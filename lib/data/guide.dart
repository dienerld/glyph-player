import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:xml/xml_events.dart';

import 'database.dart';

/// One programme of a channel, in local time.
class Programme {
  const Programme({
    required this.start,
    required this.stop,
    required this.title,
  });
  final DateTime start, stop;
  final String title;

  /// How much of it has passed at [now], from 0 to 1.
  double progressAt(DateTime now) =>
      (now.difference(start).inSeconds / stop.difference(start).inSeconds)
          .clamp(0, 1)
          .toDouble();
}

class NowNext {
  const NowNext({this.now, this.next});
  final Programme? now, next;
}

/// Lists and guides do not always agree on the case of an id.
String normalizeGuideId(String? id) => (id ?? '').trim().toLowerCase();

/// Address of the XMLTV guide on the server of [playlistUrl]: servers that
/// give the list at `get.php` give the guide at `xmltv.php`, with the same
/// login. Null for any other address. Carries credentials, like the list's.
Uri? guideUrl(String playlistUrl) {
  final uri = Uri.tryParse(playlistUrl);
  const list = '/get.php';
  if (uri == null || !uri.path.endsWith(list)) return null;
  final user = uri.queryParameters['username'] ?? '';
  final password = uri.queryParameters['password'] ?? '';
  if (user.isEmpty || password.isEmpty) return null;
  final folder = uri.path.substring(0, uri.path.length - list.length);
  return uri.replace(
    path: '$folder/xmltv.php',
    queryParameters: {'username': user, 'password': password},
  );
}

/// Reads the programmes of an XMLTV document. Entries without a channel, a
/// title or valid times are skipped. Throws a [FormatException] when the
/// document is not XMLTV or was cut short.
Stream<(String, Programme)> parseXmltv(Stream<String> chunks) async* {
  String? channel, title;
  DateTime? start, stop;
  var inTitle = false, complete = false;
  await for (final events in _cutAtTags(
    chunks,
  ).transform(XmlEventDecoder(validateNesting: true))) {
    for (final e in events) {
      switch (e) {
        case XmlStartElementEvent(name: 'programme', :final attributes):
          String? attr(String name) =>
              attributes.where((a) => a.name == name).firstOrNull?.value;
          channel = normalizeGuideId(attr('channel'));
          start = _time(attr('start'));
          stop = _time(attr('stop'));
          title = null;
        case XmlStartElementEvent(name: 'title', :final isSelfClosing):
          // Only the first title: others are translations.
          inTitle = !isSelfClosing && title == null;
        case XmlTextEvent(:final value) when inTitle:
          title = (title ?? '') + value;
        case XmlCDATAEvent(:final value) when inTitle:
          title = (title ?? '') + value;
        case XmlEndElementEvent(name: 'title'):
          inTitle = false;
        case XmlEndElementEvent(name: 'programme'):
          final t = title?.trim() ?? '';
          if (channel != null &&
              channel.isNotEmpty &&
              t.isNotEmpty &&
              start != null &&
              stop != null &&
              stop.isAfter(start)) {
            yield (channel, Programme(start: start, stop: stop, title: t));
          }
        case XmlEndElementEvent(name: 'tv'):
          complete = true;
      }
    }
  }
  if (!complete) throw const FormatException('incomplete guide');
}

/// Moves the chunk boundaries to the start of a tag: the decoder leaves an
/// entity like `&amp;` as is when a boundary falls inside it.
Stream<String> _cutAtTags(Stream<String> chunks) async* {
  var rest = '';
  await for (final chunk in chunks) {
    rest += chunk;
    final cut = rest.lastIndexOf('<');
    if (cut <= 0) continue;
    yield rest.substring(0, cut);
    rest = rest.substring(cut);
  }
  yield rest;
}

final _timePattern = RegExp(
  r'^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)?(?:\s*([+-])(\d\d):?(\d\d))?',
);

/// `20261231213000 -0300`. Without an offset the time is UTC.
DateTime? _time(String? text) {
  final m = _timePattern.firstMatch(text?.trim() ?? '');
  if (m == null) return null;
  int n(int group) => int.parse(m[group] ?? '0');
  final offset = Duration(hours: n(8), minutes: n(9));
  final utc = DateTime.utc(n(1), n(2), n(3), n(4), n(5), n(6));
  return (m[7] == '-' ? utc.add(offset) : utc.subtract(offset)).toLocal();
}

/// Replaces the guide in the DB at [dbPath] with the programmes of [file]
/// that have not ended, in a separate isolate.
Future<int> importGuide(String dbPath, File file) => Isolate.run(() async {
  final now = DateTime.now();
  final programmes = await parseXmltv(
    file.openRead().transform(const Utf8Decoder(allowMalformed: true)),
  ).where((p) => p.$2.stop.isAfter(now)).toList();
  if (programmes.isEmpty) throw const FormatException('empty guide');
  final db = Db.open(dbPath);
  try {
    db.replaceGuide(programmes);
  } finally {
    db.close();
  }
  return programmes.length;
});
