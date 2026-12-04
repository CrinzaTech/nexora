import 'package:nexora/core/network/network_exception_mapper.dart';
import 'package:nexora/core/theme/app_theme.dart';
import 'package:nexora/core/widgets/custom_action_button.dart';
import 'package:flutter/material.dart';

/// What went wrong, as far as the learner needs to know.
enum AppErrorKind { offline, timeout, server, generic }

/// Full-screen, friendly error state with a Retry button.
///
/// Takes the failure message as-is and decides what to show from it, so a
/// raw transport string (Dio's "The request connection took longer than
/// 0:00:15…", a `SocketException`, …) never reaches the learner even when a
/// repository forgot to run it through [mapDioExceptionToFailure].
class AppErrorView extends StatefulWidget {
  final String message;

  /// Called by the Retry button. The button shows a spinner until it
  /// completes (or until this view is replaced, e.g. by a loading state).
  final Future<void> Function() onRetry;

  const AppErrorView({
    super.key,
    required this.message,
    required this.onRetry,
  });

  /// Classifies a failure message into an [AppErrorKind].
  static AppErrorKind kindOf(String message) {
    final m = message.toLowerCase();
    if (message == kNoInternetMessage ||
        m.contains('socketexception') ||
        m.contains('failed host lookup') ||
        m.contains('network is unreachable') ||
        m.contains('connection error') ||
        m.contains('no internet')) {
      return AppErrorKind.offline;
    }
    if (message == kTimeoutMessage ||
        m.contains('took longer than') ||
        m.contains('timed out') ||
        m.contains('timeout')) {
      return AppErrorKind.timeout;
    }
    if (m.startsWith('server error') ||
        m.contains('internal server error') ||
        m.contains('bad gateway') ||
        m.contains('service unavailable')) {
      return AppErrorKind.server;
    }
    return AppErrorKind.generic;
  }

  @override
  State<AppErrorView> createState() => _AppErrorViewState();
}

class _AppErrorViewState extends State<AppErrorView> {
  @override
  Widget build(BuildContext context) {
    final kind = AppErrorView.kindOf(widget.message);
    final content = _ErrorContent.of(kind, widget.message);

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSizes.paddingL,
                  vertical: AppSizes.paddingXL,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, child) => Opacity(
                      opacity: t,
                      child: Transform.translate(
                        offset: Offset(0, 16 * (1 - t)),
                        child: child,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _IconBadge(icon: content.icon, color: content.color),
                        const SizedBox(height: AppSizes.paddingL),
                        Text(
                          content.title,
                          textAlign: TextAlign.center,
                          style: AppTypography.h4SemiBold.copyWith(
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSizes.paddingS),
                        Text(
                          content.subtitle,
                          textAlign: TextAlign.center,
                          style: AppTypography.bodyTextMedium.copyWith(
                            color: AppColors.textSecondary,
                            height: 1.5,
                          ),
                        ),
                        if (content.tips.isNotEmpty) ...[
                          const SizedBox(height: AppSizes.paddingL),
                          _TipsCard(tips: content.tips),
                        ],
                        const SizedBox(height: AppSizes.paddingXL),
                        SizedBox(
                          width: double.infinity,
                          child: CustomActionButton(
                            isFormFilled: true,
                            name: 'Try again',
                            onTap: (startLoading, stopLoading, _) async {
                              startLoading();
                              try {
                                await widget.onRetry();
                              } finally {
                                if (mounted) stopLoading();
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Copy and visuals for one [AppErrorKind].
class _ErrorContent {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final List<String> tips;

  const _ErrorContent({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.tips = const [],
  });

  static const _networkTips = [
    'Switch between Wi-Fi and mobile data',
    'Turn off any VPN, ad blocker or Private DNS',
    'Move to a spot with a stronger signal',
  ];

  static _ErrorContent of(AppErrorKind kind, String message) {
    switch (kind) {
      case AppErrorKind.offline:
        return const _ErrorContent(
          icon: Icons.wifi_off_rounded,
          color: AppColors.warning,
          title: "You're offline",
          subtitle:
              "We couldn't reach the internet. Check your connection and "
              'try again.',
          tips: _networkTips,
        );
      case AppErrorKind.timeout:
        return const _ErrorContent(
          icon: Icons.signal_cellular_connected_no_internet_4_bar_rounded,
          color: AppColors.warning,
          title: 'Slow connection',
          subtitle:
              'This is taking longer than usual. Your network may be weak '
              'right now.',
          tips: _networkTips,
        );
      case AppErrorKind.server:
        return const _ErrorContent(
          icon: Icons.cloud_off_rounded,
          color: AppColors.info,
          title: "We'll be right back",
          subtitle:
              "Something went wrong on our side. We're on it. Please try "
              'again in a moment.',
        );
      case AppErrorKind.generic:
        return _ErrorContent(
          icon: Icons.error_outline_rounded,
          color: AppColors.error,
          title: 'Something went wrong',
          subtitle: _looksHumanReadable(message)
              ? message
              : "We couldn't load this page. Please try again.",
        );
    }
  }

  /// Server messages written for people are shown as-is. Stack traces,
  /// exception class names and very long strings are not.
  static bool _looksHumanReadable(String message) {
    final m = message.trim();
    if (m.isEmpty || m.length > 160) return false;
    return !RegExp(r'Exception|Error:|\bnull\b|0:00:|https?://', caseSensitive: false)
        .hasMatch(m);
  }
}

/// Soft, two-ring tinted badge around the icon.
class _IconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _IconBadge({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 112,
      height: 112,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.08),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: 0.16),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 36, color: color),
      ),
    );
  }
}

/// "Things to try" list for network problems.
class _TipsCard extends StatelessWidget {
  final List<String> tips;

  const _TipsCard({required this.tips});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.paddingM),
      decoration: BoxDecoration(
        color: AppColors.textPrimary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        border: Border.all(
          color: AppColors.textPrimary.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Things to try',
            style: AppTypography.bodyTextSmallSemiBold.copyWith(
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSizes.paddingS),
          for (final tip in tips)
            Padding(
              padding: const EdgeInsets.only(top: AppSizes.paddingXS),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.check_circle_outline_rounded,
                      size: 16,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: AppSizes.paddingS),
                  Expanded(
                    child: Text(
                      tip,
                      style: AppTypography.bodyTextSmallMedium.copyWith(
                        color: AppColors.textSecondary,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
