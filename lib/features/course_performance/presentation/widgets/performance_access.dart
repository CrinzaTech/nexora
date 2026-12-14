import 'package:flutter/material.dart';

import 'package:nexora/core/widgets/custom_snackbar.dart';

import 'package:nexora/core/config/di/dependency_injection.dart';
import 'package:nexora/features/course_performance/data/course_performance_repository.dart';

/// One line the learner understands: the educator unlocks it, not them.
const String kPerformanceLockedMessage =
    'Ask your educator to unlock My performance.';

/// Orange snackbar shown instead of the report while it is locked.
void showPerformanceLocked(BuildContext context) {
  CustomSnackbar.warning(
    context,
    title: 'Locked',
    message: kPerformanceLockedMessage,
  );
}

/// True (and the snackbar shown) when the report is locked, so the caller
/// does not open it. A failed check returns false; the report page then
/// shows the same snackbar if the server refuses.
Future<bool> warnIfPerformanceLocked(BuildContext context) async {
  final access = await sl<CoursePerformanceRepository>().getAccess();
  if (access?.locked != true) return false;
  if (context.mounted) showPerformanceLocked(context);
  return true;
}

/// Gold used for premium marks (lock, PREMIUM tag).
const Color kPremiumGold = Color(0xFFD9A93B);

/// Builds with whether "My performance" is locked for the learner's
/// institute. Starts unlocked and updates once the check returns, so the
/// entry point never waits on the network; a failed check stays unlocked
/// and the report page itself shows the lock if needed.
class PerformanceLockBuilder extends StatefulWidget {
  final Widget Function(BuildContext context, bool locked) builder;

  const PerformanceLockBuilder({super.key, required this.builder});

  @override
  State<PerformanceLockBuilder> createState() => _PerformanceLockBuilderState();
}

class _PerformanceLockBuilderState extends State<PerformanceLockBuilder> {
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    sl<CoursePerformanceRepository>().getAccess().then((access) {
      if (mounted && access != null && access.locked != _locked) {
        setState(() => _locked = access.locked);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _locked);
}

/// Small gold lock badge beside a locked entry point.
class LockBadge extends StatelessWidget {
  const LockBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [Color(0xFFF6D77A), kPremiumGold]),
      ),
      child: const Icon(Icons.lock_rounded, size: 13, color: Color(0xFF3B2F12)),
    );
  }
}
