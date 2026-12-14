import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/app_sizes.dart';
import 'package:nexora/core/theme/app_typography.dart';
import 'package:nexora/features/course_performance/data/models/course_performance.dart';

/// One slice of a [PerformanceDonut].
class DonutSlice {
  final String label;
  final double value;
  final Color color;
  const DonutSlice(this.label, this.value, this.color);
}

/// Donut with a centre label and a legend underneath. Draws an empty
/// grey ring when every slice is zero instead of a blank space.
class PerformanceDonut extends StatelessWidget {
  final List<DonutSlice> slices;
  final String centerTop;
  final String centerBottom;
  final double size;

  const PerformanceDonut({
    super.key,
    required this.slices,
    required this.centerTop,
    required this.centerBottom,
    this.size = 170,
  });

  @override
  Widget build(BuildContext context) {
    final visible = slices.where((s) => s.value > 0).toList();
    final sections = visible.isEmpty
        ? [
            PieChartSectionData(
              value: 1,
              color: AppColors.grey200,
              radius: 22,
              showTitle: false,
            ),
          ]
        : [
            for (final s in visible)
              PieChartSectionData(
                value: s.value,
                color: s.color,
                radius: 22,
                showTitle: false,
              ),
          ];

    return Column(
      children: [
        SizedBox(
          height: size,
          width: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  sections: sections,
                  centerSpaceRadius: size / 2 - 30,
                  sectionsSpace: visible.length > 1 ? 2 : 0,
                  startDegreeOffset: -90,
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    centerTop,
                    style: AppTypography.h4Bold.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    centerBottom,
                    style: AppTypography.bodyTextSmallMedium.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSizes.paddingM),
        Wrap(
          spacing: AppSizes.paddingM,
          runSpacing: AppSizes.paddingS,
          alignment: WrapAlignment.center,
          children: [
            for (final s in slices)
              LegendDot(label: '${s.label} (${s.value.round()})', color: s.color),
          ],
        ),
      ],
    );
  }
}

class LegendDot extends StatelessWidget {
  final String label;
  final Color color;
  const LegendDot({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: AppTypography.bodyTextSmallMedium.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// Minutes watched per day for the last [days] days, zero-filled so gaps
/// read as gaps rather than disappearing.
class DailyWatchChart extends StatelessWidget {
  final List<DailyWatch> daily;
  final int days;

  const DailyWatchChart({super.key, required this.daily, this.days = 14});

  @override
  Widget build(BuildContext context) {
    // Days are IST calendar days from the server; build the axis from
    // today in IST so the last bar is "today" for the server too.
    final todayIst = DateTime.now().toUtc().add(const Duration(minutes: 330));
    final today = DateTime(todayIst.year, todayIst.month, todayIst.day);
    final byDay = <DateTime, double>{
      for (final d in daily) DateTime(d.date.year, d.date.month, d.date.day): d.exactMinutes,
    };
    final axis = [
      for (var i = days - 1; i >= 0; i--) today.subtract(Duration(days: i)),
    ];
    final values = [for (final d in axis) byDay[d] ?? 0];
    final maxY = math.max(10.0, (values.reduce(math.max) * 1.2).ceilToDouble());
    final label = DateFormat('d/M');

    return SizedBox(
      height: 190,
      child: BarChart(
        BarChartData(
          maxY: maxY,
          alignment: BarChartAlignment.spaceAround,
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: maxY / 4,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: AppColors.grey200, strokeWidth: 1),
          ),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipItem: (group, _, rod, __) => BarTooltipItem(
                '${label.format(axis[group.x])}\n${_minSec(rod.toY)}',
                AppTypography.bodyTextSmallSemiBold.copyWith(
                  color: AppColors.alwaysWhite,
                ),
              ),
            ),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 32,
                interval: maxY / 4,
                getTitlesWidget: (v, _) => Text(
                  v.round().toString(),
                  style: AppTypography.bodyTextSmallMedium.copyWith(
                    color: AppColors.textSecondary,
                    fontSize: 10,
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 22,
                getTitlesWidget: (v, _) {
                  final i = v.toInt();
                  // Every other day, so labels never collide on a phone.
                  if (i < 0 || i >= axis.length || (axis.length - 1 - i).isOdd) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      label.format(axis[i]),
                      style: AppTypography.bodyTextSmallMedium.copyWith(
                        color: AppColors.textSecondary,
                        fontSize: 10,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          barGroups: [
            for (var i = 0; i < values.length; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: values[i],
                    width: 10,
                    color: AppColors.primary,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Best score per attempted exam, in the order they were taken.
class ExamScoreChart extends StatelessWidget {
  final List<ExamItem> attempted;

  const ExamScoreChart({super.key, required this.attempted});

  @override
  Widget build(BuildContext context) {
    final points = attempted
        .where((e) => e.bestPercent != null)
        .toList()
      ..sort((a, b) => (a.lastAttemptAt ?? DateTime(1970))
          .compareTo(b.lastAttemptAt ?? DateTime(1970)));

    return SizedBox(
      height: 190,
      child: LineChart(
        LineChartData(
          minY: 0,
          maxY: 100,
          minX: 0,
          maxX: math.max(1, points.length - 1).toDouble(),
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: 25,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: AppColors.grey200, strokeWidth: 1),
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipItems: (spots) => [
                for (final s in spots)
                  LineTooltipItem(
                    '${points[s.x.toInt()].title}\n${s.y.toStringAsFixed(1)}%',
                    AppTypography.bodyTextSmallSemiBold.copyWith(
                      color: AppColors.alwaysWhite,
                    ),
                  ),
              ],
            ),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 34,
                interval: 25,
                getTitlesWidget: (v, _) => Text(
                  '${v.round()}%',
                  style: AppTypography.bodyTextSmallMedium.copyWith(
                    color: AppColors.textSecondary,
                    fontSize: 10,
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 22,
                interval: 1,
                getTitlesWidget: (v, _) => Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '#${v.toInt() + 1}',
                    style: AppTypography.bodyTextSmallMedium.copyWith(
                      color: AppColors.textSecondary,
                      fontSize: 10,
                    ),
                  ),
                ),
              ),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (var i = 0; i < points.length; i++)
                  FlSpot(i.toDouble(), points[i].bestPercent!.clamp(0, 100).toDouble()),
              ],
              isCurved: true,
              preventCurveOverShooting: true,
              color: AppColors.primary,
              barWidth: 3,
              dotData: const FlDotData(show: true),
              belowBarData: BarAreaData(
                show: true,
                color: AppColors.primary.withValues(alpha: 0.12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Live classes and exams the learner couldn't have taken, split by why:
/// before their first purchase, or while their access had lapsed.
class NotCountedChart extends StatelessWidget {
  final NotCounted notCounted;

  const NotCountedChart({super.key, required this.notCounted});

  static Color get beforeColor => AppColors.grey400;
  static Color get lapsedColor => AppColors.warning;

  @override
  Widget build(BuildContext context) {
    final n = notCounted;
    final maxY = math.max(
      4.0,
      ([
                n.liveBeforeEnrollment,
                n.liveWhileNotEnrolled,
                n.examsBeforeEnrollment,
                n.examsWhileNotEnrolled,
              ].reduce(math.max) *
              1.3)
          .ceilToDouble(),
    );
    const groups = ['Live classes', 'Exams'];

    BarChartGroupData group(int x, int before, int lapsed) => BarChartGroupData(
      x: x,
      barsSpace: 6,
      barRods: [
        BarChartRodData(
          toY: before.toDouble(),
          width: 18,
          color: beforeColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
        ),
        BarChartRodData(
          toY: lapsed.toDouble(),
          width: 18,
          color: lapsedColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
        ),
      ],
    );

    return Column(
      children: [
        SizedBox(
          height: 170,
          child: BarChart(
            BarChartData(
              maxY: maxY,
              alignment: BarChartAlignment.spaceEvenly,
              borderData: FlBorderData(show: false),
              gridData: FlGridData(
                drawVerticalLine: false,
                getDrawingHorizontalLine: (_) =>
                    FlLine(color: AppColors.grey200, strokeWidth: 1),
              ),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 28,
                    interval: math.max(1, (maxY / 4).ceil()).toDouble(),
                    getTitlesWidget: (v, _) => Text(
                      v.round().toString(),
                      style: AppTypography.bodyTextSmallMedium.copyWith(
                        color: AppColors.textSecondary,
                        fontSize: 10,
                      ),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 24,
                    getTitlesWidget: (v, _) => Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        groups[v.toInt().clamp(0, 1)],
                        style: AppTypography.bodyTextSmallSemiBold.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              barGroups: [
                group(0, n.liveBeforeEnrollment, n.liveWhileNotEnrolled),
                group(1, n.examsBeforeEnrollment, n.examsWhileNotEnrolled),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSizes.paddingS),
        Wrap(
          spacing: AppSizes.paddingM,
          alignment: WrapAlignment.center,
          children: [
            LegendDot(label: 'Before you enrolled', color: beforeColor),
            LegendDot(label: 'While access was inactive', color: lapsedColor),
          ],
        ),
      ],
    );
  }
}

/// 2.5 → "2m 30s", 0.4 → "24s".
String _minSec(double minutes) {
  final total = (minutes * 60).round();
  final h = total ~/ 3600, m = (total % 3600) ~/ 60, s = total % 60;
  if (h > 0) return '${h}h ${m}m ${s}s';
  return m > 0 ? '${m}m ${s}s' : '${s}s';
}
