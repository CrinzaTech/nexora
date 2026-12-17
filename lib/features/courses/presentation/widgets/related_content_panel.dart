import 'dart:math' as math;

import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/app_typography.dart';
import 'package:nexora/core/theme/screen.dart';
import 'package:nexora/features/courses/data/models/course_model.dart';
import 'package:nexora/features/courses/presentation/related_content_registry.dart';
import 'package:nexora/features/courses/presentation/widgets/module_card_widget.dart';
import 'package:flutter/material.dart';

/// "Related content · 3" title row shared by the portrait section and the
/// landscape side panel.
class RelatedContentHeader extends StatelessWidget {
  final int count;
  final VoidCallback? onClose;

  const RelatedContentHeader({super.key, required this.count, this.onClose});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Screen.getHorizontalSize(16),
        Screen.getVerticalSize(14),
        Screen.getHorizontalSize(onClose == null ? 16 : 4),
        Screen.getVerticalSize(8),
      ),
      child: Row(
        children: [
          Icon(Icons.attach_file_rounded, size: 18, color: AppColors.primary),
          SizedBox(width: Screen.getHorizontalSize(6)),
          Expanded(
            child: Text(
              'Related content',
              style: AppTypography.bodyTextLargeSemiBold.copyWith(
                color: AppColors.textPrimary,
                fontSize: 15,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$count',
              style: AppTypography.bodyTextSmallSemiBold.copyWith(
                color: AppColors.primary,
                fontSize: 12,
              ),
            ),
          ),
          if (onClose != null)
            IconButton(
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: onClose,
              icon: Icon(Icons.close_rounded, color: AppColors.textPrimary),
            ),
        ],
      ),
    );
  }
}

/// The related items as course rows. They are real [ModuleCard]s, so lock,
/// schedule, download and type labels look and behave exactly like the
/// course list — only the tap goes to [onOpen], which lets the video page
/// pause first. Video-only attachments are opened without progress
/// tracking (they are outside the course's progress).
class RelatedContentList extends StatelessWidget {
  final RelatedContentContext related;
  final void Function(CourseContent item) onOpen;
  final EdgeInsetsGeometry? padding;

  const RelatedContentList({
    super.key,
    required this.related,
    required this.onOpen,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final items = related.items;
    return ListView.builder(
      padding:
          padding ??
          EdgeInsets.fromLTRB(
            Screen.getHorizontalSize(14),
            Screen.getVerticalSize(4),
            Screen.getHorizontalSize(14),
            Screen.getVerticalSize(24),
          ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        return ModuleCard(
          key: ValueKey('related_${item.nodeId}'),
          module: item,
          courseId: related.courseId,
          coursePurchasedId: item.isAttachment ? 0 : related.coursePurchasedId,
          activateWatermark: related.activateWatermark,
          isFreeContent: related.isFreeContent,
          onOpenOverride: onOpen,
        );
      },
    );
  }
}

/// Portrait: the space under the player, like YouTube's watch page.
class RelatedContentSection extends StatelessWidget {
  final RelatedContentContext related;
  final void Function(CourseContent item) onOpen;

  const RelatedContentSection({
    super.key,
    required this.related,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RelatedContentHeader(count: related.items.length),
          Expanded(
            child: RelatedContentList(related: related, onOpen: onOpen),
          ),
        ],
      ),
    );
  }
}

/// Landscape: the small "Related" chip floated over the full-screen video.
class RelatedContentChip extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const RelatedContentChip({
    super.key,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.55),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.attach_file_rounded,
                size: 16,
                color: AppColors.alwaysWhite,
              ),
              const SizedBox(width: 4),
              Text(
                'Related · $count',
                style: AppTypography.bodyTextSmallSemiBold.copyWith(
                  color: AppColors.alwaysWhite,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Landscape: slides the related list in from the right over the video.
/// Swipe it back to the right, tap outside or press close to dismiss.
///
/// Resolves to the item the learner tapped (the panel closes first), or
/// null when it was dismissed. The caller opens the item with its own
/// context: this panel's context is gone by then.
Future<CourseContent?> showRelatedSidePanel(
  BuildContext context,
  RelatedContentContext related,
) {
  return showGeneralDialog<CourseContent>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black38,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (dialogContext, _, _) => _RelatedSidePanel(related: related),
    transitionBuilder: (_, animation, _, child) => SlideTransition(
      position: Tween(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

class _RelatedSidePanel extends StatelessWidget {
  final RelatedContentContext related;

  const _RelatedSidePanel({required this.related});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = math.min(400.0, math.max(300.0, size.width * 0.42));
    void close([CourseContent? picked]) => Navigator.of(context).pop(picked);

    return Align(
      alignment: Alignment.centerRight,
      child: Dismissible(
        key: const ValueKey('related_side_panel'),
        direction: DismissDirection.startToEnd,
        onDismissed: (_) => close(),
        child: Material(
          color: AppColors.white,
          borderRadius: const BorderRadius.horizontal(
            left: Radius.circular(18),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: width,
            height: size.height,
            child: SafeArea(
              left: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RelatedContentHeader(
                    count: related.items.length,
                    onClose: close,
                  ),
                  Expanded(
                    child: RelatedContentList(related: related, onOpen: close),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
