import 'package:flutter_riverpod/flutter_riverpod.dart';
import '/models/meal_model.dart';
import '/models/user_settings.dart';
import '/providers/nutrition_provider.dart';

enum AnalyticsRange {
  week(7),
  month(30),
  year(365);

  const AnalyticsRange(this.days);
  final int days;
}

enum NutritionMetric {
  calories('Calories', 'kcal'),
  protein('Protein', 'g'),
  carbs('Carbs', 'g'),
  fat('Fat', 'g');

  const NutritionMetric(this.label, this.unit);
  final String label, unit;

  int target(MacroTargets targets) => switch (this) {
    calories => targets.calories,
    protein => targets.proteinG,
    carbs => targets.carbsG,
    fat => targets.fatG,
  };

  double intake(NutritionDailyTotals day) => switch (this) {
    calories => day.calories,
    protein => day.protein,
    carbs => day.carbs,
    fat => day.fat,
  };
}

class NutritionDailyTotals {
  final DateTime day;
  final int mealCount;
  final double calories, protein, carbs, fat;

  const NutritionDailyTotals(
    this.day, {
    this.mealCount = 0,
    this.calories = 0,
    this.protein = 0,
    this.carbs = 0,
    this.fat = 0,
  });

  NutritionDailyTotals add(Meal m) => NutritionDailyTotals(
    day,
    mealCount: mealCount + 1,
    calories: calories + m.calories,
    protein: protein + m.protein,
    carbs: carbs + m.carbs,
    fat: fat + m.fat,
  );
}

// Build local calendar dates explicitly so a clock change cannot skip a day.
List<NutritionDailyTotals> dailyNutritionTotals(
  List<Meal> meals,
  AnalyticsRange range,
  DateTime today,
) {
  final days = <DateTime, NutritionDailyTotals>{};
  for (var offset = 1 - range.days; offset <= 0; offset++) {
    final date = DateTime(today.year, today.month, today.day + offset);
    days[date] = NutritionDailyTotals(date);
  }
  for (final meal in meals) {
    final local = meal.loggedAt.toLocal();
    final key = DateTime(local.year, local.month, local.day);
    final day = days[key];
    if (day != null) days[key] = day.add(meal);
  }
  return days.values.toList(growable: false);
}

final nutritionDailyTotalsProvider = StreamProvider.autoDispose
    .family<List<NutritionDailyTotals>, AnalyticsRange>((ref, range) async* {
      final db = await ref.watch(readyMealDbProvider.future);
      yield* db.watchAllMeals().map(
        (meals) => dailyNutritionTotals(meals, range, DateTime.now()),
      );
    });

class TargetComparison {
  static const tolerancePercent = 10;
  static double lower(int target) => target * (100 - tolerancePercent) / 100;
  static double upper(int target) => target * (100 + tolerancePercent) / 100;

  int below = 0, within = 0, above = 0;
  NutritionDailyTotals? lowest, highest;
  int get logged => below + within + above;

  TargetComparison(
    List<NutritionDailyTotals> days,
    NutritionMetric metric,
    int target,
  ) {
    // The last bucket is today. Its running total belongs in the chart only.
    for (final day in days.take(days.isEmpty ? 0 : days.length - 1)) {
      if (day.mealCount == 0 || target <= 0) continue;
      final value = metric.intake(day);
      if (value < lower(target)) {
        below++;
        if (lowest == null || value < metric.intake(lowest!)) lowest = day;
      } else if (value > upper(target)) {
        above++;
        if (highest == null || value > metric.intake(highest!)) highest = day;
      } else {
        within++;
      }
    }
  }
}
