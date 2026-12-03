import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:nexora/core/config/di/dependency_injection.dart';
import 'package:nexora/core/services/org_code_service.dart';
import 'package:nexora/features/profile/presentation/bloc/profile_cubit.dart';

/// Thrown into Crashlytics (never at the user) so every lecture that fails to
/// play shows up as a non-fatal issue with the player's real reason.
class VideoPlaybackError implements Exception {
  final String stage;
  final String reason;

  VideoPlaybackError(this.stage, this.reason);

  @override
  String toString() => 'VideoPlaybackError[$stage]: $reason';
}

/// Reports lecture playback failures to Crashlytics as NON-fatal issues.
///
/// In the Crashlytics console (Non-fatals) each report carries:
///   * the exception text — ExoPlayer / AVPlayer's own message, e.g.
///     `MediaCodecVideoRenderer error ... video/hevc ... 3840x2160` (the phone
///     cannot decode this file) or `Response code: 403` (link refused);
///   * keys `video_stage` (init / playback / youtube), `video_host`,
///     `video_path`, `video_title`, `video_node_id`, `video_course_purchased_id`,
///     `video_org`, `video_user_phone_last4`;
///   * the device model and Android/iOS version, which Crashlytics adds itself.
///
/// The URL is logged WITHOUT its query string: signed CloudFront/S3 links carry
/// their signature there, and a working link must not end up in a dashboard.
class VideoErrorReporter {
  VideoErrorReporter._();

  static Future<void> report({
    required String stage,
    required Object error,
    StackTrace? stack,
    required String url,
    String title = '',
    String nodeId = '',
    int coursePurchasedId = 0,
  }) async {
    final reason = _describe(error);
    debugPrint('Video error [$stage]: $reason');
    if (kDebugMode) return;

    try {
      final c = FirebaseCrashlytics.instance;
      final uri = Uri.tryParse(url);
      await Future.wait([
        c.setCustomKey('video_stage', stage),
        c.setCustomKey('video_host', uri?.host ?? ''),
        c.setCustomKey('video_path', _clip(uri?.path ?? url, 300)),
        c.setCustomKey('video_title', _clip(title, 150)),
        c.setCustomKey('video_node_id', nodeId),
        c.setCustomKey('video_course_purchased_id', coursePurchasedId),
        c.setCustomKey('video_org', OrgCodeService.instance.effectiveOrgCode ?? ''),
        c.setCustomKey('video_user_phone_last4', _phoneLast4()),
      ]);
      await c.recordError(
        VideoPlaybackError(stage, reason),
        stack ?? StackTrace.current,
        reason: 'Lecture video failed ($stage)',
        fatal: false,
      );
    } catch (_) {
      // Reporting must never disturb the player screen.
    }
  }

  /// PlatformException keeps the native player's reason in `message` /
  /// `details`; its toString() alone is often just "VideoError".
  static String _describe(Object error) {
    if (error is PlatformException) {
      return _clip(
        [error.code, error.message, error.details]
            .where((p) => p != null && p.toString().isNotEmpty)
            .join(' | '),
        1000,
      );
    }
    return _clip(error.toString(), 1000);
  }

  static String _phoneLast4() {
    String phone = '';
    try {
      sl<ProfileCubit>().state.maybeWhen(
        loaded: (p) => phone = p.phoneNumber ?? '',
        updated: (p) => phone = p.phoneNumber ?? '',
        updating: (p) => phone = p.phoneNumber ?? '',
        orElse: () {},
      );
    } catch (_) {}
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    return digits.length <= 4 ? digits : digits.substring(digits.length - 4);
  }

  static String _clip(String s, int max) =>
      s.length <= max ? s : s.substring(0, max);
}
