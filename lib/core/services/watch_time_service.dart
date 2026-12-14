import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:nexora/core/network/api_endpoints.dart';
import 'package:nexora/core/storage/secure_storage.dart';

/// Seconds watched on one node on one IST day, waiting to be sent.
class _WatchEntry {
  final int coursePurchasedId;
  final String nodeId;

  /// IST calendar day, `yyyy-MM-dd` — the server buckets per day.
  final String date;

  /// Fractional so sub-second ticks add up exactly; only whole seconds
  /// are sent, the remainder waits for the next flush.
  double seconds;
  int positionSec;
  int? durationSec;
  int attempts;

  _WatchEntry({
    required this.coursePurchasedId,
    required this.nodeId,
    required this.date,
    this.seconds = 0,
    this.positionSec = 0,
    this.durationSec,
    this.attempts = 0,
  });

  String get key => '$coursePurchasedId|$nodeId|$date';

  Map<String, dynamic> toJson() => {
    'c': coursePurchasedId,
    'n': nodeId,
    'd': date,
    's': seconds,
    'p': positionSec,
    'l': durationSec,
    'a': attempts,
  };

  static _WatchEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final c = (raw['c'] as num?)?.toInt() ?? 0;
    final n = raw['n']?.toString() ?? '';
    final d = raw['d']?.toString() ?? '';
    if (c <= 0 || n.isEmpty || d.isEmpty) return null;
    return _WatchEntry(
      coursePurchasedId: c,
      nodeId: n,
      date: d,
      seconds: (raw['s'] as num?)?.toDouble() ?? 0,
      positionSec: (raw['p'] as num?)?.toInt() ?? 0,
      durationSec: (raw['l'] as num?)?.toInt(),
      attempts: (raw['a'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Collects real video watch time and delivers it to
/// `POST /api/v1/course/watch-progress`, feeding the course performance
/// report's "minutes watched".
///
/// Players report through a [WatchTimeTracker]; this service only
/// accumulates and delivers. Delivery follows the same rules as
/// [ContentCompletionService]: the queue is persisted before each send,
/// survives process death, and is retried on launch and on every
/// reconnect, so offline viewing is still credited.
///
/// Seconds are added, never overwritten: a success subtracts exactly what
/// was sent, so ticks that arrive while a request is in flight are kept.
class WatchTimeService {
  final Dio _dio;

  WatchTimeService(this._dio);

  static const FlutterSecureStorage _storage = secureStorage;
  static const String _kPendingKey = 'crinza_pending_watch_time';

  /// Send at most this often while something is playing.
  static const Duration _flushEvery = Duration(seconds: 30);

  /// Give up on an entry after this many failed sends.
  static const int _maxAttempts = 25;

  /// The server accepts at most 100 items per request.
  static const int _maxBatch = 100;

  /// Cap on stored entries (one per node per day); oldest go first.
  static const int _maxEntries = 300;

  final Map<String, _WatchEntry> _pending = <String, _WatchEntry>{};
  Timer? _timer;
  bool _flushing = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  /// Restores entries from a previous run, starts watching connectivity
  /// and sends anything stranded. Never throws.
  Future<void> init() async {
    try {
      final raw = await _storage.read(key: _kPendingKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final e in decoded) {
            final entry = _WatchEntry.fromJson(e);
            if (entry != null) _pending[entry.key] = entry;
          }
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('WatchTimeService: restore failed — $e');
    }

    try {
      _connectivitySub ??= Connectivity().onConnectivityChanged.listen((r) {
        final online =
            r.isNotEmpty && r.any((c) => c != ConnectivityResult.none);
        if (online) unawaited(flush());
      });
    } catch (e) {
      if (kDebugMode) debugPrint('WatchTimeService: connectivity failed — $e');
    }

    await flush();
  }

  /// Credits [seconds] of real playback to a node. Cheap: in-memory only;
  /// a timer sends the total every [_flushEvery].
  void add({
    required int coursePurchasedId,
    required String nodeId,
    required double seconds,
    required int positionSec,
    int? durationSec,
  }) {
    if (coursePurchasedId <= 0 || nodeId.isEmpty || seconds <= 0) return;

    final date = _istToday();
    final key = '$coursePurchasedId|$nodeId|$date';
    final entry = _pending.putIfAbsent(
      key,
      () => _WatchEntry(
        coursePurchasedId: coursePurchasedId,
        nodeId: nodeId,
        date: date,
      ),
    );
    entry.seconds += seconds;
    entry.positionSec = math.max(entry.positionSec, positionSec);
    if (durationSec != null && durationSec > 0) entry.durationSec = durationSec;

    _timer ??= Timer.periodic(_flushEvery, (_) => unawaited(flush()));
  }

  /// Sends every whole second waiting. Safe to call at any time — players
  /// call it when they close.
  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      final ready = _pending.values
          .where((e) => e.seconds >= 1)
          .take(_maxBatch)
          .toList(growable: false);

      if (ready.isEmpty) {
        if (_pending.isEmpty) _stopTimer();
        return;
      }

      // Write-ahead: what we are about to send is on disk first.
      _evictOverflow();
      await _persist();

      final sent = <String, int>{
        for (final e in ready) e.key: e.seconds.floor(),
      };

      final outcome = await _post(ready, sent);
      switch (outcome) {
        case _Outcome.delivered:
          for (final e in ready) {
            e.seconds -= sent[e.key]!;
            e.attempts = 0;
          }
        case _Outcome.rejected:
          // The server will never take these (bad request). Drop them so
          // they can't block everything behind them.
          for (final e in ready) {
            _pending.remove(e.key);
          }
        case _Outcome.retry:
          for (final e in ready) {
            if (++e.attempts >= _maxAttempts) _pending.remove(e.key);
          }
      }
      // Fully sent entries leave the store (a sub-second remainder is not
      // worth a row); a playing video re-creates its entry on the next tick.
      _pending.removeWhere((_, e) => e.seconds < 1 && e.attempts == 0);
      await _persist();
    } finally {
      _flushing = false;
    }
  }

  /// Delivers what's waiting, then wipes — the queue is device-scoped and
  /// must not be sent under the next account's token.
  Future<void> clearForLogout() async {
    await flush();
    await clearForAccountDeletion();
  }

  /// Wipes without sending.
  Future<void> clearForAccountDeletion() async {
    _stopTimer();
    _pending.clear();
    await _persist();
  }

  Future<_Outcome> _post(List<_WatchEntry> entries, Map<String, int> sent) async {
    try {
      await _dio.post<dynamic>(
        ApiEndpoints.courseWatchProgress,
        data: {
          'items': [
            for (final e in entries)
              {
                'coursePurchasedId': e.coursePurchasedId,
                'nodeId': e.nodeId,
                'seconds': sent[e.key],
                'positionSec': e.positionSec,
                'durationSec': e.durationSec,
                'watchDate': e.date,
              },
          ],
        },
      );
      return _Outcome.delivered;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (kDebugMode) debugPrint('WatchTimeService: send failed ($code) — $e');
      if (code == 400 || code == 404 || code == 422) return _Outcome.rejected;
      return _Outcome.retry;
    } catch (e) {
      if (kDebugMode) debugPrint('WatchTimeService: send failed — $e');
      return _Outcome.retry;
    }
  }

  void _evictOverflow() {
    if (_pending.length <= _maxEntries) return;
    final oldest = _pending.values.toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    for (final e in oldest.take(_pending.length - _maxEntries)) {
      _pending.remove(e.key);
    }
  }

  Future<void> _persist() async {
    try {
      await _storage.write(
        key: _kPendingKey,
        value: jsonEncode(_pending.values.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('WatchTimeService: persist failed — $e');
    }
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// Today in IST, which is how the server buckets days.
  static String _istToday() {
    final ist = DateTime.now().toUtc().add(const Duration(minutes: 330));
    String two(int v) => v.toString().padLeft(2, '0');
    return '${ist.year}-${two(ist.month)}-${two(ist.day)}';
  }
}

enum _Outcome { delivered, rejected, retry }

/// Turns a player's position ticks into real watch seconds for one node.
///
/// Credits the wall-clock time between two position changes, but never more
/// than the playback position actually advanced, and never more than 5 s per
/// tick. Ticks where the position did not move are ignored.
/// That way:
///  * pauses and buffering stalls (position not moving) count nothing;
///  * a seek forward counts only the moment it took, not the skipped part;
///  * a seek backward counts nothing for that tick;
///  * watching at 2× counts real time spent, not content covered;
///  * a long gap (app backgrounded) can't be claimed in one tick.
class WatchTimeTracker {
  final WatchTimeService _service;
  final int coursePurchasedId;
  final String nodeId;

  final Stopwatch _clock = Stopwatch()..start();

  /// Position and wall time at the last tick where the position MOVED.
  Duration? _lastPosition;
  Duration _lastWall = Duration.zero;

  /// Wall time not yet matched by playback, so a position update that
  /// arrives late isn't lost: the next tick may use it. Capped at
  /// [_maxCarry] so a pause can never be banked and claimed later.
  Duration _carry = Duration.zero;

  static const Duration _maxPerTick = Duration(seconds: 5);
  static const Duration _maxCarry = Duration(seconds: 1);

  WatchTimeTracker(
    this._service, {
    required this.coursePurchasedId,
    required this.nodeId,
  });

  bool get enabled => coursePurchasedId > 0 && nodeId.isNotEmpty;

  void onPosition(Duration position, Duration duration) {
    if (!enabled) return;
    final wall = _clock.elapsed;
    final lastPos = _lastPosition;
    if (lastPos == null) {
      _lastPosition = position;
      _lastWall = wall;
      return;
    }

    final posDelta = position - lastPos;

    // Players call this for every state change (buffering progress, loading
    // state ...), while the position itself only moves every few hundred ms.
    // A tick where it did not move must not reset the baseline: doing so
    // credited only the sliver of time since the last such tick and lost
    // most of the real watch time (a 4:43 video recorded as ~1 min).
    if (posDelta == Duration.zero) return;

    final wallDelta = wall - _lastWall;
    _lastPosition = position;
    _lastWall = wall;

    // Seek backward: start measuring again from the new position.
    if (posDelta < Duration.zero || wallDelta <= Duration.zero) {
      _carry = Duration.zero;
      return;
    }

    final allowed = wallDelta + _carry;
    var credit = allowed < posDelta ? allowed : posDelta;
    if (credit > _maxPerTick) credit = _maxPerTick;
    _carry = allowed - credit;
    if (_carry > _maxCarry) _carry = _maxCarry;

    _service.add(
      coursePurchasedId: coursePurchasedId,
      nodeId: nodeId,
      seconds: credit.inMilliseconds / 1000.0,
      positionSec: position.inSeconds,
      durationSec: duration.inSeconds > 0 ? duration.inSeconds : null,
    );
  }

  /// Call when the player closes: sends what this session watched.
  void close() {
    if (!enabled) return;
    unawaited(_service.flush());
  }
}
