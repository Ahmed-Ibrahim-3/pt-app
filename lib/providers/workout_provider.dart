import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import '../models/workout_session.dart';
import '../models/workout_plan.dart';
import '../models/workout_plan_assignment.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'exercise_provider.dart';
import 'auth_provider.dart';
import '../services/firestore_sync.dart';

String _dateKey(DateTime local) {
  final d = DateTime(local.year, local.month, local.day);
  final mm = d.month.toString().padLeft(2, '0');
  final dd = d.day.toString().padLeft(2, '0');
  return '${d.year}-$mm-$dd';
}

class WorkoutSessionRepo {
  WorkoutSessionRepo(this.box, {this.onSaved});
  final void Function(String key, WorkoutSession session)? onSaved;
  final Box<WorkoutSession> box;

  WorkoutSession? getForDay(DateTime local) => box.get(_dateKey(local));

  List<WorkoutSession> recoverableSessions(
    Box<WorkoutSession> legacy,
    Box<PlanAssignment> assignments,
    List<ExercisePlan> plans,
  ) {
    final byKey = {for (final plan in plans) plan.key: plan};
    return legacy.values.where((session) {
      final key = _dateKey(session.date);
      final assignment = assignments.get(key);
      final plan = byKey[session.planKey];
      return !box.containsKey(key) &&
          assignment?.planKey == session.planKey &&
          plan != null &&
          listEquals(plan.exerciseIds, [
            for (final entry in session.entries) entry.exerciseStableId,
          ]);
    }).toList();
  }

  Future<void> moveLegacySessions(
    Box<WorkoutSession> legacy,
    List<WorkoutSession> sessions,
  ) async {
    for (final session in sessions) {
      final key = _dateKey(session.date);
      if (box.containsKey(key) || !identical(legacy.get(key), session)) {
        continue;
      }
      // Copy nested sets as well. A HiveObject can belong to only one box.
      await save(WorkoutSession.fromMap(session.toMap()));
      await legacy.delete(key);
    }
  }

  Future<WorkoutSession> startOrResume({
    required DateTime dateLocal,
    required int planKey,
    required List<String> exerciseStableIds,
  }) async {
    final key = _dateKey(dateLocal);
    final existing = box.get(key);
    if (existing != null &&
        existing.planKey == planKey &&
        existing.completed == false) {
      return existing;
    }
    final day = DateTime(dateLocal.year, dateLocal.month, dateLocal.day);
    final needed = exerciseStableIds.toSet();
    final previous = <String, List<SetEntry>>{};
    final history =
        box.values.where((s) => s.completed && s.date.isBefore(day)).toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    for (final session in history) {
      for (final entry in session.entries) {
        if (!needed.contains(entry.exerciseStableId) || entry.sets.isEmpty) {
          continue;
        }
        previous[entry.exerciseStableId] = entry.sets;
        needed.remove(entry.exerciseStableId);
      }
      if (needed.isEmpty) break;
    }
    final fresh = WorkoutSession(
      date: day,
      planKey: planKey,
      entries: [
        for (final id in exerciseStableIds)
          WorkoutEntry(
            exerciseStableId: id,
            sets: [
              if (previous[id] case final sets?)
                for (final set in sets)
                  SetEntry(reps: set.reps, weight: set.weight)
              else
                for (int i = 0; i < 3; i++) SetEntry(),
            ],
          ),
      ],
      startedAt: DateTime.now(),
    );
    await save(fresh);
    return fresh;
  }

  Future<void> save(WorkoutSession s) async {
    final key = _dateKey(s.date);
    await box.put(key, s);
    onSaved?.call(key, s);
  }

  Future<void> complete(DateTime dateLocal) async {
    final s = box.get(_dateKey(dateLocal));
    if (s != null) {
      s.completed = true;
      s.finishedAt = DateTime.now();
      await save(s);
    }
  }

  Stream<WorkoutSession?> watchForDay(DateTime local) async* {
    final key = _dateKey(local);
    WorkoutSession? snap() => box.get(key);
    yield snap();
    yield* box.watch(key: key).map((_) => snap());
  }

  Stream<List<WorkoutSession>> watchAll() async* {
    List<WorkoutSession> snap() {
      final items = box.values.toList()
        ..sort((a, b) => a.date.compareTo(b.date));
      return items;
    }

    yield snap();
    yield* box.watch().map((_) => snap());
  }
}

final workoutSessionRepoProvider = FutureProvider<WorkoutSessionRepo>((
  ref,
) async {
  final uid = ref.watch(authStateProvider.select((auth) => auth.value?.uid));
  final sync = ref.watch(firestoreSyncProvider);
  final box = await Hive.openBox<WorkoutSession>(
    ExerciseHive.sessionsBoxFor(uid),
  );
  if (uid == null) return WorkoutSessionRepo(box);
  await sync.restoreWorkoutSessions(uid, box);
  return WorkoutSessionRepo(
    box,
    onSaved: (key, session) => sync.queueWorkoutSession(uid, key, session),
  );
});

final workoutSessionForDayProvider = StreamProvider.autoDispose
    .family<WorkoutSession?, DateTime>((ref, day) async* {
      final repo = await ref.watch(workoutSessionRepoProvider.future);
      yield* repo.watchForDay(day);
    });

final allSessionsProvider = StreamProvider<List<WorkoutSession>>((ref) async* {
  final repo = await ref.watch(workoutSessionRepoProvider.future);
  yield* repo.watchAll();
});
