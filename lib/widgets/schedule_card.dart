import 'package:flutter/material.dart';

import '../design/theme.dart';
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
    final foreground = needsAttention
        ? colors.error
        : status == ScheduleStatus.active
        ? (paused ? Signal.pause : Signal.active).ink(theme.brightness)
        : colors.onSurfaceVariant;
    const indent = Space.iconLane + Space.row;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AlignedRow(
            icon: overnight ? Icons.bedtime_outlined : Icons.schedule_outlined,
            iconColor: colors.primary,
            title: schedule.name,
            subtitle: _recurrence(context),
            trailing: Semantics(
              label: 'Enable ${schedule.name}',
              child: Switch(value: schedule.isEnabled, onChanged: onToggle),
            ),
          ),
          const SizedBox(height: Space.sm),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: indent),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  label: '${start.format(context)} – ${end.format(context)}',
                  excludeSemantics: true,
                  child: Wrap(
                    spacing: Space.sm,
                    children: [
                      _Clock(start.format(context)),
                      _Clock('– ${end.format(context)}'),
                    ],
                  ),
                ),
                if (overnight)
                  Text(
                    'Ends next day',
                    style: AppTypography.meta.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (schedule.description case final description?
                    when description.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.xs),
                    child: Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.meta.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: AppTypography.meta.copyWith(color: foreground),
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
                        PopupMenuItem(
                          value: 'edit',
                          child: Text('Edit schedule'),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete schedule'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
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
      ScheduleStatus.active => paused ? 'Temporarily paused' : 'Active window',
      ScheduleStatus.armed => 'Upcoming',
      ScheduleStatus.inactive => 'Disabled',
      ScheduleStatus.pending => 'Alarm access needed',
      ScheduleStatus.failed => 'Needs attention',
      ScheduleStatus.unsupported => 'Setup needed',
    };

class _Clock extends StatelessWidget {
  const _Clock(this.value);
  final String value;
  @override
  Widget build(BuildContext context) {
    final local = MaterialLocalizations.of(context);
    for (final period in [
      local.anteMeridiemAbbreviation,
      local.postMeridiemAbbreviation,
    ]) {
      final at = value.indexOf(period);
      if (period.isNotEmpty && at >= 0) {
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(text: value.substring(0, at)),
              TextSpan(text: period, style: AppTypography.meta),
              TextSpan(text: value.substring(at + period.length)),
            ],
          ),
          style: AppTypography.time,
        );
      }
    }
    return Text(value, style: AppTypography.time);
  }
}
