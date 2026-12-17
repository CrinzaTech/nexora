import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'package:nexora/core/router/app_routes.dart';
import 'package:nexora/features/downloads/data/models/offline_item.dart';

/// Opens a finished download in the same viewers online content uses, so
/// the watermark, resume point and progress tracking all still apply.
///
/// [onlineUrl] is the file's normal link when the caller has one.
/// Completes when the viewer is closed.
Future<void> openDownload(BuildContext context, OfflineItem item, {String? onlineUrl}) async {
  final url = onlineUrl == null || onlineUrl.isEmpty ? 'offline' : onlineUrl;
  await context.push(
    '${item.isVideo ? AppRoutes.videoPlayer : AppRoutes.pdfViewer}'
    '?title=${Uri.encodeComponent(item.title)}'
    '&url=${Uri.encodeComponent(url)}'
    '&offlineId=${item.id}'
    '&coursePurchasedId=${item.coursePurchasedId}'
    '&nodeId=${Uri.encodeComponent(item.nodeId)}'
    '&activateWatermark=${item.activateWatermark}'
    '${item.isReel ? '&reel=true' : ''}',
  );
}
