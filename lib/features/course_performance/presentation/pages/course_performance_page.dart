import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import 'package:nexora/core/config/di/dependency_injection.dart';
import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/app_sizes.dart';
import 'package:nexora/core/theme/app_typography.dart';
import 'package:nexora/core/theme/screen.dart';
import 'package:nexora/core/widgets/custom_appbar_widget.dart';
import 'package:nexora/features/course_performance/data/models/course_performance.dart';
import 'package:nexora/features/course_performance/presentation/cubit/course_performance_cubit.dart';
import 'package:nexora/features/course_performance/presentation/widgets/performance_charts.dart';
import 'package:nexora/features/course_performance/presentation/widgets/performance_access.dart';

/// "My performance" for one course, opened from the ⋮ menu on the course
/// screen. Everything is measured against the learner's own enrollment:
/// classes and exams that ended before they bought the course are shown
/// separately and never counted as missed.
class CoursePerformancePage extends StatelessWidget {
  final int courseId;
  final String courseTitle;

  const CoursePerformancePage({
    super.key,
    required this.courseId,
    required this.courseTitle,
  });

  @override
  Widget build(BuildContext context) {
    Screen().adaptDeviceScreenSize(context);
    return BlocProvider(
      create: (_) => sl<CoursePerformanceCubit>()..load(courseId),
      child: Scaffold(
        backgroundColor: AppColors.grey50,
        appBar: const CustomAppBar(title: 'My Performance'),
        body: SafeArea(
          child: BlocConsumer<CoursePerformanceCubit, CoursePerformanceState>(
            // Locked (the menu could not tell beforehand): no lock page,
            // just the orange snackbar and back to the course.
            listener: (context, state) {
              if (state is CoursePerformanceLocked) {
                showPerformanceLocked(context);
                Navigator.of(context).maybePop();
              }
            },
            builder: (context, state) => switch (state) {
              CoursePerformanceLoading() => const Center(
                child: CircularProgressIndicator(),
              ),
              CoursePerformanceLocked() => const SizedBox.shrink(),
              CoursePerformanceError(:final message) => _ErrorView(
                message: message,
                onRetry: () =>
                    context.read<CoursePerformanceCubit>().load(courseId),
              ),
              CoursePerformanceLoaded(:final report) => RefreshIndicator(
                color: AppColors.primary,
                onRefresh: () => context
                    .read<CoursePerformanceCubit>()
                    .load(courseId, silent: true),
                child: _Report(report: report, fallbackTitle: courseTitle),
              ),
            },
          ),
        ),
      ),
    );
  }
}

// ── Formatting ─────────────────────────────────────────────────────────

final DateFormat _day = DateFormat('d MMM yyyy');
final DateFormat _dayTime = DateFormat('d MMM, h:mm a');

/// 45s · 5m 12s · 1h 2m 5s
String _duration(int seconds) {
  if (seconds <= 0) return '0s';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  if (h > 0) return '${h}h ${m}m ${s}s';
  return m > 0 ? '${m}m ${s}s' : '${s}s';
}

String _pct(double? v) => v == null ? '–' : '${v.toStringAsFixed(v % 1 == 0 ? 0 : 1)}%';

// ── Report ─────────────────────────────────────────────────────────────

class _Report extends StatelessWidget {
  final CoursePerformance report;
  final String fallbackTitle;

  const _Report({required this.report, required this.fallbackTitle});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final attemptedExams = r.examItems.where((e) => e.status == 'attempted').toList();
    final countedExams = r.examItems
        .where((e) => const {'attempted', 'in_progress', 'open', 'missed', 'upcoming'}.contains(e.status))
        .toList();
    final countedLive = r.liveItems
        .where((l) => const {'attended', 'missed', 'live', 'upcoming'}.contains(l.status))
        .toList();
    final notCountedItems = <_NotCountedRow>[
      for (final l in r.liveItems)
        if (l.status == 'before_enrollment' || l.status == 'not_enrolled')
          _NotCountedRow(Icons.videocam_outlined, l.title, l.startsAt, l.status),
      for (final e in r.examItems)
        if (e.status == 'before_enrollment' || e.status == 'not_enrolled')
          _NotCountedRow(Icons.quiz_outlined, e.title, e.endsAt, e.status),
    ]..sort((a, b) => (a.when ?? DateTime(1970)).compareTo(b.when ?? DateTime(1970)));

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppSizes.paddingM),
      children: [
        _HeaderCard(report: r, fallbackTitle: fallbackTitle),
        const SizedBox(height: AppSizes.paddingM),
        _StatGrid(report: r),
        const SizedBox(height: AppSizes.paddingM),

        _Section(
          title: 'Overall breakdown',
          subtitle: 'Everything available to you since you enrolled',
          child: PerformanceDonut(
            centerTop: _pct(r.overallProgressPercent),
            centerBottom: 'complete',
            slices: [
              DonutSlice('Done', r.doneCount.toDouble(), AppColors.success),
              DonutSlice('Missed', r.missedCount.toDouble(), AppColors.error),
              DonutSlice(
                'Remaining',
                (r.countable - r.doneCount - r.missedCount).clamp(0, 1 << 30).toDouble(),
                AppColors.grey300,
              ),
            ],
          ),
        ),

        _Section(
          title: 'Progress by type',
          child: Column(
            children: [
              if (r.videos.total > 0)
                _ProgressRow(Icons.play_circle_outline, 'Videos completed', r.videos.completed, r.videos.total),
              if (r.documents.total > 0)
                _ProgressRow(Icons.picture_as_pdf_outlined, 'PDFs & documents viewed', r.documents.done, r.documents.total),
              if (r.images.total > 0)
                _ProgressRow(Icons.image_outlined, 'Images viewed', r.images.done, r.images.total),
              if (r.assignments.total > 0)
                _ProgressRow(Icons.assignment_outlined, 'Assignments opened', r.assignments.done, r.assignments.total),
              if (r.others.total > 0)
                _ProgressRow(Icons.folder_zip_outlined, 'Files opened', r.others.done, r.others.total),
              if (r.exams.eligible > 0)
                _ProgressRow(Icons.quiz_outlined, 'Exams attempted', r.exams.attempted, r.exams.eligible),
              if (r.liveClasses.eligible > 0)
                _ProgressRow(Icons.videocam_outlined, 'Live classes attended', r.liveClasses.attended, r.liveClasses.eligible),
              if (r.countable == 0)
                const _Empty('Nothing to track in this course yet.'),
            ],
          ),
        ),

        if (r.videos.total > 0 || r.videos.recordingWatchedSeconds > 0)
          _Section(
            title: 'Watch time · last 14 days',
            subtitle: r.watchTimeTrackedSince != null
                ? 'Tracked since ${_day.format(r.watchTimeTrackedSince!)}'
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DailyWatchChart(daily: r.dailyWatch),
                const SizedBox(height: AppSizes.paddingS),
                Text(
                  'Total: ${_duration(r.videos.watchedSeconds)} on lectures'
                  '${r.videos.recordingWatchedSeconds > 0 ? ' · ${_duration(r.videos.recordingWatchedSeconds)} on class recordings' : ''}',
                  style: AppTypography.bodyTextSmallMedium.copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),

        if (countedExams.isNotEmpty || r.exams.practice > 0)
          _Section(
            title: 'Exams',
            subtitle: r.exams.averagePercent != null
                ? 'Average best score ${_pct(r.exams.averagePercent)} · ${r.exams.passed} passed'
                : null,
            child: Column(
              children: [
                if (attemptedExams.where((e) => e.bestPercent != null).length >= 2) ...[
                  ExamScoreChart(attempted: attemptedExams),
                  const SizedBox(height: AppSizes.paddingM),
                ],
                for (final e in countedExams) _ExamTile(exam: e),
                if (r.exams.practice > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSizes.paddingS),
                    child: Text(
                      '${r.exams.practice} practice quiz${r.exams.practice == 1 ? '' : 'zes'} not scored',
                      style: AppTypography.bodyTextSmallMedium.copyWith(color: AppColors.textSecondary),
                    ),
                  ),
              ],
            ),
          ),

        if (countedLive.isNotEmpty)
          _Section(
            title: 'Live classes',
            subtitle: r.liveAttendanceVerified
                ? null
                : 'Attendance service unavailable — showing classes you opened',
            child: Column(
              children: [
                if (r.liveClasses.eligible > 0) ...[
                  PerformanceDonut(
                    size: 150,
                    centerTop: '${r.liveClasses.attended}/${r.liveClasses.eligible}',
                    centerBottom: 'attended',
                    slices: [
                      DonutSlice('Attended', r.liveClasses.attended.toDouble(), AppColors.success),
                      DonutSlice('Missed', r.liveClasses.missed.toDouble(), AppColors.error),
                    ],
                  ),
                  const SizedBox(height: AppSizes.paddingM),
                ],
                for (final l in countedLive) _LiveTile(live: l),
              ],
            ),
          ),

        if (r.notCounted.total > 0)
          _Section(
            title: 'Before you enrolled',
            subtitle: 'These ended when you did not have access, so they are '
                'not counted against you. Recordings may still be available.',
            child: Column(
              children: [
                NotCountedChart(notCounted: r.notCounted),
                const SizedBox(height: AppSizes.paddingM),
                for (final row in notCountedItems) row,
              ],
            ),
          ),

        if (r.videoItems.isNotEmpty)
          _Section(
            title: 'Videos',
            child: Column(children: [for (final v in r.videoItems) _VideoTile(video: v)]),
          ),
      ],
    );
  }
}

// ── Header & stats ─────────────────────────────────────────────────────

class _HeaderCard extends StatelessWidget {
  final CoursePerformance report;
  final String fallbackTitle;

  const _HeaderCard({required this.report, required this.fallbackTitle});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final String access;
    if (r.accessExpiresAt == null) {
      access = 'Lifetime access';
    } else if (r.isAccessActive) {
      access = 'Access till ${_day.format(r.accessExpiresAt!)}';
    } else {
      access = 'Access ended ${_day.format(r.accessExpiresAt!)}';
    }

    return _Card(
      child: Row(
        children: [
          SizedBox(
            width: 84,
            height: 84,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: (r.overallProgressPercent / 100).clamp(0, 1),
                    strokeWidth: 8,
                    backgroundColor: AppColors.grey200,
                    color: AppColors.primary,
                    strokeCap: StrokeCap.round,
                  ),
                ),
                Text(
                  _pct(r.overallProgressPercent),
                  style: AppTypography.h5Bold.copyWith(color: AppColors.textPrimary),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSizes.paddingM),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.courseTitle.isNotEmpty ? r.courseTitle : fallbackTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyTextLargeBold.copyWith(color: AppColors.textPrimary),
                ),
                const SizedBox(height: 6),
                if (r.enrolledAt != null)
                  Text(
                    'Enrolled ${_day.format(r.enrolledAt!)}',
                    style: AppTypography.bodyTextSmallMedium.copyWith(color: AppColors.textSecondary),
                  ),
                Text(
                  access,
                  style: AppTypography.bodyTextSmallSemiBold.copyWith(
                    color: r.isAccessActive ? AppColors.success : AppColors.error,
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

class _StatGrid extends StatelessWidget {
  final CoursePerformance report;
  const _StatGrid({required this.report});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final tiles = <Widget>[
      _StatTile(Icons.play_circle_outline, '${r.videos.completed}/${r.videos.total}', 'Videos completed', AppColors.primary),
      _StatTile(Icons.timer_outlined, _duration(r.videos.watchedSeconds + r.videos.recordingWatchedSeconds), 'Watch time', AppColors.info),
      _StatTile(Icons.quiz_outlined, '${r.exams.attempted}/${r.exams.eligible}',
          r.exams.averagePercent != null ? 'Exams · avg ${_pct(r.exams.averagePercent)}' : 'Exams attempted', AppColors.warning),
      _StatTile(Icons.videocam_outlined, '${r.liveClasses.attended}/${r.liveClasses.eligible}', 'Live attended', AppColors.success),
      if (r.documents.total > 0)
        _StatTile(Icons.picture_as_pdf_outlined, '${r.documents.done}/${r.documents.total}', 'PDFs viewed', AppColors.error),
      if (r.images.total > 0)
        _StatTile(Icons.image_outlined, '${r.images.done}/${r.images.total}', 'Images viewed', AppColors.infoDark),
    ];

    return LayoutBuilder(
      builder: (context, c) {
        final w = (c.maxWidth - AppSizes.paddingS) / 2;
        return Wrap(
          spacing: AppSizes.paddingS,
          runSpacing: AppSizes.paddingS,
          children: [for (final t in tiles) SizedBox(width: w, child: t)],
        );
      },
    );
  }
}

class _StatTile extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final Color color;

  const _StatTile(this.icon, this.value, this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return _Card(
      padding: const EdgeInsets.all(AppSizes.paddingM - 4),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppSizes.radiusS),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: AppSizes.paddingS),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: AppTypography.bodyTextLargeBold.copyWith(color: AppColors.textPrimary)),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyTextSmallMedium.copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Rows ───────────────────────────────────────────────────────────────

class _ProgressRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final int done;
  final int total;

  const _ProgressRow(this.icon, this.label, this.done, this.total);

  @override
  Widget build(BuildContext context) {
    final value = total == 0 ? 0.0 : done / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 20, color: AppColors.textSecondary),
          const SizedBox(width: AppSizes.paddingS),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(label, style: AppTypography.bodyTextSmallSemiBold.copyWith(color: AppColors.textPrimary)),
                    ),
                    Text('$done / $total', style: AppTypography.bodyTextSmallMedium.copyWith(color: AppColors.textSecondary)),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppSizes.radiusCircle),
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 7,
                    backgroundColor: AppColors.grey200,
                    color: value >= 1 ? AppColors.success : AppColors.primary,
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

class _ExamTile extends StatelessWidget {
  final ExamItem exam;
  const _ExamTile({required this.exam});

  @override
  Widget build(BuildContext context) {
    final e = exam;
    final String detail;
    switch (e.status) {
      case 'attempted':
        detail = 'Best ${_pct(e.bestPercent)} · ${e.attempts} attempt${e.attempts == 1 ? '' : 's'}'
            '${e.isPassed == true ? ' · Passed' : e.isPassed == false ? ' · Not passed' : ''}';
      case 'open':
        detail = e.endsAt != null ? 'Open till ${_dayTime.format(e.endsAt!)}' : 'Open now';
      case 'upcoming':
        detail = e.startsAt != null ? 'Opens ${_dayTime.format(e.startsAt!)}' : 'Not open yet';
      case 'missed':
        detail = e.endsAt != null ? 'Closed ${_dayTime.format(e.endsAt!)}' : 'Closed';
      default:
        detail = e.folderPath ?? '';
    }
    return _ItemRow(
      icon: Icons.quiz_outlined,
      title: e.title,
      detail: detail,
      status: e.status,
    );
  }
}

class _LiveTile extends StatelessWidget {
  final LiveItem live;
  const _LiveTile({required this.live});

  @override
  Widget build(BuildContext context) {
    final l = live;
    var detail = l.startsAt != null ? _dayTime.format(l.startsAt!) : '';
    if (l.status == 'missed' && l.hasRecording) detail += ' · Recording available';
    if (l.recordingWatchedSeconds > 0) detail += ' · Watched ${_duration(l.recordingWatchedSeconds)}';
    return _ItemRow(
      icon: Icons.videocam_outlined,
      title: l.title,
      detail: detail,
      status: l.status,
    );
  }
}

class _VideoTile extends StatelessWidget {
  final VideoItem video;
  const _VideoTile({required this.video});

  @override
  Widget build(BuildContext context) {
    final v = video;
    final duration = v.durationSeconds;
    final ratio = duration != null && duration > 0
        ? (v.watchedSeconds / duration).clamp(0.0, 1.0)
        : (v.completed ? 1.0 : 0.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            v.completed ? Icons.check_circle : Icons.play_circle_outline,
            size: 20,
            color: v.completed ? AppColors.success : AppColors.textSecondary,
          ),
          const SizedBox(width: AppSizes.paddingS),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  v.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyTextSmallSemiBold.copyWith(color: AppColors.textPrimary),
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppSizes.radiusCircle),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 4,
                    backgroundColor: AppColors.grey200,
                    color: v.completed ? AppColors.success : AppColors.primary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSizes.paddingS),
          Text(
            duration != null && duration > 0
                ? '${_duration(v.watchedSeconds)} / ${_duration(duration)}'
                : _duration(v.watchedSeconds),
            style: AppTypography.bodyTextSmallMedium.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _NotCountedRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final DateTime? when;
  final String status;

  const _NotCountedRow(this.icon, this.title, this.when, this.status);

  @override
  Widget build(BuildContext context) {
    return _ItemRow(
      icon: icon,
      title: title,
      detail: when != null ? _dayTime.format(when!) : '',
      status: status,
    );
  }
}

class _ItemRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final String status;

  const _ItemRow({
    required this.icon,
    required this.title,
    required this.detail,
    required this.status,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 20, color: AppColors.textSecondary),
          const SizedBox(width: AppSizes.paddingS),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyTextSmallSemiBold.copyWith(color: AppColors.textPrimary),
                ),
                if (detail.isNotEmpty)
                  Text(
                    detail,
                    style: AppTypography.bodyTextSmallMedium.copyWith(
                      color: AppColors.textSecondary,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSizes.paddingS),
          _StatusChip(status),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String status;
  const _StatusChip(this.status);

  @override
  Widget build(BuildContext context) {
    final (String label, Color color) = switch (status) {
      'attended' => ('Attended', AppColors.success),
      'attempted' => ('Attempted', AppColors.success),
      'missed' => ('Missed', AppColors.error),
      'live' => ('Live now', AppColors.error),
      'in_progress' => ('In progress', AppColors.warning),
      'open' => ('Open', AppColors.info),
      'upcoming' => ('Upcoming', AppColors.info),
      'before_enrollment' => ('Before enrolling', AppColors.grey500),
      'not_enrolled' => ('Access inactive', AppColors.warningDark),
      'practice' => ('Practice', AppColors.grey500),
      _ => (status, AppColors.grey500),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppSizes.radiusCircle),
      ),
      child: Text(
        label,
        style: AppTypography.bodyTextSmallSemiBold.copyWith(color: color, fontSize: 11),
      ),
    );
  }
}

// ── Scaffolding ────────────────────────────────────────────────────────

class _Section extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;

  const _Section({required this.title, this.subtitle, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSizes.paddingM),
      child: _Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppTypography.bodyTextLargeBold.copyWith(color: AppColors.textPrimary)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!, style: AppTypography.bodyTextSmallMedium.copyWith(color: AppColors.textSecondary)),
            ],
            const SizedBox(height: AppSizes.paddingM),
            child,
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;

  const _Card({required this.child, this.padding = const EdgeInsets.all(AppSizes.paddingM)});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppSizes.radiusM),
        border: Border.all(color: AppColors.grey200),
      ),
      child: child,
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;
  const _Empty(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSizes.paddingM),
      child: Text(text, style: AppTypography.bodyTextSmallMedium.copyWith(color: AppColors.textSecondary)),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSizes.paddingL),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.insights_outlined, size: 56, color: AppColors.grey400),
            const SizedBox(height: AppSizes.paddingM),
            Text(
              message,
              textAlign: TextAlign.center,
              style: AppTypography.bodyTextMedium.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSizes.paddingM),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
