import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:nexora/core/storage/secure_storage.dart';

/// One course video the learner started but hasn't finished.
class RecentVideo {
  final int coursePurchasedId;
  final String nodeId;
  final String title;
  final String url;
  final bool activateWatermark;
  final String? liveRoomId;
  final int positionSec;
  final int? durationSec;

  /// Last opened, epoch ms.
  final int at;

  const RecentVideo({
    required this.coursePurchasedId,
    required this.nodeId,
    required this.title,
    required this.url,
    required this.activateWatermark,
    this.liveRoomId,
    this.positionSec = 0,
    this.durationSec,
    required this.at,
  });

  String get key => '$coursePurchasedId|$nodeId';

  /// 0..1, or null when the length is unknown.
  double? get progress {
    final d = durationSec;
    if (d == null || d <= 0) return null;
    return (positionSec / d).clamp(0.0, 1.0);
  }

  /// Watched to the end: past 95% AND inside the last 15 s, the same rule
  /// as the resume point.
  ///
  /// Both, not either: with "either", a short video counted as finished far
  /// too early (a 60 s clip at 0:45, i.e. 75%; anything under 25 s as soon
  /// as it passed the 10 s minimum), so it never reached the Recent tab.
  static bool finished(int positionSec, int? durationSec) {
    final d = durationSec;
    return d != null && d > 0 && positionSec >= d - 15 && positionSec >= d * 0.95;
  }

  RecentVideo copyWith({int? positionSec, int? durationSec}) => RecentVideo(
    coursePurchasedId: coursePurchasedId,
    nodeId: nodeId,
    title: title,
    url: url,
    activateWatermark: activateWatermark,
    liveRoomId: liveRoomId,
    positionSec: positionSec ?? this.positionSec,
    durationSec: durationSec ?? this.durationSec,
    at: at,
  );

  Map<String, dynamic> toJson() => {
    'c': coursePurchasedId,
    'n': nodeId,
    't': title,
    'u': url,
    'w': activateWatermark,
    'r': liveRoomId,
    'p': positionSec,
    'd': durationSec,
    'a': at,
  };

  static RecentVideo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final c = (raw['c'] as num?)?.toInt() ?? 0;
    final n = raw['n']?.toString() ?? '';
    final u = raw['u']?.toString() ?? '';
    if (c <= 0 || n.isEmpty || u.isEmpty) return null;
    return RecentVideo(
      coursePurchasedId: c,
      nodeId: n,
      title: raw['t']?.toString() ?? 'Video',
      url: u,
      activateWatermark: raw['w'] == true,
      liveRoomId: raw['r']?.toString(),
      positionSec: (raw['p'] as num?)?.toInt() ?? 0,
      durationSec: (raw['d'] as num?)?.toInt(),
      at: (raw['a'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Course videos the learner started and hasn't finished, newest first, on
/// this device. Feeds the course page's Recent tab, which appears only
/// while its course has an entry here.
///
/// A video leaves the list as soon as it is watched to the end. Entries
/// carry the purchase id, so a course page only ever lists its own videos.
class RecentVideosStore {
  static const FlutterSecureStorage _storage = secureStorage;
  static const String _kKey = 'crinza_recent_videos';

  /// Across all courses; the oldest go first.
  static const int _maxEntries = 100;

  /// Ignore a video opened for a moment: it isn't "in progress".
  static const Duration minPosition = Duration(seconds: 10);

  /// Newest first. Listen to rebuild when the list changes.
  final ValueNotifier<List<RecentVideo>> videos = ValueNotifier(const []);
  Future<void>? _loading;

  Future<void> init() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _storage.read(key: _kKey);
      if (raw == null || raw.isEmpty) return;
      final list = (jsonDecode(raw) as List).map(RecentVideo.fromJson).whereType<RecentVideo>().toList()
        ..sort((a, b) => b.at.compareTo(a.at));
      videos.value = List.unmodifiable(list);
    } catch (e) {
      debugPrint('[RecentVideos] load failed: $e');
    }
  }

  /// Unfinished videos of one purchase, newest first.
  List<RecentVideo> forPurchase(int coursePurchasedId) =>
      videos.value.where((v) => v.coursePurchasedId == coursePurchasedId).toList();

  /// The player closed: keep the video with how far they got, or drop it
  /// when it was watched to the end (or barely started).
  Future<void> recordWatched({
    required int coursePurchasedId,
    required String nodeId,
    required String title,
    required String url,
    required bool activateWatermark,
    String? liveRoomId,
    required Duration position,
    required Duration duration,
  }) async {
    if (coursePurchasedId <= 0 || nodeId.isEmpty || url.isEmpty) return;
    await init();
    final key = '$coursePurchasedId|$nodeId';
    final rest = videos.value.where((v) => v.key != key).toList();
    final pos = position.inSeconds;
    final dur = duration.inSeconds > 0 ? duration.inSeconds : null;

    if (RecentVideo.finished(pos, dur)) {
      _set(rest);
      return;
    }
    // Barely opened: leave any earlier entry for this video as it was.
    if (pos < minPosition.inSeconds) return;
    _set([
      RecentVideo(
        coursePurchasedId: coursePurchasedId,
        nodeId: nodeId,
        title: title,
        url: url,
        activateWatermark: activateWatermark,
        liveRoomId: liveRoomId,
        positionSec: pos,
        durationSec: dur,
        at: DateTime.now().millisecondsSinceEpoch,
      ),
      ...rest,
    ]);
  }

  Future<void> remove(String key) async {
    await init();
    _set(videos.value.where((v) => v.key != key).toList());
  }

  /// Writes run one after another, so an older list never lands last.
  Future<void> _writing = Future.value();

  void _set(List<RecentVideo> list) {
    final trimmed = list.take(_maxEntries).toList();
    videos.value = List.unmodifiable(trimmed);
    _writing = _writing.then((_) => _persist(trimmed));
  }

  Future<void> _persist(List<RecentVideo> list) async {
    try {
      await _storage.write(key: _kKey, value: jsonEncode(list.map((v) => v.toJson()).toList()));
    } catch (e) {
      debugPrint('[RecentVideos] save failed: $e');
    }
  }

  /// The list belongs to the learner who watched; drop it on sign-out.
  Future<void> clearForLogout() async {
    videos.value = const [];
    try {
      await _storage.delete(key: _kKey);
    } catch (_) {}
  }
}
