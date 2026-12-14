import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:nexora/features/downloads/data/services/offline_cipher.dart';

enum OfflineDownloadError {
  /// Connection dropped or timed out — worth retrying as is.
  network,

  /// The signed link was refused — fetch a fresh one.
  link,

  /// The phone is out of space.
  storage,
  other,
}

sealed class OfflineDownloadEvent {
  const OfflineDownloadEvent();
}

/// Headers are in: how big the file is and which version of it this is.
class OfflineDownloadStarted extends OfflineDownloadEvent {
  final int totalBytes;
  final String? etag;
  const OfflineDownloadStarted(this.totalBytes, this.etag);
}

class OfflineDownloadProgress extends OfflineDownloadEvent {
  final int receivedBytes;
  const OfflineDownloadProgress(this.receivedBytes);
}

class OfflineDownloadDone extends OfflineDownloadEvent {
  const OfflineDownloadDone();
}

class OfflineDownloadFailed extends OfflineDownloadEvent {
  final OfflineDownloadError error;
  const OfflineDownloadFailed(this.error);
}

class OfflineDownloadRequest {
  final String url;
  final String path;
  final Uint8List key;
  final Uint8List nonce;

  /// Version the bytes already at [path] came from. The server is told to
  /// resume only if the file is still that version.
  final String? etag;

  const OfflineDownloadRequest({
    required this.url,
    required this.path,
    required this.key,
    required this.nonce,
    this.etag,
  });
}

/// One running download. Downloading and encrypting happen in their own
/// isolate so a large lecture never stutters the UI, and the file only ever
/// touches the disk encrypted.
class OfflineDownload {
  final StreamController<OfflineDownloadEvent> _events =
      StreamController<OfflineDownloadEvent>();
  final ReceivePort _port = ReceivePort();
  Isolate? _isolate;
  bool _closed = false;

  OfflineDownload(OfflineDownloadRequest request) {
    _port.listen((message) {
      if (message is OfflineDownloadEvent) {
        _events.add(message);
        if (message is OfflineDownloadDone || message is OfflineDownloadFailed) {
          _close();
        }
      } else {
        // onExit / onError without a verdict: the isolate died.
        _events.add(const OfflineDownloadFailed(OfflineDownloadError.other));
        _close();
      }
    });
    Isolate.spawn(
      _run,
      (_port.sendPort, request),
      onExit: _port.sendPort,
      onError: _port.sendPort,
    ).then(
      (isolate) {
        _isolate = isolate;
        if (_closed) isolate.kill(priority: Isolate.immediate);
      },
      onError: (Object _) {
        if (_closed) return;
        _events.add(const OfflineDownloadFailed(OfflineDownloadError.other));
        _close();
      },
    );
  }

  /// Ends with exactly one Done or Failed, unless [cancel] is called.
  Stream<OfflineDownloadEvent> get events => _events.stream;

  /// Stops at once. What is on disk stays valid and can be resumed.
  void cancel() => _close();

  void _close() {
    if (_closed) return;
    _closed = true;
    _isolate?.kill(priority: Isolate.immediate);
    _port.close();
    _events.close();
  }

  static Future<void> _run((SendPort, OfflineDownloadRequest) args) async {
    final (port, request) = args;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      // Byte offsets must be those of the stored file.
      ..autoUncompress = false;
    OfflineDownloadEvent verdict;
    try {
      verdict = await _download(client, port, request);
    } on FileSystemException {
      verdict = const OfflineDownloadFailed(OfflineDownloadError.storage);
    } on IOException {
      verdict = const OfflineDownloadFailed(OfflineDownloadError.network);
    } on TimeoutException {
      verdict = const OfflineDownloadFailed(OfflineDownloadError.network);
    } catch (_) {
      verdict = const OfflineDownloadFailed(OfflineDownloadError.other);
    }
    client.close(force: true);
    Isolate.exit(port, verdict);
  }

  static Future<OfflineDownloadEvent> _download(
    HttpClient client,
    SendPort port,
    OfflineDownloadRequest request,
  ) async {
    final file = File(request.path);
    final etag = request.etag;
    // Without a version to check against, a partial file can't be trusted.
    var offset = etag != null && await file.exists() ? await file.length() : 0;

    final req = await client.getUrl(Uri.parse(request.url));
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (offset > 0) {
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      req.headers.set(HttpHeaders.ifRangeHeader, etag!);
    }
    final response = await req.close().timeout(const Duration(seconds: 30));

    switch (response.statusCode) {
      case HttpStatus.partialContent when offset > 0:
        break;
      case HttpStatus.ok:
        offset = 0; // a fresh start, or the file changed on the server
      case HttpStatus.requestedRangeNotSatisfiable:
        // Nothing left to ask for, or a stale partial. Start over next time.
        if (await file.exists()) await file.delete();
        return const OfflineDownloadFailed(OfflineDownloadError.network);
      case HttpStatus.forbidden || HttpStatus.unauthorized || HttpStatus.notFound || HttpStatus.gone:
        return const OfflineDownloadFailed(OfflineDownloadError.link);
      case >= 500:
        return const OfflineDownloadFailed(OfflineDownloadError.network);
      default:
        return const OfflineDownloadFailed(OfflineDownloadError.other);
    }

    final total = response.contentLength < 0
        ? 0
        : offset + response.contentLength;
    port.send(
      OfflineDownloadStarted(
        total,
        response.headers.value(HttpHeaders.etagHeader),
      ),
    );

    final cipher = OfflineCipher(request.key, request.nonce);
    final out = await file.open(
      mode: offset > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly,
    );
    final sinceReport = Stopwatch()..start();
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 45))) {
        final bytes = Uint8List.fromList(chunk);
        cipher.apply(bytes, offset);
        await out.writeFrom(bytes);
        offset += bytes.length;
        if (sinceReport.elapsedMilliseconds >= 300) {
          sinceReport.reset();
          port.send(OfflineDownloadProgress(offset));
        }
      }
      await out.flush();
    } finally {
      await out.close();
    }

    if (offset == 0 || (total > 0 && offset != total)) {
      return const OfflineDownloadFailed(OfflineDownloadError.network);
    }
    port.send(OfflineDownloadProgress(offset));
    return const OfflineDownloadDone();
  }
}
