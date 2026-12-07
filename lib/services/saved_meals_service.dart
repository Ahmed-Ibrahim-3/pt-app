import 'package:hive/hive.dart';
import '../models/saved_meal.dart';

class SavedMealsDatabaseService {
  SavedMealsDatabaseService(this.uid, {this.onChanged});
  final void Function(String id, SavedMeal? meal)? onChanged;

  final String? uid;
  String get _boxName => 'saved_meals_box_${uid ?? 'anon'}';
  Box<SavedMeal>? _box;

  Future<void> init() async {
    _box ??= await Hive.openBox<SavedMeal>(_boxName);
  }

  Box<SavedMeal> get _requireBox {
    final b = _box;
    if (b == null) {
      throw StateError('SavedMealsDatabaseService not initialized. Call init() first.');
    }
    return b;
  }

  Future<SavedMeal?> getById(String id) async => _requireBox.get(id);

  Future<void> upsert(SavedMeal m) async {
    await _requireBox.put(m.id, m);
    onChanged?.call(m.id, m);
  }

  Future<void> delete(String id) async {
    await _requireBox.delete(id);
    onChanged?.call(id, null);
  }

  List<SavedMeal> getAll() => _requireBox.values.toList(growable: false);

  Stream<List<SavedMeal>> watchAll() async* {
    final box = _requireBox;
    yield getAll();
    yield* box.watch().map((_) => getAll());
  }
}
