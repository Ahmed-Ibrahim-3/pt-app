import 'package:flutter_riverpod/flutter_riverpod.dart';
import '/models/meal_model.dart';
import '/models/saved_meal.dart';
import '/services/saved_meals_service.dart';
import '/services/database_service.dart';
import '/services/nutrition_service.dart';
import '/services/firestore_sync.dart';
import 'auth_provider.dart';

final mealDbProvider = Provider<MealDatabaseService>((ref) => MealDatabaseService());

final initMealsProvider = FutureProvider<void>((ref) async {
  final db = ref.read(mealDbProvider);
  final user = ref.watch(authStateProvider).value;
  await db.init(uid: user?.uid);
});

final readyMealDbProvider = FutureProvider<MealDatabaseService>((ref) async {
  final db = ref.read(mealDbProvider);
  final user = ref.watch(authStateProvider).value;
  await db.init(uid: user?.uid);
  ref.onDispose(() => db.close());
  return db;
});

class MealController extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}
  Future<void> addOrUpdateMeal(Meal meal) async {
    state = const AsyncLoading();
    try {
      await ref.read(mealDbProvider).upsertMeal(meal);
      state = const AsyncData(null);
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
    await ref.read(firestoreSyncProvider).pushMealsNow();
  }

  Future<void> deleteMeal(String id) async {
    state = const AsyncLoading();
    try {
      await ref.read(mealDbProvider).deleteMeal(id);
      state = const AsyncData(null);
    } catch (e, st) {
      state = AsyncError(e, st);
    }
    await ref.read(firestoreSyncProvider).pushMealsNow();
  }
}
final mealControllerProvider =
    AsyncNotifierProvider<MealController, void>(() => MealController());

final mealsForDayProvider = StreamProvider.autoDispose.family<List<Meal>, DateTime>((ref, day) async* {
  final db = await ref.watch(readyMealDbProvider.future);
  yield* db.watchMealsForDay(day);
});

final mealsForTodayProvider = StreamProvider.autoDispose<List<Meal>>((ref) async* {
  final db = await ref.watch(readyMealDbProvider.future);
  yield* db.watchMealsForDay(DateTime.now());
});

final nutritionServiceProvider = Provider<NutritionService>((_) => NutritionService());

final foodSearchQueryProvider = StateProvider.autoDispose<String>((_) => '');

final foodAutocompleteProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  final q = ref.watch(foodSearchQueryProvider);
  if (q.trim().length < 2) return const [];
  return ref.read(nutritionServiceProvider).autocomplete(q.trim(), max: 8);
});

final foodSearchResultsProvider = FutureProvider.autoDispose<List<FSFoodSummary>>((ref) async {
  final q = ref.watch(foodSearchQueryProvider);
  if (q.trim().isEmpty) return const [];
  return ref.read(nutritionServiceProvider).searchFoods(q.trim(), max: 20, page: 0);
});

final foodDetailsProvider =
    FutureProvider.family.autoDispose<FSFoodDetails, String>((ref, foodId) {
  return ref.read(nutritionServiceProvider).getFoodDetails(foodId);
});

final readySavedMealsDbProvider =
    FutureProvider<SavedMealsDatabaseService>((ref) async {
  final db = ref.watch(savedMealsDbProvider);
  await db.init();
  return db;
});

final savedMealsProvider =
    StreamProvider.autoDispose<List<SavedMeal>>((ref) async* {
  final db = await ref.watch(readySavedMealsDbProvider.future);
  yield* db.watchAll();
});

class SavedMealController extends AsyncNotifier<void> {
  @override
  Future<void> build() async {
    await ref.read(savedMealsDbProvider).init();
  }

  Future<void> save(SavedMeal m) async {
    state = const AsyncLoading();
    try {
      await ref.read(savedMealsDbProvider).upsert(m);
      state = const AsyncData(null);
    } catch (e, st) {
      state = AsyncError(e, st);
    }
  }

  Future<void> delete(String id) async {
    state = const AsyncLoading();
    try {
      await ref.read(savedMealsDbProvider).delete(id);
      state = const AsyncData(null);
    } catch (e, st) {
      state = AsyncError(e, st);
    }
  }
}

final savedMealControllerProvider =
    AsyncNotifierProvider<SavedMealController, void>(() => SavedMealController());

final savedMealsDbProvider = Provider<SavedMealsDatabaseService>((ref) {
  final uid = ref.watch(authStateProvider.select((auth) => auth.value?.uid));
  if (uid == null) return SavedMealsDatabaseService(null);
  final sync = ref.watch(firestoreSyncProvider);
  return SavedMealsDatabaseService(uid,
      onChanged: (id, meal) => sync.queueSavedMealChange(uid, id, meal));
});

final initSavedMealsProvider = FutureProvider<void>((ref) async {
  final db = ref.watch(savedMealsDbProvider);
  await db.init();
});

final savedMealsStreamProvider = StreamProvider<List<SavedMeal>>((ref) async* {
  await ref.watch(initSavedMealsProvider.future);
  yield* ref.read(savedMealsDbProvider).watchAll();
});

final savedMealsListProvider = Provider<List<SavedMeal>>((ref) {
  final async = ref.watch(savedMealsStreamProvider);
  return async.value ?? const <SavedMeal>[];
});

final savedMealsActionsProvider = Provider((ref) {
  final savedDb = ref.watch(savedMealsDbProvider);
  final mealDb = ref.read(mealDbProvider);
  return _SavedMealsActions(savedDb: savedDb, mealDb: mealDb, ref: ref);
});

class _SavedMealsActions {
  final SavedMealsDatabaseService savedDb;
  final MealDatabaseService mealDb;
  final Ref ref;
  _SavedMealsActions({required this.savedDb, required this.mealDb, required this.ref});

  Future<void> saveMealTemplate(Meal meal, {String? nameOverride}) async {
    final s = SavedMeal.fromMeal(meal, overrideName: nameOverride);
    await savedDb.init();
    await savedDb.upsert(s);
  }

  Future<void> quickLog(SavedMeal s, DateTime when) async {
    await mealDb.upsertMeal(s.toMeal(when));
  }

  Future<void> delete(String id) => savedDb.delete(id);
}
