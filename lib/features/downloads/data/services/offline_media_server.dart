import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:nexora/features/downloads/data/services/offline_cipher.dart';

/// Feeds one encrypted video to the platform player.
///
/// The player only takes a URL or a plain file, and a plain file is exactly
/// what must never exist. So for as long as the video is open, a tiny server
/// on the phone's own loopback address decrypts whatever range the player asks
/// for, in memory. It is unreachable from other devices, and its address
/// carries a random token so another app on the phone can't guess it.
class OfflineMediaServer {
  final SendPort _stop;
  final String url;

  OfflineMediaServer._(this._stop, this.url);

  static Future<OfflineMediaServer> start({
    required String path,
    required String extension,
    required Uint8List key,
    required Uint8List nonce,
  }) async {
    final token = OfflineCipher.randomBytes(
      16,
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final route = '/$token.${extension.isEmpty ? 'mp4' : extension}';

    final ready = ReceivePort();
    final isolate = await Isolate.spawn(
      _serve,
      (ready.sendPort, path, route, key, nonce),
      onError: ready.sendPort,
      errorsAreFatal: false,
    );
    try {
      final started = await ready.first.timeout(const Duration(seconds: 10));
      if (started is! (int, SendPort)) {
        throw StateError('Offline media server: $started');
      }
      final (port, stop) = started;
      // iOS allows plain HTTP to "localhost" but not to a bare IP address;
      // Android's network security config names the IP.
      final host = Platform.isIOS ? 'localhost' : '127.0.0.1';
      return OfflineMediaServer._(stop, 'http://$host:$port$route');
    } catch (_) {
      isolate.kill(priority: Isolate.immediate);
      rethrow;
    }
  }

  /// Closes the socket from inside the isolate. Killing the isolate instead
  /// would leave the port open and the player's connections hanging.
  void stop() => _stop.send(null);

  static const int _chunk = 64 * 1024;

  static Future<void> _serve(
    (SendPort, String, String, Uint8List, Uint8List) args,
  ) async {
    final (ready, path, route, key, nonce) = args;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stop = ReceivePort();
    ready.send((server.port, stop.sendPort));
    stop.first.then((_) async {
      await server.close(force: true);
      Isolate.exit();
    });
    server.listen((request) async {
      final response = request.response;
      try {
        if (request.uri.path != route ||
            (request.method != 'GET' && request.method != 'HEAD')) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        final file = File(path);
        final length = await file.length();
        final range = parseRange(
          request.headers.value(HttpHeaders.rangeHeader),
          length,
        );
        if (range == null) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
          await response.close();
          return;
        }
        final (start, end, partial) = range;
        response.headers
          ..set(HttpHeaders.contentTypeHeader, _mimeOf(route))
          ..set(HttpHeaders.acceptRangesHeader, 'bytes')
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
        if (partial) {
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${end - 1}/$length',
          );
        }
        response.contentLength = end - start;
        if (request.method == 'GET') {
          // addStream, so reading pauses when the player's buffer is full.
          await response.addStream(_decrypted(file, start, end, key, nonce));
        }
        await response.close();
      } catch (_) {
        // The player drops connections on every seek; nothing to answer.
      }
    });
  }

  static Stream<List<int>> _decrypted(
    File file,
    int start,
    int end,
    Uint8List key,
    Uint8List nonce,
  ) async* {
    final cipher = OfflineCipher(key, nonce);
    final input = await file.open();
    try {
      await input.setPosition(start);
      var at = start;
      while (at < end) {
        final bytes = await input.read(min(_chunk, end - at));
        if (bytes.isEmpty) return;
        cipher.apply(bytes, at);
        at += bytes.length;
        yield bytes;
      }
    } finally {
      await input.close();
    }
  }

  /// `(start, endExclusive, isPartial)`, or null when it can't be satisfied.
  static (int, int, bool)? parseRange(String? header, int length) {
    final match = RegExp(
      r'^bytes=(\d*)-(\d*)$',
    ).firstMatch(header?.replaceAll(' ', '') ?? '');
    if (match == null) return (0, length, false);
    final from = int.tryParse(match.group(1)!);
    final to = int.tryParse(match.group(2)!);
    if (from == null) {
      if (to == null) return (0, length, false);
      if (to == 0 || length == 0) return null;
      return (max(0, length - to), length, true); // the last `to` bytes
    }
    if (from >= length || (to != null && to < from)) return null;
    return (from, to == null ? length : min(to + 1, length), true);
  }

  static String _mimeOf(String route) =>
      switch (route.substring(route.lastIndexOf('.') + 1).toLowerCase()) {
        'mov' => 'video/quicktime',
        'm4v' => 'video/x-m4v',
        'webm' => 'video/webm',
        'mkv' => 'video/x-matroska',
        _ => 'video/mp4',
      };
}
