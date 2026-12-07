import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '/providers/nutrition_analytics_provider.dart';
import '/providers/settings_provider.dart';

class NutritionAnalyticsPage extends ConsumerStatefulWidget {
  const NutritionAnalyticsPage({super.key});

  @override
  ConsumerState<NutritionAnalyticsPage> createState() =>
      _NutritionAnalyticsPageState();
}

class _NutritionAnalyticsPageState
    extends ConsumerState<NutritionAnalyticsPage> {
  AnalyticsRange _range = AnalyticsRange.week;
  NutritionMetric _metric = NutritionMetric.calories;

  @override
  Widget build(BuildContext context) {
    final daily = ref.watch(nutritionDailyTotalsProvider(_range));
    final target = _metric.target(ref.watch(macroTargetsProvider));
    return Scaffold(
      appBar: AppBar(title: const Text('Nutrition Analytics')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<AnalyticsRange>(
            showSelectedIcon: false,
            segments: [
              for (final range in AnalyticsRange.values)
                ButtonSegment(value: range, label: Text('${range.days} days')),
            ],
            selected: {_range},
            onSelectionChanged: (v) => setState(() => _range = v.single),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final metric in NutritionMetric.values)
                ChoiceChip(
                  label: Text(metric.label),
                  selected: metric == _metric,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _metric = metric),
                ),
            ],
          ),
          const SizedBox(height: 12),
          daily.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text('Couldn’t load meal history: $e'),
            data: (days) {
              if (days.every((d) => d.mealCount == 0)) {
                return Text('No meals logged in the past ${_range.days} days.');
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _IntakeChart(days: days, metric: _metric, target: target),
                  const SizedBox(height: 12),
                  if (target > 0)
                    _ComparisonCard(days: days, metric: _metric, target: target)
                  else
                    Text(
                      'A positive ${_metric.label.toLowerCase()} target is needed for comparison.',
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _IntakeChart extends StatelessWidget {
  const _IntakeChart({
    required this.days,
    required this.metric,
    required this.target,
  });
  final List<NutritionDailyTotals> days;
  final NutritionMetric metric;
  final int target;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final peak = days.fold<double>(
      TargetComparison.upper(target),
      (max, day) => math.max(max, metric.intake(day)),
    );
    final interval = math.max(1, (peak * 1.1 / 4).ceil()).toDouble();
    final labelStep = (days.length - 1) ~/ 2;
    final unit = metric.unit;
    final points = <FlSpot>[
      for (var i = 0; i < days.length; i++)
        if (days[i].mealCount > 0)
          FlSpot(i.toDouble(), metric.intake(days[i]))
        else
          FlSpot.nullSpot,
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Daily ${metric.label.toLowerCase()}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (target > 0) Text('Current target · $target $unit/day'),
            if (target > 0)
              Text('Shaded range · ±${TargetComparison.tolerancePercent}%'),
            const SizedBox(height: 16),
            SizedBox(
              height: 210,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: (days.length - 1).toDouble(),
                  minY: 0,
                  maxY: 4 * interval,
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: interval,
                  ),
                  borderData: FlBorderData(show: false),
                  rangeAnnotations: RangeAnnotations(
                    horizontalRangeAnnotations: [
                      if (target > 0)
                        HorizontalRangeAnnotation(
                          y1: TargetComparison.lower(target),
                          y2: TargetComparison.upper(target),
                          color: colors.tertiary.withValues(alpha: 0.18),
                        ),
                    ],
                  ),
                  extraLinesData: ExtraLinesData(
                    horizontalLines: [
                      if (target > 0)
                        HorizontalLine(
                          y: target.toDouble(),
                          color: colors.tertiary,
                          strokeWidth: 1.5,
                          dashArray: [5, 4],
                        ),
                    ],
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      axisNameWidget: Text(unit),
                      axisNameSize: 18,
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        interval: interval,
                        getTitlesWidget: (v, _) => Text(
                          '${v.round()}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      axisNameWidget: const Text('Date'),
                      axisNameSize: 18,
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        interval: labelStep.toDouble(),
                        getTitlesWidget: (v, _) {
                          final i = v.round();
                          if (i != 0 && i != labelStep && i != days.length - 1) {
                            return const SizedBox.shrink();
                          }
                          return Text(
                            DateFormat('d MMM').format(days[i].day),
                            style: Theme.of(context).textTheme.labelSmall,
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: points,
                      color: colors.primary,
                      barWidth: 2,
                      dotData: FlDotData(
                        getDotPainter: (spot, percent, bar, i) =>
                            FlDotCirclePainter(
                              radius: days.length > 30 ? 1.5 : 3,
                              color: colors.primary,
                              strokeWidth: 0,
                            ),
                      ),
                    ),
                  ],
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipItems: (spots) => spots.map((spot) {
                        final day = days[spot.x.round()];
                        final delta = spot.y - target;
                        final diff = delta == 0
                            ? 'At target'
                            : '${_amount(delta.abs())} $unit ${delta < 0 ? "below" : "above"} target';
                        final detail = target > 0 ? '\n$diff' : '';
                        return LineTooltipItem(
                          '${DateFormat('d MMM').format(day.day)} · ${_amount(spot.y)} $unit$detail',
                          const TextStyle(color: Colors.white),
                        );
                      }).toList(),
                    ),
                  ),
                ),
                duration: Duration.zero,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _amount(double value) => NumberFormat('0.#').format(value);

class _ComparisonCard extends StatelessWidget {
  const _ComparisonCard({
    required this.days,
    required this.metric,
    required this.target,
  });
  final List<NutritionDailyTotals> days;
  final NutritionMetric metric;
  final int target;

  @override
  Widget build(BuildContext context) {
    final comparison = TargetComparison(days, metric, target);
    final colors = Theme.of(context).colorScheme;
    final groups = [
      ('Below', comparison.below, colors.secondary),
      ('Within', comparison.within, colors.tertiary),
      ('Above', comparison.above, Colors.orangeAccent),
    ];
    String gap(NutritionDailyTotals day, String direction) {
      final diff = (metric.intake(day) - target).abs();
      return '${DateFormat('d MMM').format(day.day)} · ${_amount(diff)} ${metric.unit} $direction target';
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Days by target range',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              '${comparison.logged} of ${days.length - 1} past days logged. Today is still in progress.',
            ),
            if (comparison.logged > 0) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Row(
                  children: [
                    for (final (_, count, color) in groups)
                      if (count > 0)
                        Expanded(
                          flex: count,
                          child: ColoredBox(
                            color: color,
                            child: const SizedBox(height: 10),
                          ),
                        ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  for (final (name, count, color) in groups)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.circle, size: 9, color: color),
                        const SizedBox(width: 4),
                        Text('$name $count'),
                      ],
                    ),
                ],
              ),
              if (comparison.lowest != null || comparison.highest != null) ...[
                const Divider(height: 28),
                Text(
                  'Largest differences',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (comparison.lowest case final day?) Text(gap(day, 'below')),
                if (comparison.highest case final day?) Text(gap(day, 'above')),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
