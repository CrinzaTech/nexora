import 'package:flutter/material.dart';

import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/app_sizes.dart';
import 'package:nexora/core/theme/app_typography.dart';

/// Shown in place of "My performance" while the learner's institute has not
/// unlocked the premium report. Learners never pay for it: the institute
/// activates the trial or upgrades in the admin panel, so this screen only
/// explains what is locked and who can unlock it.
class PremiumLockView extends StatelessWidget {
  final String message;

  const PremiumLockView({super.key, required this.message});

  static const _goldLight = Color(0xFFF6D77A);
  static const _gold = Color(0xFFD9A93B);
  static const _goldDeep = Color(0xFF3B2F12);
  static const _navy = Color(0xFF1F2A44);

  static const _features = [
    (Icons.play_circle_outline_rounded, 'Watch time for every video, to the second'),
    (Icons.task_alt_rounded, 'Your progress across all course content'),
    (Icons.live_tv_rounded, 'Live classes you attended or missed'),
    (Icons.quiz_outlined, 'Exam attempts and best scores'),
  ];

  @override
  Widget build(BuildContext context) {
    final card = AppColors.isDark ? AppColors.cardDark : Colors.white;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSizes.paddingL),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(AppSizes.radiusXL),
              border: Border.all(color: _gold.withValues(alpha: 0.35)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 30,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppSizes.radiusXL),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSizes.paddingL,
                      AppSizes.paddingM + 4,
                      AppSizes.paddingL,
                      AppSizes.paddingL,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (icon, text) in _features) _feature(icon, text),
                        const SizedBox(height: AppSizes.paddingM),
                        Container(
                          padding: const EdgeInsets.all(AppSizes.paddingM - 4),
                          decoration: BoxDecoration(
                            color: _gold.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppSizes.radiusM),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.school_outlined, color: _gold, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Ask your institute to unlock it. Your watch time is '
                                  'still being saved, so your full report will be ready.',
                                  style: AppTypography.bodyTextSmallMedium.copyWith(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSizes.paddingM),
                        SizedBox(
                          height: 48,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(colors: [_goldLight, _gold]),
                              borderRadius: BorderRadius.circular(AppSizes.radiusM),
                            ),
                            child: TextButton(
                              onPressed: () => Navigator.of(context).maybePop(),
                              style: TextButton.styleFrom(foregroundColor: _goldDeep),
                              child: Text(
                                'Got it',
                                style: AppTypography.bodyTextLargeBold.copyWith(color: _goldDeep),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSizes.paddingL,
        AppSizes.paddingL + 4,
        AppSizes.paddingL,
        AppSizes.paddingL,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_navy, Color(0xFF3B2F12), _gold],
          stops: [0, 0.6, 1.3],
        ),
      ),
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [_goldLight, _gold]),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(color: _gold.withValues(alpha: 0.45), blurRadius: 20, offset: const Offset(0, 8)),
              ],
            ),
            child: const Icon(Icons.workspace_premium_rounded, color: _goldDeep, size: 34),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: _goldLight.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              'PREMIUM',
              style: AppTypography.bodyTextSmallBold.copyWith(color: _goldLight, letterSpacing: 1.2),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Performance report is locked',
            textAlign: TextAlign.center,
            style: AppTypography.h3Bold.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: AppTypography.bodyTextMedium.copyWith(color: Colors.white.withValues(alpha: 0.8)),
          ),
        ],
      ),
    );
  }

  Widget _feature(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: AppColors.grey200,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 17, color: AppColors.textSecondary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: AppTypography.bodyTextMedium.copyWith(color: AppColors.textPrimary),
            ),
          ),
          const Icon(Icons.lock_rounded, size: 16, color: _gold),
        ],
      ),
    );
  }
}
