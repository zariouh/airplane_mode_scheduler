import 'package:flutter/material.dart';

import '../design/theme.dart';
import '../design/glyph.dart';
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
    this.onSkip,
    this.onDelay,
    this.exceptions = const [],
    this.onUndo,
  });

  final Schedule schedule;
  final ScheduleStatus status;
  final bool paused;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onSkip;
  final VoidCallback? onDelay;
  final List<ScheduledOccurrence> exceptions;
  final ValueChanged<ScheduledOccurrence>? onUndo;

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
        ? (paused
              ? colors.onSurfaceVariant
              : Signal.active.ink(theme.brightness))
        : colors.onSurfaceVariant;
    return Panel(
      onTap: onEdit,
      padding: const EdgeInsets.fromLTRB(13, 8, 0, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(schedule.name, style: AppTypography.title)),
              Semantics(
                label: 'Enable ${schedule.name}',
                child: Switch(value: schedule.isEnabled, onChanged: onToggle),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Glyph.ellipsisVertical, size: 20),
                tooltip: 'Options for ${schedule.name}',
                enabled: onEdit != null,
                clipBehavior: Clip.antiAlias,
                onSelected: (choice) {
                  switch (choice) {
                    case 'skip':
                      onSkip?.call();
                    case 'delay':
                      onDelay?.call();
                    case 'edit':
                      onEdit?.call();
                    case 'delete':
                      onDelete?.call();
                  }
                },
                itemBuilder: (context) => [
                  if (onSkip != null)
                    const _ScheduleMenuItem(
                      'skip',
                      'Skip next session',
                      Icons.event_busy_outlined,
                    ),
                  if (onDelay != null)
                    const _ScheduleMenuItem(
                      'delay',
                      'Delay next start',
                      Icons.update,
                    ),
                  if (onSkip != null || onDelay != null)
                    const PopupMenuDivider(),
                  const _ScheduleMenuItem(
                    'edit',
                    'Edit schedule',
                    Icons.edit_outlined,
                  ),
                  const _ScheduleMenuItem(
                    'delete',
                    'Delete schedule',
                    Icons.delete_outline,
                    destructive: true,
                  ),
                ],
              ),
            ],
          ),

          Padding(
            padding: const EdgeInsets.only(right: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  label:
                      '${start.format(context)} – ${end.format(context)}${overnight ? ", next day" : ""}',
                  excludeSemantics: true,
                  child: Wrap(
                    spacing: 5,
                    children: [
                      _Clock(start.format(context)),
                      _Clock('– ${end.format(context)}'),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  formatRecurrence(context, schedule.daysOfWeek),
                  style: AppTypography.body.copyWith(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (status != ScheduleStatus.armed)
                  Text(
                    label,
                    style: AppTypography.meta.copyWith(color: foreground),
                  ),
                for (final change in exceptions)
                  Row(
                    children: [
                      Icon(
                        change.skipped
                            ? Icons.event_busy_outlined
                            : Icons.update,
                        size: Space.panel,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: Space.sm),
                      Expanded(
                        child: Text(
                          change.skipped
                              ? 'Next session skipped · ${formatDay(context, change.start, relative: false)}'
                              : 'Delayed · ${formatSession(context, change.adjusted ?? change.start, change.end)}',
                          style: AppTypography.meta.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: onUndo == null
                            ? null
                            : () => onUndo!(change),
                        child: const Text('Undo'),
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
}

class _ScheduleMenuItem extends PopupMenuItem<String> {
  const _ScheduleMenuItem(
    String value,
    this.label,
    this.icon, {
    this.destructive = false,
  }) : super(value: value, height: Space.touch, child: null);

  final String label;
  final IconData icon;
  final bool destructive;

  @override
  PopupMenuItemState<String, _ScheduleMenuItem> createState() =>
      _ScheduleMenuItemState();
}

class _ScheduleMenuItemState
    extends PopupMenuItemState<String, _ScheduleMenuItem> {
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = widget.destructive ? colors.error : colors.onSurface;
    return MergeSemantics(
      child: buildSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
          child: TonalInkWell(
            radius: Corners.tile,
            color: widget.destructive ? colors.error : colors.primary,
            onTap: handleTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: widget.height),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.row,
                  vertical: Space.sm,
                ),
                child: Row(
                  children: [
                    Icon(widget.icon, color: ink, size: Space.panel),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Text(
                        widget.label,
                        style: AppTypography.body.copyWith(color: ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String scheduleLabel(ScheduleStatus status, {bool paused = false}) =>
    switch (status) {
      ScheduleStatus.active => paused ? 'Paused' : 'Active now',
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
