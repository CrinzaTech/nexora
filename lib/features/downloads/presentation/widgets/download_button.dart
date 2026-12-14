import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:nexora/core/config/di/dependency_injection.dart';
import 'package:nexora/core/router/app_routes.dart';
import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/screen.dart';
import 'package:nexora/core/widgets/custom_snackbar.dart';
import 'package:nexora/features/courses/data/models/course_model.dart';
import 'package:nexora/features/downloads/data/models/offline_item.dart';
import 'package:nexora/features/downloads/data/services/device_pdf_saver.dart';
import 'package:nexora/features/downloads/data/services/offline_library.dart';
import 'package:nexora/features/profile/data/models/user_profile_model.dart';
import 'package:nexora/features/profile/presentation/bloc/profile_cubit.dart';

/// The download control on a course video / PDF row. Shown only when the
/// server says the educator allows it (see [CourseContent.canDownload]).
class DownloadButton extends StatefulWidget {
  final CourseContent module;
  final int courseId;
  final bool activateWatermark;

  const DownloadButton({
    super.key,
    required this.module,
    required this.courseId,
    required this.activateWatermark,
  });

  @override
  State<DownloadButton> createState() => _DownloadButtonState();
}

class _DownloadButtonState extends State<DownloadButton> {
  final OfflineLibrary _library = sl<OfflineLibrary>();

  /// Starting an in-app download, or saving to the phone.
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on OfflineException catch (e) {
      if (mounted) {
        CustomSnackbar.error(context, title: 'Download', message: e.message);
      }
    } catch (e) {
      debugPrint('DownloadButton: $e');
      if (mounted) {
        CustomSnackbar.error(
          context,
          title: 'Download',
          message: 'The download failed. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveInApp() => _run(() async {
    // For the watermark: the profile can't be loaded once offline.
    void remember(UserProfileModel p) =>
        _library.rememberViewer(p.name ?? '', p.phoneNumber ?? '');
    sl<ProfileCubit>().state.maybeWhen(
      loaded: remember,
      updated: remember,
      updating: remember,
      orElse: () {},
    );
    await _library.download(
      widget.module,
      courseId: widget.courseId,
      activateWatermark: widget.activateWatermark,
    );
  });

  Future<void> _saveToDevice() => _run(() async {
    final saved = await savePdfToDevice(
      url: widget.module.primaryUrl!,
      title: widget.module.nodeName,
    );
    if (saved && mounted) {
      CustomSnackbar.success(
        context,
        title: 'Saved',
        message: 'The PDF is saved on your phone.',
      );
    }
  });

  Future<void> _onTap(OfflineItem? item) async {
    final module = widget.module;
    if (item != null && item.status == OfflineStatus.failed && !module.deviceDownload) {
      _library.retry(item);
      return;
    }
    if (item == null && module.offlineDownload != module.deviceDownload) {
      await (module.offlineDownload ? _saveInApp() : _saveToDevice());
      return;
    }
    await _showOptions(item);
  }

  Future<void> _showOptions(OfflineItem? item) async {
    final action = await showModalBottomSheet<Future<void> Function()>(
      context: context,
      backgroundColor: AppColors.white,
      showDragHandle: true,
      builder: (sheet) {
        Widget option(
          IconData icon,
          String title,
          String? subtitle,
          Future<void> Function() action,
        ) => ListTile(
          leading: Icon(icon, color: AppColors.textPrimary),
          title: Text(title, style: TextStyle(color: AppColors.textPrimary)),
          subtitle: subtitle == null
              ? null
              : Text(subtitle, style: TextStyle(color: AppColors.mutedTextPrimary)),
          onTap: () => Navigator.of(sheet).pop(action),
        );

        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item == null && widget.module.offlineDownload)
                  option(
                    Icons.download_for_offline_outlined,
                    'Download in app',
                    'Opens without internet, inside this app only',
                    _saveInApp,
                  ),
                if (item?.status == OfflineStatus.failed ||
                    item?.status == OfflineStatus.waiting)
                  option(
                    Icons.refresh,
                    'Try again',
                    item?.error,
                    () async => _library.retry(item!),
                  ),
                if (widget.module.deviceDownload)
                  option(
                    Icons.save_alt,
                    'Save to phone',
                    'Keeps a copy in your files',
                    _saveToDevice,
                  ),
                if (item != null) ...[
                  option(
                    Icons.folder_open_outlined,
                    'View downloads',
                    null,
                    () async => mounted ? context.push<void>(AppRoutes.downloads) : null,
                  ),
                  option(
                    item.isDone ? Icons.delete_outline : Icons.close,
                    item.isDone ? 'Remove download' : 'Cancel download',
                    null,
                    () => _library.remove(item),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (action != null && mounted) await action();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _library,
      builder: (context, _) {
        final item = _library.itemFor(widget.courseId, widget.module.nodeId);
        return IconButton(
          tooltip: 'Download',
          onPressed: _busy ? null : () => _onTap(item),
          icon: _busy
              ? const DownloadProgressIcon(progress: null)
              : DownloadStatusIcon(item: item),
        );
      },
    );
  }
}

/// What a download is doing, as one icon.
class DownloadStatusIcon extends StatelessWidget {
  final OfflineItem? item;

  const DownloadStatusIcon({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final size = Screen.getSize(22);
    return switch (item?.status) {
      null => Icon(
        Icons.download_for_offline_outlined,
        size: size,
        color: AppColors.mutedTextPrimary,
      ),
      OfflineStatus.queued => const DownloadProgressIcon(progress: 0),
      OfflineStatus.downloading => DownloadProgressIcon(progress: item!.progress),
      OfflineStatus.waiting => Icon(
        Icons.wifi_off_rounded,
        size: size,
        color: AppColors.mutedTextPrimary,
      ),
      OfflineStatus.failed => Icon(
        Icons.error_outline,
        size: size,
        color: AppColors.error,
      ),
      OfflineStatus.done => Icon(
        Icons.download_done_rounded,
        size: size,
        color: AppColors.success,
      ),
    };
  }
}

class DownloadProgressIcon extends StatelessWidget {
  /// Null spins.
  final double? progress;

  const DownloadProgressIcon({super.key, required this.progress});

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: Screen.getSize(20),
      child: CircularProgressIndicator(
        value: progress,
        strokeWidth: 2.5,
        color: AppColors.primary,
        backgroundColor: AppColors.grey200,
      ),
    );
  }
}
