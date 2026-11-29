import 'package:flutter/material.dart';

import '../models/schedule_model.dart';
import '../services/scheduler_service.dart';
import '../utils/format_transition.dart';
import 'product_layout.dart';

class ScheduleCard extends StatelessWidget {
  const ScheduleCard({
    super.key,
    required this.schedule,
    required this.status,
    required this.paused,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final Schedule schedule;
  final ScheduleStatus status;
  final bool paused;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final start = TimeOfDay(
      hour: schedule.enableTime.hour,
      minute: schedule.enableTime.minute,
    );
    final end = TimeOfDay(
      hour: schedule.disableTime.hour,
      minute: schedule.disableTime.minute,
    );
    final overnight =
        end.hour * 60 + end.minute < start.hour * 60 + start.minute;
    final label = scheduleLabel(status, paused: paused);
    final needsAttention = switch (status) {
      ScheduleStatus.failed ||
      ScheduleStatus.pending ||
      ScheduleStatus.unsupported => true,
      _ => false,
    };
    final foreground = needsAttention ? colors.error : colors.onSurfaceVariant;

    return Panel(
      child: AlignedRow(
        icon: overnight ? Icons.bedtime_outlined : Icons.schedule_outlined,
        title: schedule.name,
        subtitle:
            '${start.format(context)} – ${end.format(context)}${overnight ? ' next day' : ''}',
        details: [
          Text(_recurrence(context), style: theme.textTheme.bodySmall),
          const SizedBox(height: Space.xs),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(color: foreground),
          ),
          if (schedule.description case final description?
              when description.trim().isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            Text(
              description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
        trailing: Column(
          children: [
            Semantics(
              label: 'Enable ${schedule.name}',
              child: SizedBox(
                height: Space.touch,
                child: Switch(value: schedule.isEnabled, onChanged: onToggle),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Options for ${schedule.name}',
              enabled: onEdit != null,
              onSelected: (choice) {
                if (choice == 'edit') {
                  onEdit?.call();
                } else {
                  onDelete?.call();
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit schedule')),
                PopupMenuItem(value: 'delete', child: Text('Delete schedule')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _recurrence(BuildContext context) {
    final days = schedule.daysOfWeek;
    if (days.every((day) => day)) return 'Every day';
    if (days.take(5).every((day) => day) && days.skip(5).every((day) => !day)) {
      return 'Weekdays';
    }
    if (days.take(5).every((day) => !day) && days.skip(5).every((day) => day)) {
      return 'Weekends';
    }
    return [
      for (final (index, selected) in days.indexed)
        if (selected) weekday(context, index),
    ].join(', ');
  }
}

String scheduleLabel(ScheduleStatus status, {bool paused = false}) =>
    switch (status) {
      ScheduleStatus.active => paused ? 'Temporarily paused' : 'Active now',
      ScheduleStatus.armed => 'Upcoming',
      ScheduleStatus.inactive => 'Disabled',
      ScheduleStatus.pending => 'Alarm access needed',
      ScheduleStatus.failed => 'Needs attention',
      ScheduleStatus.unsupported => 'Setup needed',
    };
