import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:pt/models/user_settings.dart';
import 'package:pt/models/workout_plan.dart';
import 'package:pt/models/workout_plan_assignment.dart';
import 'package:pt/models/workout_session.dart';
import 'package:pt/providers/exercise_provider.dart';
import 'package:pt/providers/settings_provider.dart';
import 'package:pt/providers/workout_provider.dart';
import 'package:pt/screens/exercise_screen.dart';
import 'package:pt/screens/exercise_scoring.dart';
import 'package:pt/screens/workout_editor.dart';
import 'package:pt/screens/workout_session.dart';
import 'package:pt/services/exercises_service.dart';

class _Api extends Fake implements ExerciseApiService {
  final searches = <(String?, String?)>[];
  @override
  Future<List<ExerciseApiItem>> search({
    String? name,
    String? muscle,
    String? type,
    String? difficulty,
  }) async {
    searches.add((name, muscle));
    return [
      ExerciseApiItem(
        name: '${name ?? "Exercise"} (${muscle ?? "all"})',
        type: '',
        muscle: muscle ?? '',
        equipment: '',
        difficulty: '',
        instructions: '',
      ),
    ];
  }
}

class _Settings extends SettingsNotifier {
  @override
  Future<UserSettings> build() async => UserSettings.initial();
}

const bench = 'barbell bench press|chest|barbell';
const fly = 'chest fly|chest|machine';

Future<WorkoutSessionRepo> openHistory(String name) async {
  if (!Hive.isAdapterRegistered(4)) {
    Hive.registerAdapter(WorkoutSessionAdapter());
    Hive.registerAdapter(WorkoutEntryAdapter());
    Hive.registerAdapter(SetEntryAdapter());
  }
  final box = await Hive.openBox<WorkoutSession>(name, bytes: Uint8List(0));
  addTearDown(box.close);
  return WorkoutSessionRepo(box);
}

void main() {
  test(
    'repeat exercises copy the last earlier completed sets across plans and preserve resumed edits',
    () async {
      final repo = await openHistory('history_test');
      Future<WorkoutSession> start(int day, int plan, List<String> ids) =>
          repo.startOrResume(
            dateLocal: DateTime(2026, 4, day),
            planKey: plan,
            exerciseStableIds: ids,
          );
      final original = await start(1, 1, [bench]);
      expect(original.entries.single.sets.length, 3);
      original.entries.single
        ..done = true
        ..sets = [
          SetEntry(reps: 8, weight: 22.25, done: true),
          SetEntry(reps: 6, weight: 25, done: true),
        ];
      await repo.save(original);
      await repo.complete(original.date);
      final draft = await start(2, 2, [bench]);
      draft.entries.single.sets.first.weight = 10;
      await repo.save(draft);
      final later = await start(6, 1, [bench]);
      later.entries.single.sets.first.weight = 80;
      await repo.save(later);
      await repo.complete(later.date);
      final repeat = await start(4, 3, [fly, bench]);
      final sets = repeat.entries.last.sets;
      expect(sets.map((s) => (s.reps, s.weight, s.done)), [
        (8, 22.25, false),
        (6, 25.0, false),
      ]);
      expect(repeat.entries.last.done, isFalse);
      expect(
        repeat.entries.first.sets.every((s) => s.reps == 0 && s.weight == 0),
        isTrue,
      );
      sets.first.weight = 30;
      await repo.save(repeat);
      expect(
        (await start(4, 3, [fly, bench])).entries.last.sets.first.weight,
        30,
      );
      expect(original.entries.single.sets.first.weight, 22.25);
      expect(
        WorkoutSession.fromMap(original.toMap()).entries.single.done,
        isTrue,
      );
      final other = await openHistory('other_history_test');
      final isolated = await other.startOrResume(
        dateLocal: repeat.date,
        planKey: 1,
        exerciseStableIds: [bench],
      );
      expect(isolated.entries.single.sets.first.weight, 0);
    },
  );

  test(
    'device-only recovery matches the account schedule, preserves set data and skips existing days',
    () async {
      final legacy = await openHistory('legacy_test');
      final account = await openHistory('recovered_test');
      if (!Hive.isAdapterRegistered(2)) {
        Hive.registerAdapter(ExercisePlanAdapter());
      }
      if (!Hive.isAdapterRegistered(3)) {
        Hive.registerAdapter(PlanAssignmentAdapter());
      }
      final plans = await Hive.openBox<ExercisePlan>(
        'recovery_plans',
        bytes: Uint8List(0),
      );
      final assigned = await Hive.openBox<PlanAssignment>(
        'recovery_assignments',
        bytes: Uint8List(0),
      );
      addTearDown(plans.close);
      addTearDown(assigned.close);
      final plan = ExercisePlan(
        name: 'Bench',
        exerciseIds: [bench],
        createdAt: DateTime(2026),
      );
      await plans.put(1, plan);
      for (var i = 1; i <= 4; i++) {
        final day = DateTime(2026, 1, i);
        final old = await legacy.startOrResume(
          dateLocal: day,
          planKey: 1,
          exerciseStableIds: [i == 2 ? fly : bench],
        );
        old.entries.single.sets.first = SetEntry(
          reps: 5,
          weight: 40.25,
          done: true,
        );
        await legacy.complete(day);
        if (i != 3) {
          await assigned.put(
            '2026-01-0$i',
            PlanAssignment(date: day, planKey: 1, completed: true),
          );
        }
        if (i == 4) {
          await account.startOrResume(
            dateLocal: day,
            planKey: 1,
            exerciseStableIds: [bench],
          );
        }
      }
      final matches = account.recoverableSessions(legacy.box, assigned, [plan]);
      expect(matches.map((s) => s.date.day), [1]);
      await account.moveLegacySessions(legacy.box, matches);
      final saved = account.getForDay(DateTime(2026, 1, 1))!;
      expect(saved.completed, isTrue);
      expect(saved.entries.single.sets.first.toMap(), {
        'weight': 40.25,
        'reps': 5,
        'done': true,
      });
      expect(legacy.box.length, 3);
      expect(
        account.recoverableSessions(legacy.box, assigned, [plan]),
        isEmpty,
      );
    },
  );

  testWidgets(
    'the editor clears its muscle filter and each route starts with a fresh search',
    (tester) async {
      final api = _Api();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [exerciseApiProvider.overrideWithValue(api)],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PlanEditorPage()),
                  ),
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Open editor'));
      final field = find.widgetWithText(TextField, 'Search exercises');
      await tester.enterText(field, 'press');
      await tester.pumpAndSettle();
      await tap(find.text('chest'));
      expect(api.searches.last, ('press', 'chest'));
      await tap(find.text('All'));
      expect(find.text('press (all)'), findsOneWidget);
      await tap(find.text('chest'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(find.text('Open editor'));
      expect(tester.widget<TextField>(field).controller?.text ?? '', isEmpty);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All'))
            .selected,
        isTrue,
      );
      expect(find.text('Start typing or pick a muscle group'), findsOneWidget);
    },
  );

  testWidgets(
    'exercise weeks can go back, assign a historical day, and jump to today',
    (tester) async {
      final weeks = <DateTime>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            plansStreamProvider.overrideWith((_) => Stream.value([])),
            weekAssignmentsProvider.overrideWith((_, day) {
              weeks.add(day);
              return Stream.value({});
            }),
          ],
          child: const MaterialApp(home: ExerciseScreen()),
        ),
      );
      await tester.pumpAndSettle();
      final current = weeks.last;
      await tester.tap(find.byTooltip('Previous week'));
      await tester.pumpAndSettle();
      expect(weeks.last, DateUtils.addDaysToDate(current, -7));
      await tester.longPress(find.text('${weeks.last.day}'));
      await tester.pumpAndSettle();
      expect(
        find.text('Assign to ${weeks.last.toIso8601String().split('T').first}'),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Today, '), findsOneWidget);
    },
  );

  testWidgets(
    'workout fields are editable prefilled sets and supported lifts open their scoring template',
    (tester) async {
      final repo = await openHistory('ui_history_test');
      if (!Hive.isAdapterRegistered(2)) {
        Hive.registerAdapter(ExercisePlanAdapter());
      }
      final plans = await Hive.openBox<ExercisePlan>(
        'ui_plans_test',
        bytes: Uint8List(0),
      );
      addTearDown(plans.close);
      final plan = ExercisePlan(
        name: 'Upper body',
        exerciseIds: [bench, fly],
        createdAt: DateTime(2026),
      );
      await plans.put(1, plan);
      final old = await repo.startOrResume(
        dateLocal: DateTime(2026, 1, 1),
        planKey: 4,
        exerciseStableIds: [bench],
      );
      old.entries.first.sets = [SetEntry(reps: 9, weight: 32.25)];
      await repo.save(old);
      await repo.complete(old.date);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            plansStreamProvider.overrideWith((_) => Stream.value([plan])),
            workoutSessionRepoProvider.overrideWith((_) async => repo),
            settingsProvider.overrideWith(_Settings.new),
          ],
          child: MaterialApp(
            home: WorkoutSessionPage(date: DateTime(2026, 1, 2), planKey: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '9'), findsOneWidget);
      final weight = find.widgetWithText(TextField, '32.25');
      expect(weight, findsOneWidget);
      await tester.enterText(weight, '35.75');
      await tester.pumpAndSettle();
      expect(
        repo.getForDay(DateTime(2026, 1, 2))!.entries.first.sets.first.weight,
        35.75,
      );
      expect(find.text('Check form'), findsOneWidget);
      await tester.tap(find.text('Check form'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester
            .widget<ExerciseScoringCameraPage>(
              find.byType(ExerciseScoringCameraPage),
            )
            .initialExerciseId,
        'bench_press',
      );
      expect(
        tester
            .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
            .value,
        'bench_press',
      );
    },
  );
}
