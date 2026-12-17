import 'package:nexora/features/courses/data/models/course_model.dart';

/// Everything the video page needs to show and open a video's related
/// content: the items plus the course context [ModuleCard] opens them with.
class RelatedContentContext {
  final List<CourseContent> items;
  final int courseId;
  final int coursePurchasedId;
  final bool activateWatermark;
  final bool isFreeContent;

  const RelatedContentContext({
    required this.items,
    required this.courseId,
    required this.coursePurchasedId,
    required this.activateWatermark,
    required this.isFreeContent,
  });
}

/// In-memory index of "related content" per video node, filled whenever a
/// course's content tree is shown.
///
/// The video player route carries only a title and URL (see
/// [FolderNavigationCache] for why objects don't go through go_router), and
/// it is opened from several places — the module list, the Recent tab, a
/// download — so the page looks its related items up here by `nodeId`
/// instead of every caller having to pass them.
class RelatedContentRegistry {
  RelatedContentRegistry._();

  static final Map<String, RelatedContentContext> _byNode = {};
  static final Map<int, Set<String>> _nodesByCourse = {};

  /// Replaces everything known about [courseId] with what [content] holds,
  /// so related items the educator removed don't linger.
  static void registerCourse({
    required int courseId,
    required List<CourseContent> content,
    required int coursePurchasedId,
    required bool activateWatermark,
    required bool isFreeContent,
  }) {
    final previous = _nodesByCourse.remove(courseId);
    if (previous != null) {
      for (final id in previous) {
        _byNode.remove(id);
      }
    }
    final ids = <String>{};
    void walk(List<CourseContent> nodes) {
      for (final n in nodes) {
        if (!n.isVisible) continue;
        if (n.related.isNotEmpty && n.nodeId.isNotEmpty) {
          _byNode[n.nodeId] = RelatedContentContext(
            items: n.related,
            courseId: courseId,
            coursePurchasedId: coursePurchasedId,
            activateWatermark: activateWatermark,
            isFreeContent: isFreeContent,
          );
          ids.add(n.nodeId);
        }
        if (n.children.isNotEmpty) walk(n.children);
      }
    }

    walk(content);
    if (ids.isNotEmpty) _nodesByCourse[courseId] = ids;
  }

  /// Related content for the video [nodeId], or null when it has none.
  static RelatedContentContext? of(String nodeId) =>
      nodeId.isEmpty ? null : _byNode[nodeId];
}
