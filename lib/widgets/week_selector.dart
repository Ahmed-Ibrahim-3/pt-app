import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class WeekSelector extends StatelessWidget {
  const WeekSelector({
    super.key,
    required this.selected,
    required this.onSelected,
    this.onDayLongPress,
  });

  final DateTime selected;
  final ValueChanged<DateTime> onSelected;
  final ValueChanged<DateTime>? onDayLongPress;

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final monday = DateUtils.addDaysToDate(selected, 1 - selected.weekday);
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous week',
              onPressed: () =>
                  onSelected(DateUtils.addDaysToDate(selected, -7)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                selected == today
                    ? 'Today, ${DateFormat('d MMM yyyy').format(selected)}'
                    : DateFormat('EEEE, d MMM yyyy').format(selected),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (selected != today)
              TextButton(
                onPressed: () => onSelected(DateUtils.dateOnly(DateTime.now())),
                child: const Text('Today'),
              ),
            IconButton(
              tooltip: 'Next week',
              onPressed: () => onSelected(DateUtils.addDaysToDate(selected, 7)),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Row(
          children: List.generate(7, (offset) {
            final day = DateUtils.addDaysToDate(monday, offset);
            final active = day == selected;
            final isToday = day == today;
            return Expanded(
              child: Semantics(
                selected: active,
                button: true,
                label:
                    '${isToday ? "Today, " : ""}${DateFormat.yMMMMEEEEd().format(day)}',
                child: Material(
                  color: active ? colors.primaryContainer : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: isToday
                        ? BorderSide(color: colors.primary)
                        : BorderSide.none,
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onSelected(day),
                    onLongPress: onDayLongPress == null
                        ? null
                        : () => onDayLongPress!(day),
                    child: ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          children: [
                            Text(
                              DateFormat.E().format(day),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                            Text(
                              '${day.day}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}
