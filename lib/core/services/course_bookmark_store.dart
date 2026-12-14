import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:nexora/core/storage/secure_storage.dart';

/// Courses the learner bookmarked from My Courses, on this device.
///
/// Only course ids are stored. The bookmarks page shows a bookmarked course
/// only while it is still in My Courses, so the list can never offer a
/// course the learner no longer holds.
class CourseBookmarkStore {
  static const FlutterSecureStorage _storage = secureStorage;
  static const String _kKey = 'crinza_course_bookmarks';

  /// Bookmarked course ids, most recently added first. Listen to rebuild.
  final ValueNotifier<List<int>> courseIds = ValueNotifier(const []);
  Future<void>? _loading;

  Future<void> init() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _storage.read(key: _kKey);
      if (raw == null || raw.isEmpty) return;
      courseIds.value = List.unmodifiable(
        (jsonDecode(raw) as List).map((e) => (e as num).toInt()).toSet().toList(),
      );
    } catch (e) {
      debugPrint('[Bookmarks] load failed: $e');
    }
  }

  bool isBookmarked(int courseId) => courseIds.value.contains(courseId);

  /// Adds or removes; returns true when the course is now bookmarked.
  Future<bool> toggle(int courseId) async {
    await init();
    final now = !isBookmarked(courseId);
    final next = now
        ? [courseId, ...courseIds.value]
        : courseIds.value.where((id) => id != courseId).toList();
    courseIds.value = List.unmodifiable(next);
    try {
      await _storage.write(key: _kKey, value: jsonEncode(next));
    } catch (e) {
      debugPrint('[Bookmarks] save failed: $e');
    }
    return now;
  }

  /// Bookmarks belong to the learner who made them; drop them on sign-out.
  Future<void> clearForLogout() async {
    courseIds.value = const [];
    try {
      await _storage.delete(key: _kKey);
    } catch (_) {}
  }
}
