import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:nexora/core/storage/secure_storage.dart';

/// The learner's own courses in the order they last opened them, on this
/// device. Feeds My Courses → Recent.
///
/// Only course ids and times are stored; the tab shows a course only while it
/// is still in My Courses, so it never offers a course the learner lost.
class RecentCoursesStore {
  static const FlutterSecureStorage _storage = secureStorage;
  static const String _kKey = 'crinza_recent_courses';
  /// Only the last few: the tab is a shortcut, not a history.
  static const int _maxEntries = 3;

  /// Course ids, most recently opened first. Listen to rebuild.
  final ValueNotifier<List<({int courseId, int at})>> courses = ValueNotifier(const []);
  Future<void>? _loading;

  Future<void> init() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _storage.read(key: _kKey);
      if (raw == null || raw.isEmpty) return;
      final list = [
        for (final e in jsonDecode(raw) as List)
          if (e is List && e.length == 2) (courseId: (e[0] as num).toInt(), at: (e[1] as num).toInt()),
      ]..sort((a, b) => b.at.compareTo(a.at));
      courses.value = List.unmodifiable(list.take(_maxEntries));
    } catch (e) {
      debugPrint('[RecentCourses] load failed: $e');
    }
  }

  /// The learner opened one of their courses: move it to the top.
  Future<void> recordOpened(int courseId) async {
    if (courseId <= 0) return;
    await init();
    final next = [
      (courseId: courseId, at: DateTime.now().millisecondsSinceEpoch),
      ...courses.value.where((e) => e.courseId != courseId),
    ].take(_maxEntries).toList();
    courses.value = List.unmodifiable(next);
    try {
      await _storage.write(key: _kKey, value: jsonEncode([for (final e in next) [e.courseId, e.at]]));
    } catch (e) {
      debugPrint('[RecentCourses] save failed: $e');
    }
  }

  /// The list belongs to the learner who opened the courses; drop it on sign-out.
  Future<void> clearForLogout() async {
    courses.value = const [];
    try {
      await _storage.delete(key: _kKey);
    } catch (_) {}
  }
}
