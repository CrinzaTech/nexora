import 'package:dio/dio.dart';

import 'package:nexora/core/config/di/dependency_injection.dart';
import 'package:nexora/core/network/api_endpoints.dart';

/// Counts one tap that opens a course content item (video, image, PDF,
/// Word, Excel...) for the admin course report. Fire-and-forget: a lost tap
/// costs one count, never the learner's experience, so nothing is queued or
/// retried and no error reaches the UI. Purchased courses only.
class ContentTapService {
  ContentTapService._();

  static void record({
    required int coursePurchasedId,
    required String nodeId,
  }) {
    if (coursePurchasedId <= 0 || nodeId.isEmpty) return;
    sl<Dio>()
        .post<dynamic>(
          ApiEndpoints.contentTap,
          data: {'coursePurchasedId': coursePurchasedId, 'nodeId': nodeId},
        )
        .then((_) {}, onError: (_) {});
  }
}
