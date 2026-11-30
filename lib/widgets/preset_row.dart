import 'package:flutter/material.dart';

import '../design/theme.dart';
import '../models/schedule_model.dart';
import '../utils/format_transition.dart';
import 'product_layout.dart';

class PresetRow extends StatelessWidget {
  const PresetRow({
    super.key,
    required this.preset,
    required this.onTap,
    required this.saved,
  });

  final SchedulePreset preset;
  final VoidCallback? onTap;
  final Schedule? saved;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final window = _PresetWindow(preset, saved);
    return Material(
      color: Colors.transparent,
      child: AlignedRow(
        icon: switch (preset) {
          SchedulePreset.quickSleep => Icons.nights_stay_outlined,
          SchedulePreset.eveningWindDown => Icons.wb_twilight_outlined,
        },
        onTap: onTap,
        titleStyle: AppTypography.body,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.panel,
          vertical: Space.xs,
        ),
        title: preset.label,
        subtitle:
            '${window.times(context)}${window.overnight ? ' next day' : ''}',
        details: [
          if (saved case final schedule?)
            Text(
              schedule.isEnabled
                  ? 'Edit saved schedule'
                  : 'Enable saved schedule',
              style: AppTypography.meta.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
        ],
        iconColor: colors.onSurfaceVariant,
        trailing: const Icon(Icons.chevron_right, size: Space.iconLane),
      ),
    );
  }
}

class PresetPreview extends StatelessWidget {
  const PresetPreview({super.key, required this.preset, this.saved});

  final SchedulePreset preset;

  final Schedule? saved;

  @override
  Widget build(BuildContext context) {
    final window = _PresetWindow(preset, saved);
    final enabling = saved != null;
    final narrow = MediaQuery.sizeOf(context).width < 360;
    return AlertDialog(
      insetPadding: narrow
          ? const EdgeInsets.symmetric(
              horizontal: Space.panel,
              vertical: Space.section,
            )
          : null,
      titlePadding: narrow
          ? const EdgeInsets.fromLTRB(
              Space.panel,
              Space.section,
              Space.panel,
              0,
            )
          : null,
      contentPadding: narrow
          ? const EdgeInsets.fromLTRB(
              Space.panel,
              Space.row,
              Space.panel,
              Space.panel,
            )
          : null,
      scrollable: true,
      title: Text('${enabling ? 'Enable' : 'Add'} ${preset.label}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(window.times(context), style: AppTypography.time),
          const SizedBox(height: Space.xs),
          Text(formatRecurrence(context, window.days)),
          if (window.overnight) const Text('Ends next day'),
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
          child: Text(enabling ? 'Enable schedule' : 'Add schedule'),
        ),
      ],
    );
  }
}

class _PresetWindow {
  _PresetWindow(SchedulePreset preset, Schedule? saved)
    : start = saved?.enableTime ?? preset.start,
      end = saved?.disableTime ?? preset.end,
      days =
          saved?.daysOfWeek ?? const [true, true, true, true, true, true, true];

  final TimeOfDayInfo start, end;
  final List<bool> days;

  bool get overnight =>
      end.hour * 60 + end.minute < start.hour * 60 + start.minute;

  String times(BuildContext context) {
    final from = TimeOfDay(
      hour: start.hour,
      minute: start.minute,
    ).format(context);
    final to = TimeOfDay(hour: end.hour, minute: end.minute).format(context);
    return '$from – $to';
  }
}
