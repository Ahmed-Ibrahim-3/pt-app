import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pt/models/meal_model.dart';
import 'package:pt/models/saved_meal.dart';
import 'package:pt/providers/nutrition_provider.dart';
import 'package:pt/screens/nutrition_screen.dart';
import 'package:pt/services/nutrition_service.dart';
import 'package:pt/services/saved_meals_service.dart';

class _Foods extends Fake implements NutritionService {
  @override
  Future<List<String>> autocomplete(String expr, {int max = 8}) async => [];

  @override
  Future<List<FSFoodSummary>> searchFoods(
    String query, {
    int max = 20,
    int page = 0,
  }) async => [FSFoodSummary(id: '1', name: 'Oats', type: 'Food')];

  @override
  Future<FSFoodDetails> getFoodDetails(String foodId) async => FSFoodDetails(
    id: foodId,
    name: 'Oats',
    servings: [
      FSServing(
        id: '1',
        description: '1 bowl',
        calories: 150,
        protein: 5,
        carbs: 27,
        fat: 3,
      ),
    ],
  );
}

class _Templates extends SavedMealsDatabaseService {
  _Templates() : super('test');
  final templates = <String, SavedMeal>{};

  @override
  Future<void> init() async {}

  @override
  Future<void> upsert(SavedMeal m) async => templates[m.id] = m;
}

class _MealLog extends MealController {
  final meals = <Meal>[];

  @override
  Future<void> addOrUpdateMeal(Meal meal) async => meals.add(meal);
}

void main() {
  testWidgets(
    'save a draft, update its template, and log it from the same sheet',
    (tester) async {
      final now = DateTime.now();
      final priorWeek = DateTime(now.year, now.month, now.day - 7);
      final monday = DateTime(
        priorWeek.year,
        priorWeek.month,
        priorWeek.day + 1 - priorWeek.weekday,
      );
      final templates = _Templates();
      final log = _MealLog();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mealsForDayProvider.overrideWith(
              (_, day) => Stream.value([
                if (day == monday)
                  Meal(
                    id: 'old',
                    name: 'Earlier lunch',
                    calories: 425,
                    carbs: 40,
                    protein: 32,
                    fat: 15,
                    loggedAt: DateTime(day.year, day.month, day.day, 13),
                  ),
              ]),
            ),
            savedMealsProvider.overrideWith((_) => Stream.value([])),
            savedMealsDbProvider.overrideWithValue(templates),
            mealControllerProvider.overrideWith(() => log),
            nutritionServiceProvider.overrideWithValue(_Foods()),
          ],
          child: const MaterialApp(home: NutritionScreen()),
        ),
      );

      Future<void> tap(Finder target) async {
        await tester.pumpAndSettle();
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.pumpAndSettle();
      await tap(find.byTooltip('Previous week'));
      await tap(find.text('Today'));
      expect(find.textContaining('Today, '), findsOneWidget);
      await tap(find.byTooltip('Previous week'));
      await tap(find.text('${monday.day}'));
      expect(find.text('Earlier lunch'), findsOneWidget);
      expect(find.text('425 kcal'), findsOneWidget);
      await tap(find.text('Create meal'));
      await tester.enterText(find.byType(TextFormField), 'Breakfast');
      await tester.enterText(
        find.widgetWithText(TextField, 'Search foods'),
        'oats',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tap(find.byTooltip('Add'));
      await tap(find.widgetWithText(FilledButton, 'Add'));

      expect(
        tester.getTopLeft(find.text('Added ingredients')).dy,
        lessThan(tester.getTopLeft(find.text('Add foods')).dy),
      );
      expect(
        tester.getTopLeft(find.text('150')).dy,
        lessThan(tester.getTopLeft(find.text('Add foods')).dy),
      );

      await tap(find.text('Save for later'));
      expect(find.text('Saved for later'), findsOneWidget);
      expect(templates.templates.values.single.calories, 150);
      expect(log.meals, isEmpty);

      await tester.enterText(find.byType(TextFormField), 'Breakfast oats');
      await tester.pump();
      await tap(find.text('Save for later'));
      final saved = templates.templates.values.single;
      expect(saved.name, 'Breakfast oats');
      await tap(find.text('Log meal'));
      expect(find.text('Create Meal'), findsNothing);
      final logged = log.meals.single;
      expect(DateUtils.dateOnly(logged.loggedAt), monday);
      expect(logged.name, saved.name);
      expect(logged.notes, saved.notes);
      expect(
        [logged.calories, logged.protein, logged.carbs, logged.fat],
        [150, 5, 27, 3],
      );
    },
  );
}
