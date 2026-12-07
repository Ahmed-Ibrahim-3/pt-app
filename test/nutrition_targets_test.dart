import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pt/models/meal_model.dart';
import 'package:pt/models/user_settings.dart';
import 'package:pt/providers/exercise_analytics_provider.dart';
import 'package:pt/providers/nutrition_analytics_provider.dart';
import 'package:pt/providers/nutrition_provider.dart';
import 'package:pt/providers/settings_provider.dart';
import 'package:pt/screens/dashboard_screen.dart';
import 'package:pt/screens/nutrition_analytics_screen.dart';

Meal meal(DateTime day, double protein) => Meal(
  id: day.toIso8601String(),
  loggedAt: day,
  name: 'Lunch',
  calories: protein * 4,
  protein: protein,
  carbs: 20,
  fat: 2,
);

const targets = MacroTargets(
  calories: 2000,
  proteinG: 100,
  carbsG: 250,
  fatG: 60,
);

class _Settings extends SettingsNotifier {
  @override
  Future<UserSettings> build() async => UserSettings.initial();
}

void main() {
  final end = DateTime(2026, 3, 30);
  final meals = [
    meal(DateTime(2026, 3, 24, 12), 0),
    meal(DateTime(2026, 3, 25, 23, 58), 90),
    meal(DateTime(2026, 3, 26, 8), 60),
    meal(DateTime(2026, 3, 26, 16), 50),
    meal(DateTime(2026, 3, 29, 23, 59), 130),
    meal(end, 300),
    meal(DateTime(2026, 3, 31), 500),
  ];

  test(
    'comparison uses calendar days, includes the band edges, and omits today and empty logs',
    () {
      for (final range in AnalyticsRange.values) {
        final days = dailyNutritionTotals(meals, range, end);
        expect(days.length, range.days);
        expect(days.last.day, end);
        final comparison = TargetComparison(days, NutritionMetric.protein, 100);
        expect(
          [comparison.below, comparison.within, comparison.above],
          [1, 2, 1],
        );
        expect(comparison.highest!.protein, 130);
        expect(comparison.lowest!.protein, 0);
      }
    },
  );

  testWidgets(
    'target chart shows missing dates, changes nutrient and period, and handles an empty range',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            macroTargetsProvider.overrideWithValue(targets),
            nutritionDailyTotalsProvider.overrideWith(
              (_, range) => Stream.value(
                dailyNutritionTotals(
                  range == AnalyticsRange.year ? [] : meals,
                  range,
                  end,
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: NutritionAnalyticsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Protein'));
      await tester.pumpAndSettle();
      expect(find.text('Current target · 100 g/day'), findsOneWidget);
      final chart = tester.widget<LineChart>(find.byType(LineChart)).data;
      expect(chart.extraLinesData.horizontalLines.single.y, 100);
      expect(
        chart.lineBarsData.single.spots.where((spot) => spot.isNull()).length,
        2,
      );
      await tester.ensureVisible(find.text('Largest differences'));
      expect(find.text('Above 1'), findsOneWidget);
      expect(find.text('29 Mar · 30 g above target'), findsOneWidget);
      final range = find.text('30 days');
      await tester.ensureVisible(range);
      await tester.tap(range);
      await tester.pumpAndSettle();
      expect(tester.widget<LineChart>(find.byType(LineChart)).data.maxX, 29);
      await tester.tap(find.text('365 days'));
      await tester.pumpAndSettle();
      expect(
        find.text('No meals logged in the past 365 days.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'home macro bars fill from zero and cap at the target while grams keep increasing',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final stream = StreamController<List<Meal>>();
      addTearDown(stream.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            macroTargetsProvider.overrideWithValue(targets),
            mealsForTodayProvider.overrideWith((_) => stream.stream),
            readyMealDbProvider.overrideWith(
              (_) => throw StateError('No calendar data'),
            ),
            muscleSplitProvider.overrideWith((_, range) => MuscleSplit({})),
          ],
          child: const MaterialApp(home: DashboardScreen()),
        ),
      );
      for (final grams in [0.0, 50.0, 120.0]) {
        stream.add(grams == 0 ? [] : [meal(end, grams)]);
        await tester.pumpAndSettle();
        final bar = find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == 'Protein',
        );
        final fill = find.descendant(
          of: bar,
          matching: find.byType(AnimatedContainer),
        );
        expect(tester.getSize(fill).height, 90 * (grams / 100).clamp(0, 1));
        expect(
          find.descendant(of: bar, matching: find.text('${grams.round()}g')),
          findsOneWidget,
        );
      }
    },
  );
}
