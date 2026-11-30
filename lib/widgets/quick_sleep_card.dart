import 'package:flutter/material.dart';

import '../design/theme.dart';
import '../models/schedule_model.dart';
import '../utils/format_transition.dart';
import 'product_layout.dart';

class QuickSleepCard extends StatelessWidget {
  const QuickSleepCard({super.key, required this.onTap, required this.saved});

  final VoidCallback? onTap;
  final Schedule? saved;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final schedule = saved;
    return Material(
      color: Colors.transparent,
      child: AlignedRow(
        icon: Icons.nights_stay_outlined,
        onTap: onTap,
        titleStyle: AppTypography.body,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.panel,
          vertical: Space.xs,
        ),
        title: 'Quick Sleep',
        subtitle: switch (schedule?.isEnabled) {
          true => 'Edit saved schedule',
          false => 'Enable saved schedule',
          null => 'Preview bedtime schedule',
        },
        iconColor: colors.onSurfaceVariant,
        trailing: const Icon(Icons.chevron_right, size: Space.iconLane),
      ),
    );
  }
}

class QuickSleepPreview extends StatelessWidget {
  const QuickSleepPreview({super.key, this.saved});

  final Schedule? saved;

  @override
  Widget build(BuildContext context) {
    const preset = QuickSleepPreset.defaultPreset;
    final start = saved?.enableTime ?? preset.bedtime;
    final end = saved?.disableTime ?? preset.wakeTime;
    final days = saved?.daysOfWeek ?? preset.daysOfWeek;
    final overnight =
        end.hour * 60 + end.minute < start.hour * 60 + start.minute;
    final enabledAction = saved != null;
    final from = TimeOfDay(
      hour: start.hour,
      minute: start.minute,
    ).format(context);
    final to = TimeOfDay(hour: end.hour, minute: end.minute).format(context);
    return AlertDialog(
      scrollable: true,
      title: Text(enabledAction ? 'Enable Quick Sleep?' : 'Add Quick Sleep?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$from – $to', style: AppTypography.time),
          const SizedBox(height: Space.xs),
          Text(formatRecurrence(context, days)),
          if (overnight) const Text('Ends next day'),
          const SizedBox(height: Space.row),
          const Text(
            'Airplane mode may turn on right away if the current time is within this schedule.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(enabledAction ? 'Enable schedule' : 'Add schedule'),
        ),
      ],
    );
  }
}
