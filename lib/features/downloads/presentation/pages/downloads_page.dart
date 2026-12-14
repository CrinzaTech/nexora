import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:nexora/core/config/di/dependency_injection.dart';
import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/app_images.dart';
import 'package:nexora/core/theme/app_typography.dart';
import 'package:nexora/core/theme/screen.dart';
import 'package:nexora/core/widgets/custom_appbar_widget.dart';
import 'package:nexora/core/widgets/custom_snackbar.dart';
import 'package:nexora/features/downloads/data/models/offline_item.dart';
import 'package:nexora/features/downloads/data/services/offline_library.dart';
import 'package:nexora/features/downloads/presentation/open_download.dart';
import 'package:nexora/features/downloads/presentation/widgets/download_button.dart';

/// Profile → Downloads: every video and PDF kept inside the app, by course.
/// Works with no internet at all.
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  final OfflineLibrary _library = sl<OfflineLibrary>();

  @override
  void initState() {
    super.initState();
    _library.sync(minAge: const Duration(minutes: 1));
  }

  void _open(OfflineItem item) {
    if (item.status == OfflineStatus.failed || item.status == OfflineStatus.waiting) {
      _library.retry(item);
      return;
    }
    if (!item.isDone) return;
    final blocked = _library.blockedReason(item);
    if (blocked != null) {
      CustomSnackbar.error(context, title: 'Not available', message: blocked);
      return;
    }
    openDownload(context, item);
  }

  Future<void> _confirmRemove(OfflineItem item) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(item.isDone ? 'Remove download?' : 'Cancel download?'),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(
              item.isDone ? 'Remove' : 'Cancel download',
              style: const TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );
    if (remove == true) await _library.remove(item);
  }

  @override
  Widget build(BuildContext context) {
    Screen().adaptDeviceScreenSize(context);
    return Scaffold(
      backgroundColor: AppColors.grey50,
      appBar: CustomAppBar(title: 'Downloads', titleColor: AppColors.textPrimary),
      body: RefreshIndicator(
        onRefresh: () async {
          final online = await _library.sync();
          if (!online && context.mounted) {
            CustomSnackbar.info(
              context,
              title: "You're offline",
              message: 'Your downloads still work.',
            );
          }
        },
        child: ListenableBuilder(
          listenable: _library,
          builder: (context, _) {
            final items = _library.items;
            if (items.isEmpty) return const _EmptyDownloads();

            final byCourse = <int, List<OfflineItem>>{};
            for (final item in items) {
              (byCourse[item.courseId] ??= []).add(item);
            }
            final used = items.fold<int>(0, (sum, e) => sum + e.receivedBytes);
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: Screen.getPadding(horizontal: 16, vertical: 16),
              children: [
                Text(
                  '${items.length} ${items.length == 1 ? 'file' : 'files'} · ${formatBytes(used)}',
                  style: AppTypography.bodyTextMedium.copyWith(
                    color: AppColors.mutedTextPrimary,
                  ),
                ),
                for (final group in byCourse.values) ...[
                  SizedBox(height: Screen.getVerticalSize(18)),
                  if (group.first.courseName.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(bottom: Screen.getVerticalSize(8)),
                      child: Text(
                        group.first.courseName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodyTextLargeSemiBold.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  for (final item in group)
                    _DownloadRow(
                      item: item,
                      blocked: item.isDone ? _library.blockedReason(item) : null,
                      onTap: () => _open(item),
                      onRemove: () => _confirmRemove(item),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DownloadRow extends StatelessWidget {
  final OfflineItem item;
  final String? blocked;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _DownloadRow({
    required this.item,
    required this.blocked,
    required this.onTap,
    required this.onRemove,
  });

  String get _status {
    if (blocked != null) return blocked!;
    final percent = item.progress == null ? '' : ' ${(item.progress! * 100).floor()}%';
    return switch (item.status) {
      OfflineStatus.queued => 'Waiting to download',
      OfflineStatus.downloading => 'Downloading$percent',
      OfflineStatus.waiting => 'Waiting for internet',
      OfflineStatus.failed => '${item.error ?? 'Download failed.'} Tap to try again.',
      OfflineStatus.done => [
        formatBytes(item.totalBytes),
        if (item.expiresAt != null)
          'Until ${DateFormat('d MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(item.expiresAt!))}',
      ].join(' · '),
    };
  }

  @override
  Widget build(BuildContext context) {
    final problem = blocked != null || item.status == OfflineStatus.failed;
    return Card(
      color: AppColors.white,
      elevation: 0,
      margin: EdgeInsets.only(bottom: Screen.getVerticalSize(8)),
      child: ListTile(
        onTap: onTap,
        leading: SizedBox.square(
          dimension: Screen.getSize(38),
          child: Opacity(
            opacity: item.isDone && blocked == null ? 1 : 0.5,
            child: Image.asset(
              item.isVideo ? AppImages.contentVideoIcon : AppImages.contentNotesIcon,
              cacheWidth: 160,
            ),
          ),
        ),
        title: Text(
          item.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.bodyTextSemiBold.copyWith(color: AppColors.textPrimary),
        ),
        subtitle: Text(
          _status,
          style: AppTypography.bodyTextSmallMedium.copyWith(
            color: problem ? AppColors.error : AppColors.mutedTextPrimary,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!item.isDone) DownloadStatusIcon(item: item),
            IconButton(
              tooltip: item.isDone ? 'Remove download' : 'Cancel download',
              onPressed: onRemove,
              icon: Icon(
                item.isDone ? Icons.delete_outline : Icons.close,
                color: AppColors.mutedTextPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyDownloads extends StatelessWidget {
  const _EmptyDownloads();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: constraints.maxHeight,
            child: Padding(
              padding: Screen.getPadding(horizontal: 32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.download_for_offline_outlined,
                    size: 64,
                    color: AppColors.grey300,
                  ),
                  SizedBox(height: Screen.getVerticalSize(12)),
                  Text(
                    'No downloads yet',
                    style: AppTypography.bodyTextLargeSemiBold.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: Screen.getVerticalSize(6)),
                  Text(
                    'Tap the download icon next to a video or PDF in your course. '
                    'It appears only where your educator allows downloads.',
                    textAlign: TextAlign.center,
                    style: AppTypography.bodyTextMedium.copyWith(
                      color: AppColors.mutedTextPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String formatBytes(int bytes) {
  const mb = 1024 * 1024;
  if (bytes >= 1024 * mb) return '${(bytes / (1024 * mb)).toStringAsFixed(1)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).ceil()} KB';
}
