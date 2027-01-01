import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/database.dart';
import 'package:glyph_player/data/playlist_url_store.dart';
import 'package:glyph_player/state/providers.dart';

class _Store implements PlaylistUrlStore {
  _Store(this.url);
  final String? url;
  @override
  Future<String?> read() async => url;
  @override
  Future<void> write(String u) async {}
}

String xmltvTime(DateTime t) =>
    '${t.toUtc().toIso8601String().replaceAll(RegExp('[-:T]'), '').substring(0, 14)} +0000';

void main() {
  test('downloads the guide once, and keeps it when the server fails', () async {
    final tmp = await Directory.systemTemp.createTemp('guide');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final now = DateTime.now();
    final paths = <String>[];
    var ok = true;
    server.listen((r) {
      paths.add(r.uri.path);
      r.response.write(
        ok
            ? '<tv><programme channel="A" '
                  'start="${xmltvTime(now.subtract(const Duration(hours: 1)))}" '
                  'stop="${xmltvTime(now.add(const Duration(hours: 1)))}">'
                  '<title>Jornal</title></programme></tv>'
            : '<tv>',
      );
      r.response.close();
    });
    final app = AppPaths(
      dbPath: '${tmp.path}/g.db',
      downloadPath: '${tmp.path}/p.m3u',
    );
    final db = Db.open(app.dbPath);
    final c = ProviderContainer(
      overrides: [
        dbProvider.overrideWithValue(db),
        appPathsProvider.overrideWithValue(app),
        playlistUrlStoreProvider.overrideWithValue(
          _Store(
            'http://127.0.0.1:${server.port}/get.php?username=U&password=P',
          ),
        ),
      ],
    );
    addTearDown(() async {
      c.dispose();
      db.close();
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });

    final updater = c.read(guideUpdaterProvider.notifier);
    expect(c.read(guideProvider), isEmpty);
    await updater.refreshIfStale();
    expect(c.read(guideProvider)['a']!.now!.title, 'Jornal');
    expect(c.read(guideUpdaterProvider), isNotNull);
    await updater.refreshIfStale();
    expect(paths, ['/xmltv.php'], reason: 'still fresh');

    ok = false;
    await updater.refresh();
    expect(paths, hasLength(2));
    expect(c.read(guideProvider), contains('a'));
    expect(tmp.listSync().where((f) => f.path.endsWith('.guide')), isEmpty);
  });
}
