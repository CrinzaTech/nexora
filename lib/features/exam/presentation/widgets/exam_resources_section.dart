import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:nexora/core/router/app_routes.dart';
import 'package:nexora/core/utils/drive_url.dart';
import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/app_sizes.dart';
import 'package:nexora/core/theme/app_typography.dart';
import 'package:nexora/core/widgets/custom_snackbar.dart';
import 'package:nexora/features/exam/data/models/exam_models.dart';
import 'package:nexora/features/exam/presentation/bloc/exam_cubit.dart';
import 'package:nexora/features/exam/presentation/widgets/exam_atoms.dart';

/// "After-exam content": the YouTube / Drive / web links the educator
/// attached to the exam. Fetches itself through the surrounding
/// [ExamCubit], so it can be dropped into any exam screen; with no cubit
/// above it, no links, or a failed fetch, it renders nothing.
class ExamResourcesSection extends StatefulWidget {
  /// True on result screens: a locked set shows when it will open. False on
  /// the intro and practice-summary screens, which only show unlocked links.
  final bool showLocked;
  final EdgeInsetsGeometry padding;

  const ExamResourcesSection({
    super.key,
    this.showLocked = true,
    this.padding = EdgeInsets.zero,
  });

  @override
  State<ExamResourcesSection> createState() => _ExamResourcesSectionState();
}

class _ExamResourcesSectionState extends State<ExamResourcesSection> {
  ExamResources? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    ExamCubit cubit;
    try {
      cubit = context.read<ExamCubit>();
    } catch (_) {
      return; // not inside an exam page
    }
    final data = await cubit.fetchResources();
    if (!mounted) return;
    setState(() => _data = data);
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null || data.count == 0) return const SizedBox.shrink();
    if (!data.unlocked && !widget.showLocked) return const SizedBox.shrink();
    if (data.unlocked && data.items.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: widget.padding,
      child: ExamCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  data.unlocked
                      ? Icons.video_library_rounded
                      : Icons.lock_clock_rounded,
                  size: 20,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'After-exam content',
                    style: AppTypography.bodyTextLargeSemiBold.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${data.count}',
                    style: AppTypography.bodyTextSmallMedium.copyWith(
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSizes.paddingS),
            if (!data.unlocked)
              Text(
                _lockedMessage(data),
                style: AppTypography.bodyTextSmallMedium.copyWith(
                  color: AppColors.textSecondary,
                ),
              )
            else
              for (final item in data.items) _tile(item),
          ],
        ),
      ),
    );
  }

  String _lockedMessage(ExamResources data) {
    final noun = data.count == 1 ? 'link' : 'links';
    final at = data.availableAt;
    final when = at == null
        ? null
        : DateFormat('d MMM yyyy, h:mm a').format(at.toLocal());
    switch (data.lockedReason) {
      case 'results_pending':
        return when == null
            ? 'Your educator shared ${data.count} $noun. They open with your results.'
            : 'Your educator shared ${data.count} $noun. They open with your results on $when.';
      case 'results_disabled':
        return 'Your educator shared ${data.count} $noun. They are not available to view yet.';
      case 'window_open':
        return when == null
            ? 'Your educator shared ${data.count} $noun. They open after the exam ends.'
            : 'Your educator shared ${data.count} $noun. They open after the exam ends on $when.';
      default:
        return 'Your educator shared ${data.count} $noun. They open after you submit the exam.';
    }
  }

  Widget _tile(ExamResourceItem item) {
    final (IconData icon, String label) = switch (item.type) {
      'youtube' => (Icons.smart_display_rounded, 'YouTube video'),
      'drive_video' => (Icons.play_circle_outline_rounded, 'Video'),
      'drive_pdf' => (Icons.picture_as_pdf_rounded, 'PDF'),
      _ => (Icons.link_rounded, 'Link'),
    };
    return InkWell(
      borderRadius: BorderRadius.circular(AppSizes.radiusL),
      onTap: () => _open(item),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 22, color: AppColors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodyTextLargeSemiBold.copyWith(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: AppTypography.bodyTextSmallMedium.copyWith(
                      color: AppColors.mutedTextPrimary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: AppColors.mutedTextPrimary,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _open(ExamResourceItem item) async {
    switch (item.type) {
      case 'youtube':
        // The course video player detects a YouTube URL and plays it in-app.
        await context.push(
          '${AppRoutes.videoPlayer}'
          '?title=${Uri.encodeComponent(item.title)}'
          '&url=${Uri.encodeComponent(item.url)}',
        );
        return;
      case 'drive_video':
      case 'drive_pdf':
        // Drive's own /preview player handles both videos and PDFs.
        final embed = driveEmbedUrl(item.url);
        if (embed != null) {
          await context.push(
            '${AppRoutes.driveEmbed}'
            '?title=${Uri.encodeComponent(item.title)}'
            '&url=${Uri.encodeComponent(embed)}',
          );
          return;
        }
        await _openExternal(item.url);
        return;
      default:
        await _openExternal(item.url);
    }
  }

  Future<void> _openExternal(String url) async {
    final uri = Uri.tryParse(url.trim());
    final ok =
        uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      CustomSnackbar.error(
        context,
        title: 'Cannot open',
        message: 'Unable to open this link right now.',
      );
    }
  }
}
