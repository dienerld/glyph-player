import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/guide.dart';
import 'package:glyph_player/data/m3u_parser.dart';
import 'package:sqlite3/sqlite3.dart';

Future<List<(String, Programme)>> parse(String xml) =>
    // Small chunks: tags and text get split like in a real file read.
    parseXmltv(
      Stream.fromIterable([
        for (var i = 0; i < xml.length; i += 7)
          xml.substring(i, i + 7 > xml.length ? xml.length : i + 7),
      ]),
    ).toList();

String programme(String start, String stop, {String title = 'Jornal'}) =>
    '<programme start="$start" stop="$stop" channel="Globo.BR">'
    '<title>$title</title><desc>x</desc></programme>';

void main() {
  group('guideUrl', () {
    test('uses the login of the list and drops its other options', () {
      expect(
        guideUrl(
          'http://h:8080/a/get.php?username=U&password=P%26&type=m3u_plus',
        ).toString(),
        'http://h:8080/a/xmltv.php?username=U&password=P%26',
      );
    });
    test('is null for lists that are not from such a server', () {
      expect(guideUrl('http://h/list.m3u'), isNull);
      expect(guideUrl('http://h/get.php?username=U'), isNull);
      expect(guideUrl(''), isNull);
    });
  });

  group('parseXmltv', () {
    test('reads times with an offset and entities in the title', () async {
      final r = await parse(
        '<?xml version="1.0"?><tv><channel id="Globo.BR"/>'
        '${programme('20261231213000 -0300', '20270101010000 +0000', title: 'A &amp; B')}'
        '${programme('20270101010000 +0000', '20270101020000 +0000')}</tv>',
      );
      expect(r, hasLength(2));
      expect(r[0].$2.title, 'A & B');
      expect(r[0].$2.start.toUtc(), DateTime.utc(2027, 1, 1, 0, 30));
      expect(r[1].$1, 'globo.br');
      expect(r[1].$2.start.toUtc(), DateTime.utc(2027, 1, 1, 1));
    });

    test('skips entries with bad times or no title', () async {
      final r = await parse(
        '<tv>${programme('soon', '20270101000000')}'
        '${programme('20270101000000', '20270101000000')}'
        '${programme('20270101000000', '20270101010000', title: ' ')}'
        '${programme('20270101000000', '20270101010000')}</tv>',
      );
      expect(r.single.$2.start.toUtc(), DateTime.utc(2027));
    });

    test('refuses a cut document and other content', () async {
      final ok = programme('20270101000000', '20270101010000');
      await expectLater(parse('<tv>$ok'), throwsFormatException);
      await expectLater(parse('not found'), throwsFormatException);
    });
  });

  group('Db', () {
    final now = DateTime(2027, 1, 1, 20, 30);
    Programme p(int fromMin, int toMin, String title) => Programme(
      start: now.add(Duration(minutes: fromMin)),
      stop: now.add(Duration(minutes: toMin)),
      title: title,
    );

    test('guideAt gives the current and the next programme', () {
      final db = Db.memory();
      addTearDown(db.close);
      db.replaceGuide([
        ('a', p(-90, -30, 'ended')),
        ('a', p(-30, 30, 'on')),
        ('a', p(30, 60, 'next')),
        ('a', p(60, 90, 'later')),
        ('overlap', p(-60, 30, 'older')),
        ('overlap', p(-10, 30, 'newer')),
        ('gap', p(15, 30, 'soon')),
        ('far', p(60 * 13, 60 * 14, 'tomorrow')),
      ]);
      final g = db.guideAt(now);
      expect((g['a']!.now!.title, g['a']!.next!.title), ('on', 'next'));
      expect(g['a']!.now!.progressAt(now), 0.5);
      expect(g['overlap']!.now!.title, 'newer');
      expect((g['gap']!.now, g['gap']!.next!.title), (null, 'soon'));
      expect(g.containsKey('far'), isFalse);
    });

    test('schedule lists the current programme and the later ones', () {
      final db = Db.memory();
      addTearDown(db.close);
      db.replaceGuide([
        ('a', p(-90, -30, 'ended')),
        ('a', p(-60, 30, 'overlapped')),
        ('a', p(-30, 30, 'on')),
        ('a', p(60 * 30, 60 * 31, 'tomorrow')),
        ('a', p(30, 60, 'next')),
        ('b', p(-5, 5, 'other')),
        ('gap', p(15, 30, 'soon')),
      ]);
      List<String> titles(String id) => [
        for (final p in db.schedule(id, now)) p.title,
      ];
      expect(titles('a'), ['on', 'next', 'tomorrow']);
      expect(titles('gap'), ['soon']);
      expect(titles('none'), isEmpty);
    });

    test('a failed replacement keeps the current guide', () {
      final db = Db.memory();
      addTearDown(db.close);
      db.replaceGuide([('a', p(-5, 5, 'on'))]);
      Iterable<(String, Programme)> broken() sync* {
        yield ('b', p(-5, 5, 'x'));
        throw StateError('cut');
      }

      expect(() => db.replaceGuide(broken()), throwsStateError);
      expect(db.guideAt(now).keys, ['a']);
    });

    test('an existing database gains the guide column', () async {
      final dir = await Directory.systemTemp.createTemp('guide');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/g.db';
      Db.open(path).close();
      sqlite3.open(path)
        ..execute('ALTER TABLE streams DROP COLUMN guide_id')
        ..execute(
          'INSERT INTO streams(type,id,name,grp,logo,url,run) '
          "VALUES('live','1','A','G','','u',1)",
        )
        ..close();
      final db = Db.open(path);
      addTearDown(db.close);
      expect(db.channels('live', 'G').single.guideId, '');
      final entries = await parseM3u(
        Stream.fromIterable([
          '#EXTINF:-1 tvg-id="Globo.BR" group-title="G",A',
          'http://h/live/U/P/1.ts',
        ]),
      ).toList();
      db.upsertBatch(entries, 2);
      expect(db.channels('live', 'G').single.guideId, 'globo.br');
    });
  });
}
