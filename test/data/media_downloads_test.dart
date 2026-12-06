import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/media_downloads.dart';

void main() {
  late Directory tmp;
  late Db db;
  late HttpServer server;
  late MediaDownloads downloads;
  Channel item(
    String id, {
    String path = '/video.mp4',
    String name = 'Filme',
  }) => Channel(
    type: 'movie',
    id: id,
    name: name,
    group: '',
    logo: '',
    url: 'http://127.0.0.1:${server.port}$path',
  );
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('glyph-download-test');
    db = Db.memory();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    downloads = MediaDownloads(db, directory: () async => tmp);
  });
  tearDown(() async {
    downloads.dispose();
    await server.close(force: true);
    db.close();
    await tmp.delete(recursive: true);
  });

  test(
    'persists completed path, reports progress, and detects removed file',
    () async {
      var requests = 0;
      server.listen((r) {
        requests++;
        r.response.contentLength = 4;
        r.response.add([0, 1, 2, 3]);
        r.response.close();
      });
      final movie = item('one', name: '../CON: Film/Part?');
      await downloads.start(movie);
      final path = downloads.localPath(movie)!;
      expect(await File(path).readAsBytes(), [0, 1, 2, 3]);
      expect(path, startsWith('${tmp.path}/Glyph Player/'));
      expect(File('$path.part').existsSync(), isFalse);
      expect(downloads.jobs[downloads.key(movie)]!.received, 4);
      expect(downloads.jobs[downloads.key(movie)]!.total, 4);
      final reopened = MediaDownloads(db, directory: () async => tmp);
      expect(reopened.localPath(movie), path);
      reopened.dispose();
      await downloads.start(movie);
      expect(requests, 1);
      await File(path).delete();
      expect(downloads.localPath(movie), isNull);
      await downloads.start(movie);
      expect(requests, 2);
    },
  );

  test('same titles produce independent files', () async {
    server.listen((r) {
      r.response.write('video');
      r.response.close();
    });
    final a = item('a'), b = item('b');
    await Future.wait([downloads.start(a), downloads.start(b)]);
    expect(downloads.localPath(a), isNot(downloads.localPath(b)));
  });

  test('rejects manifest URLs before connecting', () async {
    await downloads.start(item('hls', path: '/video.m3u8?token=example'));
    expect(downloads.jobs.values.single.error, contains('HLS/DASH'));
    expect(downloads.localPath(item('hls')), isNull);
  });

  test(
    'rejects manifest returned from an opaque URL and removes partial files',
    () async {
      server.listen((r) {
        r.response.write('#EXTM3U\n#EXT-X-VERSION:3');
        r.response.close();
      });
      final movie = item('manifest', path: '/play/example');
      await downloads.start(movie);
      expect(
        downloads.jobs.values.single.error,
        contains('arquivo de vídeo direto'),
      );
      expect(downloads.localPath(movie), isNull);
      expect(tmp.listSync(recursive: true).whereType<File>(), isEmpty);
    },
  );

  test('rejects a manifest header split across network chunks', () async {
    server.listen((r) async {
      r.response.write('#');
      await r.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      r.response.write('EXTM3U\n#EXT-X-VERSION:3');
      await r.response.close();
    });
    final movie = item('split', path: '/play/example');
    await downloads.start(movie);
    expect(
      downloads.jobs.values.single.error,
      contains('arquivo de vídeo direto'),
    );
    expect(downloads.localPath(movie), isNull);
    expect(tmp.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('empty responses cannot become completed downloads', () async {
    server.listen((r) {
      r.response.close();
    });
    await downloads.start(item('empty'));
    expect(downloads.jobs.values.single.error, contains('vazio'));
    expect(tmp.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('network error is safe to show and retry succeeds', () async {
    var fail = true;
    server.listen((r) {
      if (fail) {
        r.response.statusCode = 403;
      } else {
        r.response.write('video');
      }
      r.response.close();
    });
    final movie = item('retry');
    await downloads.start(movie);
    expect(downloads.jobs.values.single.error, isNot(contains('127.0.0.1')));
    expect(tmp.listSync(recursive: true).whereType<File>(), isEmpty);
    fail = false;
    await downloads.start(movie);
    expect(downloads.localPath(movie), isNotNull);
  });

  test('cancel aborts request, cleans partials, and allows retry', () async {
    final started = Completer<void>();
    server.listen((r) async {
      r.response.add(List.filled(1024, 42));
      await r.response.flush();
      if (!started.isCompleted) started.complete();
    });
    final movie = item('cancel');
    final task = downloads.start(movie);
    await started.future;
    downloads.cancel(movie);
    await task.timeout(const Duration(seconds: 5));
    expect(downloads.localPath(movie), isNull);
    expect(downloads.jobs.values.single.running, isFalse);
    expect(downloads.jobs.values.single.error, isNull);
    expect(tmp.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('duplicate starts share one transfer and limit is two', () async {
    final entered = Completer<void>();
    var requests = 0;
    final responses = <HttpResponse>[];
    server.listen((r) {
      responses.add(r.response);
      if (++requests == 2) entered.complete();
    });
    final a = item('a'), b = item('b'), c = item('c');
    final first = downloads.start(a);
    await downloads.start(a);
    final second = downloads.start(b);
    await entered.future;
    await downloads.start(c);
    expect(downloads.jobs[downloads.key(c)]!.error, contains('dois downloads'));
    for (final response in responses) {
      response.write('video');
      await response.close();
    }
    await Future.wait([first, second]);
    expect(requests, 2);
  });
}
