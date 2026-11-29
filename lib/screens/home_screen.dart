import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/theme.dart';
import '../widgets/session_deadline.dart';
import '../models/schedule_model.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../utils/format_transition.dart';
import '../widgets/bottom_nav_bar.dart';
import '../widgets/empty_state.dart';
import '../widgets/product_layout.dart';
import '../widgets/quick_sleep_card.dart';
import '../widgets/schedule_card.dart';
import 'add_schedule_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final AppLifecycleListener _lifecycle;
  int _tab = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    unawaited(ref.read(scheduleProvider.notifier).refresh());
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(scheduleProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(['Schedules', 'History', 'Settings'][_tab]),
        actions: [
          if (_tab == 0)
            IconButton(
              tooltip: 'Refresh schedules',
              onPressed: _busy ? null : _refresh,
              icon: const Icon(Icons.refresh_outlined),
            ),
          if (_tab == 0)
            IconButton(
              tooltip: 'Add schedule',
              onPressed: _busy ? null : () => _edit(),
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                foregroundColor: Theme.of(context).colorScheme.primary,
              ),
              icon: const Icon(Icons.add),
            ),
          const SizedBox(width: Space.sm),
        ],
      ),
      body: switch (_tab) {
        1 => const HistoryScreen(),
        2 => const SettingsScreen(),
        _ => snapshot.when(
          data: _schedules,
          loading: () => const Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Loading schedules',
            ),
          ),
          error: (error, _) => PageList(
            children: [
              EmptyState(
                icon: Icons.error_outline,
                title: 'Schedules couldn’t load',
                message: 'Try loading your saved schedules again.',
                action: TextButton(
                  onPressed: _refresh,
                  child: const Text('Try again'),
                ),
              ),
            ],
          ),
        ),
      },
      bottomNavigationBar: BottomNavBar(
        currentIndex: _tab,
        onTap: (index) => setState(() => _tab = index),
      ),
    );
  }

  Widget _schedules(SchedulerSnapshot snapshot) {
    final next = snapshot.nextOn;
    final isPaused = snapshot.manualUntil != null;
    final savedSleep = snapshot.schedules.any(
      (schedule) =>
          schedule.id == 'quick-sleep' ||
          (schedule.name == 'Quick Sleep Mode' &&
              RegExp(r'^\d+$').hasMatch(schedule.id) &&
              schedule.description ==
                  'Automatically enable airplane mode at bedtime and disable at wake time'),
    );
    return PageList(
      children: [
        _status(snapshot),
        if (snapshot.restorationFailed) ...[
          const SizedBox(height: Space.row),
          _recovery(snapshot),
        ] else if (snapshot.transitionPending ||
            snapshot.commandPhase == 'uncertain') ...[
          const SizedBox(height: Space.sm),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _busy
                  ? null
                  : () => _control('airplaneSettings', open: true),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Open Android Settings'),
            ),
          ),
        ],
        if ((!snapshot.exact || snapshot.root != 'authorized') &&
            !snapshot.restorationFailed &&
            !snapshot.transitionPending) ...[
          const SizedBox(height: Space.row),
          Panel(
            onTap: () => setState(() => _tab = 2),
            child: AlignedRow(
              icon: Icons.info_outline,
              title: 'Finish setup',
              subtitle: switch (snapshot.root) {
                'unavailable' => 'Automatic switching needs a rooted phone.',
                'authorized' => 'Allow alarms to run schedules on time.',
                _ => 'Allow root access to switch automatically.',
              },
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
        ],
        if (next != null) ...[
          const SizedBox(height: Space.row),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.panel,
              vertical: Space.xs,
            ),
            child: AlignedRow(
              icon: Icons.event_outlined,
              title: 'Next scheduled session',
              subtitle: formatSession(context, next, snapshot.nextSessionEnd),
            ),
          ),
        ],
        const SectionTitle('Your schedules'),
        if (snapshot.schedules.isEmpty)
          const EmptyState(
            icon: Icons.event_available_outlined,
            title: 'No schedules yet',
            message: 'Choose when airplane mode turns on and off.',
          ),
        for (final schedule in snapshot.schedules) ...[
          ScheduleCard(
            key: ValueKey(schedule.id),
            schedule: schedule,
            status: snapshot.statusOf(schedule.id),
            paused: isPaused,
            onToggle: _busy
                ? null
                : (enabled) =>
                      unawaited(_change('setEnabled', schedule.id, enabled)),
            onEdit: _busy ? null : () => unawaited(_edit(schedule)),
            onDelete: _busy ? null : () => unawaited(_delete(schedule)),
          ),
          const SizedBox(height: Space.sm),
        ],
        const SizedBox(height: Space.panel),
        QuickSleepCard(
          saved: savedSleep,
          onTap: _busy ? null : () => unawaited(_change('quickSleep')),
        ),
        if (snapshot.schedules.isEmpty) ...[
          const SizedBox(height: Space.row),
          FilledButton.icon(
            onPressed: _busy ? null : () => _edit(),
            icon: const Icon(Icons.add),
            label: const Text('Create a schedule'),
          ),
        ],
      ],
    );
  }

  Widget _status(SchedulerSnapshot snapshot) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final observed = snapshot.observed;
    final until = snapshot.manualUntil;
    final phase = snapshot.commandPhase;
    final error =
        snapshot.restorationFailed ||
        phase == 'uncertain' ||
        phase == 'stalled';
    final tint = until != null && !error
        ? Signal.pause.ink(theme.brightness)
        : snapshot.transitionPending
        ? Signal.pending.ink(theme.brightness)
        : colors.primary;
    final background = until != null || snapshot.transitionPending
        ? Color.alphaBlend(
            tint.withValues(alpha: .09),
            colors.surfaceContainerLow,
          )
        : colors.primaryContainer;
    final end = snapshot.nextOff;
    final state = switch (phase) {
      'stalled' => 'Switching needs attention',
      'uncertain' => 'Switching could not be confirmed',
      'settling' when snapshot.transitionPending => 'Checking airplane mode…',
      'running' when snapshot.commandTarget == true =>
        'Turning airplane mode on…',
      'running' => 'Turning airplane mode off…',
      _ when snapshot.transitionPending => 'Checking permissions…',
      _ when snapshot.restorationFailed => null,
      _ when until != null && snapshot.overrideReason == 'recovery' =>
        'Scheduling paused for recovery',
      _
          when until != null &&
              (snapshot.overrideReason == 'manual_on' ||
                  snapshot.overrideReason == 'manual_off') =>
        'You paused scheduling',
      _ when until != null => 'Scheduling paused',
      _ when snapshot.statuses.containsValue('failed') =>
        'A schedule needs attention',
      _
          when snapshot.scheduleWantsOn &&
              snapshot.restorationOwned &&
              observed == true =>
        'Scheduled session in progress',
      _ when snapshot.scheduleWantsOn => 'Scheduled window in progress',
      _
          when snapshot.nextOn != null &&
              snapshot.root == 'authorized' &&
              snapshot.exact =>
        'Ready for the next session',
      _ => null,
    };
    return Semantics(
      liveRegion: true,
      child: Panel(
        color: background,
        child: AlignedRow(
          icon: observed == true
              ? Icons.airplanemode_active
              : Icons.airplanemode_inactive,
          title: switch (observed) {
            true => 'Airplane mode is on',
            false => 'Airplane mode is off',
            null => 'Airplane mode status unknown',
          },
          titleStyle: AppTypography.status.copyWith(color: colors.onSurface),
          iconColor: tint,
          subtitle: state,
          details: [
            if (until != null) ...[
              Text(
                'Resumes at ${TimeOfDay.fromDateTime(until).format(context)} · ${formatDay(context, until)}',
              ),
              if (snapshot.scheduleWantsOn &&
                  observed == false &&
                  !snapshot.restorationFailed) ...[
                const SizedBox(height: Space.xs),
                const Text('Resuming now may turn it back on.'),
              ],
              const SizedBox(height: Space.sm),
              FilledButton(
                onPressed: _busy || snapshot.transitionPending
                    ? null
                    : () => _control('resumeAutomation'),
                child: const Text(
                  'Resume automation',
                  textAlign: TextAlign.center,
                ),
              ),
              if (snapshot.restorationOwned &&
                  end != null &&
                  !snapshot.restorationFailed) ...[
                const SizedBox(height: Space.sm),
                Text(
                  observed == false
                      ? 'If it’s on at the end, the app will try to turn it off.'
                      : 'The app will try to turn airplane mode off at the scheduled end.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ] else if (snapshot.scheduleWantsOn && end != null) ...[
              if (snapshot.restorationOwned &&
                  !error &&
                  !snapshot.transitionPending &&
                  observed == true)
                SessionDeadline(end)
              else
                Text(
                  'Scheduled window ends ${formatTransition(context, end, relative: true)}.',
                ),
              if (!snapshot.restorationOwned && observed == true)
                const Text('Airplane mode will stay on until you turn it off.'),
            ] else if (snapshot.scheduleWantsOn && end == null)
              const Text('These schedules have no shared end time.'),
          ],
        ),
      ),
    );
  }

  Widget _recovery(SchedulerSnapshot snapshot) {
    final colors = Theme.of(context).colorScheme;
    return Panel(
      color: colors.errorContainer,
      child: AlignedRow(
        icon: Icons.warning_amber,
        title: 'Airplane mode needs attention',
        foreground: colors.onErrorContainer,
        subtitle: 'Try turning it off again, or use Android Settings.',
        details: [
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.xs,
            children: [
              FilledButton(
                onPressed: _busy || snapshot.transitionPending
                    ? null
                    : () => _control('recoverConnectivity'),
                child: const Text('Restore connectivity'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: colors.onErrorContainer,
                ),
                onPressed: _busy
                    ? null
                    : () => _control('airplaneSettings', open: true),
                child: const Text('Open Android Settings'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _control(String method, {bool open = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (open) {
        await ref.read(schedulerServiceProvider).open(method);
        return;
      }
      final result = await ref.read(scheduleProvider.notifier).update(method);
      if (!mounted) return;
      final operation = result['operation'] as Map?;
      final message = switch ((method, operation?['outcome'])) {
        ('recoverConnectivity', _) when operation?['pending'] == true =>
          'Turning airplane mode off…',
        ('recoverConnectivity', 'success') =>
          'Checking that airplane mode is off.',
        ('recoverConnectivity', _) =>
          'Couldn’t confirm airplane mode off. Try Android Settings.',
        _ => 'Automatic scheduling resumed.',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t complete this action. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([Schedule? schedule]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final savedId = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (_) => AddScheduleScreen(schedule: schedule),
        ),
      );
      if (mounted && savedId != null) _showStatus(savedId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Schedule schedule) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Delete schedule?'),
        content: Text('“${schedule.name}” will be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && !_busy) {
      await _change('deleteSchedule', schedule.id);
    }
  }

  Future<void> _change(String method, [String? id, bool? enabled]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await ref.read(scheduleProvider.notifier).update(method, {
        'id': id,
        'enabled': enabled,
      });
      if (mounted) {
        if (method == 'deleteSchedule') {
          final message = result['outcome'] == 'success'
              ? 'Schedule deleted.'
              : 'Schedule deleted. Check the status of remaining schedules.';
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        } else {
          _showStatus((result['savedId'] as String?) ?? id!);
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t update your schedules. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showStatus(String id) {
    final snapshot = ref.read(scheduleProvider).valueOrNull;
    final status = snapshot?.statusOf(id);
    final message = switch (status) {
      ScheduleStatus.active || ScheduleStatus.armed => 'Schedule ready.',
      ScheduleStatus.inactive => 'Schedule saved and disabled.',
      ScheduleStatus.unsupported =>
        'Schedule saved. Finish setup to switch automatically.',
      ScheduleStatus.pending => 'Schedule saved. Allow alarms in Settings.',
      _ =>
        snapshot?.operationReason ??
            'Schedule saved. Alarm registration or execution needs attention.',
    };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
