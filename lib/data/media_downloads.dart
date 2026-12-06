import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'database.dart';
import 'downloader.dart';

class MediaDownload {
  int received = 0;
  int? total;
  String? error;
  bool running = true;
  bool cancelled = false;
  final client = http.Client();
}

/// Keeps transfers alive across navigation. Only completed paths are persisted;
/// playlist credentials never enter filenames or error messages.
class MediaDownloads extends ChangeNotifier {
  MediaDownloads(this.db, {Future<Directory?> Function()? directory})
    : directory = directory ?? getDownloadsDirectory;
  final Db db;
  final Future<Directory?> Function() directory;
  final Map<String, MediaDownload> jobs = {};
  bool _disposed = false;
  final Set<String> _removing = {};

  bool isRemoving(Channel item) => _removing.contains(key(item));

  String key(Channel item) => 'media_download:${item.type}:${item.id}';

  String? localPath(Channel item) {
    final path = db.setting(key(item));
    return path != null && File(path).existsSync() ? path : null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void cancel(Channel item) {
    final job = jobs[key(item)];
    if (job == null || !job.running) return;
    job.cancelled = true;
    job.client.close();
  }

  Future<void> start(Channel item) async {
    final id = key(item);
    if (_disposed ||
        isRemoving(item) ||
        jobs[id]?.running == true ||
        localPath(item) != null) {
      return;
    }
    final job = MediaDownload();
    jobs[id] = job;
    _notify();
    File? dest;
    try {
      if (jobs.values.where((j) => j.running).length > 2) {
        throw const FormatException(
          'Já há dois downloads ativos. Aguarde um terminar.',
        );
      }
      final uri = Uri.parse(item.url);
      if (item.type == 'live' || !['http', 'https'].contains(uri.scheme)) {
        throw const FormatException('Este endereço não permite download.');
      }
      if (RegExp(r'\.(m3u8?|mpd)$', caseSensitive: false).hasMatch(uri.path)) {
        throw const FormatException(
          'Download disponível apenas para arquivos diretos, sem HLS/DASH.',
        );
      }
      final base = await directory();
      if (base == null) throw const FileSystemException();
      final folder = Directory(p.join(base.path, 'Glyph Player'));
      await folder.create(recursive: true);
      if (job.cancelled || _disposed) return;
      var title = item.name
          .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
          .trim();
      title = String.fromCharCodes(title.runes.take(48));
      final ext = p.extension(uri.path).toLowerCase();
      final suffix =
          ['.mp4', '.mkv', '.avi', '.mov', '.webm', '.ts', '.m4v'].contains(ext)
          ? ext
          : '.video';
      // A private directory makes simultaneous titles safe without overwriting
      // user files or exposing stream IDs in the filesystem.
      final target = await folder.createTemp('video-');
      dest = File(
        p.join(
          target.path,
          'video-${title.isEmpty ? 'sem-titulo' : title}$suffix',
        ),
      );
      var lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
      await downloadTo(
        uri,
        dest,
        client: job.client,
        mediaOnly: true,
        onProgress: (received, total) {
          job.received = received;
          job.total = total;
          final now = DateTime.now();
          if (now.difference(lastUpdate).inMilliseconds >= 200) {
            lastUpdate = now;
            _notify();
          }
        },
      );
      if (job.cancelled || _disposed) {
        if (await dest.exists()) await dest.delete();
      } else {
        db.setSetting(id, dest.path);
      }
    } on FormatException catch (e) {
      job.error = e.message;
    } on FileSystemException {
      job.error =
          'Não foi possível salvar. Verifique espaço e permissão na pasta Downloads.';
    } catch (_) {
      job.error = 'O download falhou. Verifique sua conexão e tente novamente.';
    } finally {
      if (job.cancelled) job.error = null;
      job.running = false;
      job.client.close();
      if (dest != null && !dest.existsSync()) {
        // Remove only the private, empty directory created for this transfer.
        try {
          await dest.parent.delete();
        } catch (_) {
          /* best effort */
        }
      }
      _notify();
    }
  }

  /// Deletes only the registered file, then clears its record. A failed delete
  /// keeps the record so the user can retry. Never recursively removes folders.
  Future<String?> remove(Channel item, {required String expectedPath}) async {
    final id = key(item);
    if (_disposed || isRemoving(item) || jobs[id]?.running == true) {
      return 'Aguarde a operação em andamento e tente novamente.';
    }
    if (db.setting(id) != expectedPath) {
      return 'O download mudou. Abra a confirmação novamente.';
    }
    _removing.add(id);
    _notify();
    try {
      final type = await FileSystemEntity.type(
        expectedPath,
        followLinks: false,
      );
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        return 'O arquivo mudou. Verifique o caminho antes de tentar novamente.';
      }
      try {
        await File(expectedPath).delete();
      } on FileSystemException {
        // Dart may report "not found" for an inaccessible file. Confirm
        // absence from a readable parent before forgetting the local copy.
        if (!await _confirmedAbsent(expectedPath)) rethrow;
      }
      if (!_disposed) {
        db.removeSetting(id);
        jobs.remove(id);
      }
      // Every download owns one video-* directory. Delete it only if empty;
      // keep any extra files the user may have placed there.
      final parent = Directory(p.dirname(expectedPath));
      if (p.basename(parent.path).startsWith('video-') &&
          p.basename(parent.parent.path) == 'Glyph Player') {
        try {
          await parent.delete();
        } on FileSystemException {
          // Missing/non-empty folders do not make file removal a failure.
        }
      }
      return null;
    } on FileSystemException {
      return 'Não foi possível remover. Feche o vídeo e verifique a permissão do arquivo.';
    } finally {
      _removing.remove(id);
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final job in jobs.values.where((j) => j.running)) {
      job.cancelled = true;
      job.client.close();
    }
    super.dispose();
  }
}

/// Walk to a readable parent. If it still contains the inaccessible directory,
/// absence is unproven and the download record must be kept for retry.
Future<bool> _confirmedAbsent(String path) async {
  var current = p.normalize(File(path).absolute.path);
  while (true) {
    final parent = p.dirname(current);
    if (parent == current) return false;
    try {
      final exists = await Directory(
        parent,
      ).list(followLinks: false).any((entry) => p.equals(entry.path, current));
      return !exists;
    } on FileSystemException {
      current = parent;
    }
  }
}
