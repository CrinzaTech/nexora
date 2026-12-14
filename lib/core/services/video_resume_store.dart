import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:nexora/core/storage/secure_storage.dart';

/// Remembers where the learner left each video, on this device only, so the
/// player can pick up from there next time.
///
/// Positions live in memory and are written to storage at most every
/// [_persistEvery] (and on [flush], which the player calls when it closes),
/// so a playing video never hits the keychain on every tick.
///
/// Rules:
///   * A position under [_minResume] is never saved. It also never erases an
///     older one: a player reports 0:00 for a moment before it seeks, and that
///     must not wipe the point it is about to seek to.
///   * A video watched into its last [_endMargin] and past 95% counts as
///     finished: its entry is dropped so the next open starts from the top.
///     (Both, so a short clip isn't "finished" at 75%; same rule as
///     `RecentVideo.finished`.)
///   * Only the [_maxEntries] most recently watched videos are kept.
class VideoResumeStore {
  static const FlutterSecureStorage _storage = secureStorage;
  static const String _kKey = 'crinza_video_resume_positions';

  static const Duration _minResume = Duration(seconds: 10);
  static const Duration _endMargin = Duration(seconds: 15);
  static const Duration _rewind = Duration(seconds: 3);
  static const Duration _persistEvery = Duration(seconds: 15);
  static const int _maxEntries = 300;

  /// key → (position seconds, last-saved epoch ms)
  final Map<String, ({int pos, int at})> _entries = {};
  Future<void>? _loading;
  Timer? _persistTimer;
  bool _dirty = false;

  /// Storage key for one video. Course videos are keyed by purchase + node,
  /// so two purchases (or two learners on one phone) never share a position;
  /// a live-class recording by its room, because its signed URL changes;
  /// anything else by its URL.
  static String keyFor({
    required int coursePurchasedId,
    required String nodeId,
    String? liveRoomId,
    required String url,
  }) {
    if (liveRoomId != null && liveRoomId.isNotEmpty) return 'r:$coursePurchasedId:$liveRoomId';
    if (nodeId.isNotEmpty) return 'n:$coursePurchasedId:$nodeId';
    return 'u:$url';
  }

  Future<void> init() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _storage.read(key: _kKey);
      if (raw == null || raw.isEmpty) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      map.forEach((k, v) {
        if (v is List && v.length == 2 && v[0] is int && v[1] is int) {
          _entries[k] = (pos: v[0] as int, at: v[1] as int);
        }
      });
    } catch (e) {
      debugPrint('[VideoResume] load failed: $e');
    }
  }

  /// Where to start this video, or null to start from the beginning. Already
  /// rewound a few seconds so the learner gets back into context.
  Future<Duration?> resumePointFor(String key) async {
    await init();
    final e = _entries[key];
    if (e == null) return null;
    final at = Duration(seconds: e.pos) - _rewind;
    return at < _minResume ? null : at;
  }

  /// Records the current position. Cheap: call it on every player tick.
  void save(String key, Duration position, Duration duration) {
    if (position < _minResume) return;
    if (duration > Duration.zero &&
        position >= duration - _endMargin &&
        position.inMilliseconds >= duration.inMilliseconds * 0.95) {
      if (_entries.remove(key) != null) _markDirty();
      return;
    }
    final secs = position.inSeconds;
    if (_entries[key]?.pos == secs) return;
    _entries[key] = (pos: secs, at: DateTime.now().millisecondsSinceEpoch);
    _markDirty();
  }

  /// Forget one video: the learner chose "Start over".
  void forget(String key) {
    if (_entries.remove(key) != null) _markDirty();
  }

  void _markDirty() {
    _dirty = true;
    _persistTimer ??= Timer(_persistEvery, () {
      _persistTimer = null;
      unawaited(flush());
    });
  }

  /// Writes pending changes now. The player calls this when it closes.
  Future<void> flush() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (!_dirty) return;
    _dirty = false;

    if (_entries.length > _maxEntries) {
      final oldest = _entries.entries.toList()..sort((a, b) => a.value.at.compareTo(b.value.at));
      for (final e in oldest.take(_entries.length - _maxEntries)) {
        _entries.remove(e.key);
      }
    }
    try {
      await _storage.write(
        key: _kKey,
        value: jsonEncode({for (final e in _entries.entries) e.key: [e.value.pos, e.value.at]}),
      );
    } catch (e) {
      _dirty = true;
      debugPrint('[VideoResume] save failed: $e');
    }
  }

  /// Positions belong to the learner who watched; drop them on sign-out.
  Future<void> clearForLogout() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    _entries.clear();
    _dirty = false;
    try {
      await _storage.delete(key: _kKey);
    } catch (_) {}
  }
}
