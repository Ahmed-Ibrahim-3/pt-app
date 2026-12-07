import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'exercise_scoring.dart';
import '../widgets/week_selector.dart';
import 'package:hive/hive.dart';
import '/models/workout_session.dart';
import '/providers/workout_provider.dart';

import '/providers/exercise_provider.dart';

import '/models/workout_plan.dart';

import 'workout_viewer.dart';
import 'workout_editor.dart';
import 'workout_session.dart';
import 'exercise_analytics_screen.dart';

const int kRestPlanKey = -1;
enum _WorkoutsMenu { edit, delete }

String _parseNameFromStableId(String stableId) {
  final parts = stableId.split('|');
  return parts.isNotEmpty ? parts.first : stableId;
}

class ExerciseScreen extends ConsumerStatefulWidget {
  const ExerciseScreen({super.key});
  @override
  ConsumerState<ExerciseScreen> createState() => _ExerciseScreenState();
}

class _ExerciseScreenState extends ConsumerState<ExerciseScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;
  late DateTime _selectedDay;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    final now = DateTime.now();
    _selectedDay = DateTime(now.year, now.month, now.day);
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  void _selectDay(DateTime d) {
    setState(() => _selectedDay = DateTime(d.year, d.month, d.day));
  }

  Future<void> _openAssignmentSheet(DateTime day) async {
    _selectDay(day);
    final plans = ref.read(plansStreamProvider).value ?? const <ExercisePlan>[];
    final chosen = await showModalBottomSheet<_AssignAction>(
      context: context,
      showDragHandle: true,
      builder: (_) {
        return _AssignmentSheet(
          day: day,
          plans: plans,
        );
      },
    );

    if (chosen == null) return;

    final repo = ref.read(assignmentRepoProvider);
    try {
      if (chosen is _AssignSetPlan) {
        await repo.assign(day, chosen.planKey); 
        await repo.setCompleted(day, false); 
      } else if (chosen is _AssignRest) {
        await repo.assign(day, kRestPlanKey); 
        await repo.setCompleted(day, false);
      } else if (chosen is _AssignClear) {
        await repo.clear(day);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Couldn’t update assignment: $e')));
    }
    setState(() {});
  }

  bool _recovering = false;

  Widget _recoverPreviousSessions(List<ExercisePlan> plans) {
    if (!Hive.isBoxOpen(ExerciseHive.sessionsBox) || plans.isEmpty) return const SizedBox.shrink();
    final legacy = Hive.box<WorkoutSession>(ExerciseHive.sessionsBox);
    if (legacy.isEmpty) return const SizedBox.shrink();
    final repo = ref.watch(workoutSessionRepoProvider).value;
    if (repo == null) return const SizedBox.shrink();
    final assignments = ref.watch(assignmentRepoProvider).box;
    final matches = repo.recoverableSessions(legacy, assignments, plans);
    if (matches.isEmpty) return const SizedBox.shrink();
    return TextButton.icon(
      icon: const Icon(Icons.history),
      label: const Text('Recover previous workout logs'),
      onPressed: _recovering ? null : () async {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Recover previous workout logs?'),
            content: Text('${matches.length} older workout log(s) on this device match dates and exercises '
              'in your schedule. Earlier versions saved them without an account ID. '
              'Move them into this account only if they are yours.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Move logs')),
            ],
          ),
        );
        if (!mounted || confirmed != true || ref.read(workoutSessionRepoProvider).value != repo) return;
        setState(() => _recovering = true);
        try {
          await repo.moveLegacySessions(legacy, matches);
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Workout logs recovered.')));
        } catch (error) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn’t recover workout logs: $error')));
        } finally {
          if (mounted) setState(() => _recovering = false);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final monday = DateUtils.addDaysToDate(_selectedDay, 1 - _selectedDay.weekday);
    final assignmentsAsync = ref.watch(weekAssignmentsProvider(monday));
    final plans = ref.watch(plansStreamProvider).value ?? const <ExercisePlan>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Exercise'),
        actions: [
          IconButton(
            tooltip: 'Check exercise form',
            icon: const Icon(Icons.video_camera_front_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const ExerciseScoringCameraPage(),
            )),
          ),
          IconButton(
            tooltip: 'Analytics',
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExerciseAnalyticsPage()));
            }, 
            icon: const Icon(Icons.show_chart))
        ],
        bottom: TabBar(
          controller: _tab,
          tabs: const [
            Tab(text: 'Week'),
            Tab(text: 'Workouts'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tab,
        children: [
          ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: WeekSelector(
                  selected: _selectedDay,
                  onSelected: _selectDay,
                  onDayLongPress: _openAssignmentSheet,
                ),
              ),

              if (assignmentsAsync.hasValue) _recoverPreviousSessions(plans),
              assignmentsAsync.when(
                data: (assignments) {
                  final a = assignments[_selectedDay];
                  if (a == null) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Card(
                        elevation: 2,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              const Icon(Icons.event_busy),
                              const SizedBox(width: 12),
                              const Expanded(
                                  child: Text('No workout assigned for this day')),
                              FilledButton(
                                onPressed: () => _openAssignmentSheet(_selectedDay),
                                child: const Text('Assign'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }

                  if (a.planKey == kRestPlanKey) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Card(
                        elevation: 2,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Icon(
                                a.completed ? Icons.check_circle : Icons.self_improvement,
                                color: a.completed ? Colors.green : null,
                              ),
                              const SizedBox(width: 12),
                              const Expanded(child: Text('Rest day')),
                              TextButton(
                                onPressed: () => _openAssignmentSheet(_selectedDay),
                                child: const Text('Change'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }

                  final plan = plans.firstWhere(
                    (p) => p.key == a.planKey,
                    orElse: () => ExercisePlan(
                        name: 'Unknown',
                        exerciseIds: const [],
                        createdAt: DateTime.now()),
                  );
                  
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Card(
                      elevation: 4,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16)),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  a.completed ? Icons.check_circle : Icons.schedule,
                                  color: a.completed ? Colors.green : null,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(plan.name, style: Theme.of(context).textTheme.titleMedium),
                                ),
                                if (a.completed)
                                  FilledButton.icon(
                                    onPressed: () async {
                                      await Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => WorkoutSummaryPage(
                                            date: _selectedDay,
                                            planKey: a.planKey,
                                          ),
                                        ),
                                      );
                                      setState(() {}); 
                                    },
                                    icon: const Icon(Icons.visibility),
                                    label: const Text('View'),
                                  )
                                else
                                  FilledButton.icon(
                                    onPressed: plan.exerciseIds.isEmpty
                                        ? null
                                        : () async {
                                            if (!mounted) return;
                                            await Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) => WorkoutSessionPage(
                                                  date: _selectedDay,
                                                  planKey: a.planKey,
                                                ),
                                              ),
                                            );
                                            setState(() {}); 
                                          },
                                    icon: const Icon(Icons.play_arrow),
                                    label: const Text('Start'),
                                  ),
                              ],
                            ),

                            const SizedBox(height: 12),
                            if (plan.exerciseIds.isEmpty)
                              const Text(
                                  'This workout has no exercises yet. Edit it in the Workouts tab.')
                            else
                              Wrap(
                                spacing: 8,
                                runSpacing: -8,
                                children: plan.exerciseIds
                                    .map((id) => Chip(label: Text(_parseNameFromStableId(id))))
                                    .toList(),
                              ),
                            const SizedBox(height: 8),
                            Row(
                              children:[
                                 
                              if (a.completed && (a.location != null && a.location!.trim().isNotEmpty))
                                Row( 
                                  children: [
                                    const Icon(Icons.location_on, size: 16),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Completed at: ${a.location!}',
                                      style: Theme.of(context).textTheme.bodyMedium,
                                      overflow: TextOverflow.ellipsis
                                    )
                                  ]
                                ),
                              const Spacer(),
                                TextButton(
                                onPressed: () => _openAssignmentSheet(_selectedDay),
                                child: const Text('Change assignment'),
                              ),
                              ]
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
                loading: () => const Padding(
                  padding: EdgeInsets.all(16),
                  child: LinearProgressIndicator(),
                ),
                error: (e, _) => Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('Error: $e'),
                ),
              ),
              
              const SizedBox(height: 8),

              Padding(
                padding: const EdgeInsets.all(12),
                child: Center(
                  child: Text(
                    'Tip: long press a day to assign a workout or rest day.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
            ],
          ),

          _WorkoutsTab(onPlanEdited: () {
            setState(() {});
          }),
        ],
      ),
    );
  }
}

sealed class _AssignAction {}
class _AssignSetPlan extends _AssignAction {
  final int planKey;
  _AssignSetPlan(this.planKey);
}
class _AssignRest extends _AssignAction {}
class _AssignClear extends _AssignAction {}

class _AssignmentSheet extends StatelessWidget {
  const _AssignmentSheet({required this.day, required this.plans});
  final DateTime day;
  final List<ExercisePlan> plans;

  @override
  Widget build(BuildContext context) {
    final dateLabel =
        '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Assign to $dateLabel',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.self_improvement),
              title: const Text('Rest day'),
              onTap: () => Navigator.pop(context, _AssignRest()),
            ),
            const Divider(height: 1),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: plans.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final p = plans[i];
                    return ListTile(
                      leading: const Icon(Icons.fitness_center),
                      title: Text(p.name),
                      subtitle: Text(
                        p.exerciseIds.isEmpty
                            ? 'No exercises yet'
                            : '${p.exerciseIds.length} exercise(s)',
                      ),
                      onTap: () => Navigator.pop(context, _AssignSetPlan(p.key as int)),
                    );
                  },
                ),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.clear),
              title: const Text('Clear assignment'),
              onTap: () => Navigator.pop(context, _AssignClear()),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkoutsTab extends ConsumerWidget {
  const _WorkoutsTab({required this.onPlanEdited});
  final VoidCallback onPlanEdited;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plansAsync = ref.watch(plansStreamProvider);

    return Scaffold(
      body: plansAsync.when(
        data: (plans) {
          if (plans.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('No workouts yet.'),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const PlanEditorPage()),
                        );
                        onPlanEdited();
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('Create a Workout'),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            itemCount: plans.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              final p = plans[i];
              return Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                child: ListTile(
                  leading: const Icon(Icons.fitness_center),
                  title: Text(p.name),
                  subtitle: Text(
                    p.exerciseIds.isEmpty
                        ? 'No exercises yet'
                        : '${p.exerciseIds.length} exercise(s)',
                  ),
                  trailing: PopupMenuButton<_WorkoutsMenu>(
                    onSelected: (choice) async {
                      switch (choice) {
                        case _WorkoutsMenu.edit:
                          await Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => PlanEditorPage(existing: p)),
                          );
                          onPlanEdited();
                          break;
                        case _WorkoutsMenu.delete:
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (_) => AlertDialog(
                              title: const Text('Delete?'),
                              content: Text('This will remove "${p.name}". Any days assigned to it will be cleared.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                                FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
                              ],
                            ),
                          );
                          if (confirm != true) return;

                          final planKey = p.key as int;
                          final cleared = await ref.read(assignmentRepoProvider).clearEverywhereForPlan(planKey);
                          await ref.read(planRepoProvider).delete(planKey);

                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Deleted "${p.name}" • cleared $cleared assignment(s).')),
                            );
                          }
                          onPlanEdited();
                          break;
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: _WorkoutsMenu.edit, child: Text('Edit')),
                      PopupMenuItem(value: _WorkoutsMenu.delete, child: Text('Delete')),
                    ],
                  ),

                ),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const PlanEditorPage()),
          );
          onPlanEdited();
        },
        icon: const Icon(Icons.add),
        label: const Text('New Workout'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }
}
