import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/media_downloads.dart';
import 'package:glyph_player/data/stream_entry.dart';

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

  test(
    'removes only the selected download, preserves library data, and allows re-download',
    () async {
      server.listen((r) {
        r.response.write('video');
        r.response.close();
      });
      final a = item('remove'), b = item('keep');
      final run = db.beginRun();
      db.upsertBatch([
        for (final entry in [a, b])
          StreamEntry(
            type: StreamType.movie,
            id: entry.id,
            name: entry.name,
            group: entry.group,
            logo: entry.logo,
            url: entry.url,
          ),
      ], run);
      db.finishRun(run);
      db.setFavorite(a.type, a.id, true);
      db.saveProgress(a.type, a.id, 1000, 10000, DateTime.now());
      await downloads.start(a);
      await downloads.start(b);
      final path = downloads.localPath(a)!;
      final otherPath = downloads.localPath(b)!;
      expect(await downloads.remove(a, expectedPath: path), isNull);
      expect(File(path).existsSync(), isFalse);
      expect(File(path).parent.existsSync(), isFalse);
      expect(File(otherPath).existsSync(), isTrue);
      expect(downloads.localPath(a), isNull);
      expect(db.setting(downloads.key(a)), isNull);
      expect(db.channels('movie', '').map((entry) => entry.id), contains(a.id));
      expect(db.isFavorite(a.type, a.id), isTrue);
      expect(db.progressOf(a.type, a.id)!.positionMs, 1000);
      expect(downloads.jobs.containsKey(downloads.key(a)), isFalse);
      await downloads.start(a);
      expect(downloads.localPath(a), isNotNull);
      expect(downloads.localPath(a), isNot(path));
    },
  );

  test('keeps extra files in a download directory', () async {
    server.listen((r) {
      r.response.write('video');
      r.response.close();
    });
    final movie = item('extra');
    await downloads.start(movie);
    final path = downloads.localPath(movie)!;
    final extra = File('${File(path).parent.path}/notes.txt');
    await extra.writeAsString('keep');
    expect(await downloads.remove(movie, expectedPath: path), isNull);
    expect(await extra.readAsString(), 'keep');
    expect(File(path).existsSync(), isFalse);
  });

  test(
    'clears a stale record when the file has already been removed',
    () async {
      final movie = item('missing');
      final path = '${tmp.path}/missing.mp4';
      db.setSetting(downloads.key(movie), path);
      expect(await downloads.remove(movie, expectedPath: path), isNull);
      expect(db.setting(downloads.key(movie)), isNull);
      final missingFolderPath = '${tmp.path}/missing-folder/video.mp4';
      db.setSetting(downloads.key(movie), missingFolderPath);
      expect(
        await downloads.remove(movie, expectedPath: missingFolderPath),
        isNull,
      );
      expect(db.setting(downloads.key(movie)), isNull);
    },
  );

  test(
    'rejects an outdated confirmation without deleting a newer download',
    () async {
      final movie = item('changed');
      final file = File('${tmp.path}/new.mp4');
      await file.writeAsString('new');
      db.setSetting(downloads.key(movie), file.path);
      expect(
        await downloads.remove(movie, expectedPath: '${tmp.path}/old.mp4'),
        isNotNull,
      );
      expect(await file.readAsString(), 'new');
      expect(downloads.localPath(movie), file.path);
    },
  );

  test('refuses replaced directories and symlinks', () async {
    final movie = item('replaced');
    final folder = await Directory('${tmp.path}/folder').create();
    db.setSetting(downloads.key(movie), folder.path);
    expect(await downloads.remove(movie, expectedPath: folder.path), isNotNull);
    expect(folder.existsSync(), isTrue);
    expect(db.setting(downloads.key(movie)), folder.path);
    if (!Platform.isWindows) {
      final target = File('${tmp.path}/target.mp4');
      await target.writeAsString('keep');
      final link = await Link('${tmp.path}/link.mp4').create(target.path);
      db.setSetting(downloads.key(movie), link.path);
      expect(await downloads.remove(movie, expectedPath: link.path), isNotNull);
      expect(await target.readAsString(), 'keep');
      expect(link.existsSync(), isTrue);
    }
  });

  test(
    'failed deletion retains the download and allows retry',
    () async {
      final movie = item('locked');
      final parent = await Directory('${tmp.path}/locked').create();
      final file = File('${parent.path}/video.mp4');
      await file.writeAsString('video');
      db.setSetting(downloads.key(movie), file.path);
      for (final mode in ['500', '000']) {
        expect(Process.runSync('chmod', [mode, parent.path]).exitCode, 0);
        try {
          expect(
            await downloads.remove(movie, expectedPath: file.path),
            contains('Não foi possível remover'),
          );
          expect(db.setting(downloads.key(movie)), file.path);
          expect(downloads.isRemoving(movie), isFalse);
        } finally {
          Process.runSync('chmod', ['700', parent.path]);
        }
        expect(file.existsSync(), isTrue);
      }
      expect(await downloads.remove(movie, expectedPath: file.path), isNull);
    },
    skip: !Platform.isLinux,
  );

  test(
    'removal blocks duplicate requests and new transfers until complete',
    () async {
      final movie = item('busy');
      final file = File('${tmp.path}/busy.mp4');
      await file.writeAsString('video');
      db.setSetting(downloads.key(movie), file.path);
      final removal = downloads.remove(movie, expectedPath: file.path);
      expect(downloads.isRemoving(movie), isTrue);
      expect(await downloads.remove(movie, expectedPath: file.path), isNotNull);
      await downloads.start(movie);
      expect(downloads.jobs, isEmpty);
      expect(await removal, isNull);
      expect(downloads.isRemoving(movie), isFalse);
    },
  );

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
