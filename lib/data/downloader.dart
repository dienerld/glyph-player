import 'dart:io';
import 'package:http/http.dart' as http;

/// Streams [url] to `dest.path + '.part'` and renames onto [dest] only after a
/// complete, correctly sized download. Any failure leaves [dest] untouched.
Future<void> downloadTo(
  Uri url,
  File dest, {
  http.Client? client,
  void Function(int received, int? total)? onProgress,
  bool mediaOnly = false,
  Duration idleTimeout = const Duration(seconds: 30),
}) async {
  final c = client ?? http.Client();
  final part = File('${dest.path}.part');
  try {
    final res = await c
        .send(http.Request('GET', url))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode}', uri: url);
    }
    final mime = res.headers['content-type']?.toLowerCase() ?? '';
    if (mediaOnly &&
        (mime.contains('mpegurl') ||
            mime.contains('dash+xml') ||
            mime.contains('text/html') ||
            mime.contains('application/json'))) {
      throw const FormatException(
        'O endereço não é um arquivo de vídeo direto.',
      );
    }
    var received = 0;
    final body = res.stream.timeout(idleTimeout);
    await (mediaOnly ? _mediaBody(body) : body)
        .map((chunk) {
          received += chunk.length;
          onProgress?.call(received, res.contentLength);
          return chunk;
        })
        .pipe(part.openWrite());
    if (mediaOnly && received == 0) {
      throw const FormatException('O servidor enviou um arquivo vazio.');
    }
    final expected = res.contentLength;
    if (expected != null && received != expected) {
      throw HttpException(
        'Truncated download: $received of $expected bytes',
        uri: url,
      );
    }
    await part.rename(dest.path);
  } catch (_) {
    if (await part.exists()) await part.delete();
    rethrow;
  } finally {
    if (client == null) c.close();
  }
}

// Inspect a bounded prefix across network chunks: a manifest header can be
// split between packets. The remainder of a large video still streams to disk.
Stream<List<int>> _mediaBody(Stream<List<int>> body) async* {
  List<int>? prefix = [];
  void validate(List<int> bytes) {
    final text = String.fromCharCodes(bytes.take(256)).trimLeft().toLowerCase();
    if (text.startsWith('#extm3u') ||
        text.startsWith('<?xml') ||
        text.startsWith('<mpd') ||
        text.startsWith('<!doctype html') ||
        text.startsWith('<html')) {
      throw const FormatException(
        'O endereço não é um arquivo de vídeo direto.',
      );
    }
  }

  await for (final chunk in body) {
    if (prefix == null) {
      yield chunk;
    } else {
      prefix.addAll(chunk);
      if (prefix.length >= 256) {
        validate(prefix);
        yield prefix;
        prefix = null;
      }
    }
  }
  if (prefix != null && prefix.isNotEmpty) {
    validate(prefix);
    yield prefix;
  }
}
