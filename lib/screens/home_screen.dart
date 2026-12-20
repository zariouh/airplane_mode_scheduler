import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/theme.dart';
import '../widgets/airplane_mode_pill.dart';
import '../widgets/session_deadline.dart';
import '../models/schedule_model.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../utils/format_transition.dart';
import '../widgets/bottom_nav_bar.dart';
import '../widgets/empty_state.dart';
import '../widgets/product_layout.dart';
import '../widgets/preset_row.dart';
import '../widgets/schedule_card.dart';
import '../widgets/system_airplane_settings.dart';
import '../widgets/temporary_schedule_dialog.dart';
import 'add_schedule_screen.dart';
import 'settings_screen.dart';
import 'onboarding_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tab = 0;
  final _home = ScrollController(keepScrollOffset: false);
  final _created = GlobalKey();
  String? _createdId;

  @override
  void dispose() {
    _home.dispose();
    super.dispose();
  }

  // Newly created schedules sort first. On compact screens the status and
  // Quick session panels can push even that first card beyond the lazy cache.
  void _revealCreated(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tab != 0 || _createdId != id || !_home.hasClients) {
        return;
      }
      final target = _created.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target, alignment: .25);
        return;
      }
      final position = _home.position;
      if (position.extentAfter > 0 && position.viewportDimension > 0) {
        _home.jumpTo(
          (position.pixels + position.viewportDimension).clamp(
            0.0,
            position.maxScrollExtent,
          ),
        );
        _revealCreated(id);
      }
    });
  }

  bool _busy = false;
  bool _setupOpen = false;

  bool _noticeRequested = false;

  Future<void> _showDetectionChange() async {
    final result = await ref
        .read(schedulerServiceProvider)
        .call('detectionNotice');
    if (!mounted || result['show'] != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        duration: Duration(seconds: 8),
        content: Text(
          'Background detection has changed\nAndroid now reports airplane mode changes to Go Airplane. Detection may take longer.',
        ),
      ),
    );
  }

  void _refresh() {
    unawaited(ref.read(scheduleProvider.notifier).refresh());
  }

  Future<void> _openSetup() async {
    if (_setupOpen) return;
    _setupOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (route) => OnboardingScreen(
            onFinished: (_) async => Navigator.of(route).pop(),
          ),
        ),
      );
    } finally {
      _setupOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(scheduleProvider);
    if (!_noticeRequested &&
        snapshot.valueOrNull?.detectionChangeNotice == true) {
      _noticeRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_showDetectionChange());
      });
    }
    return Scaffold(
      appBar: _tab == 0 ? AppBar(title: const Text('Schedules')) : null,
      body: switch (_tab) {
        1 => const SettingsScreen(),
        _ => snapshot.when(
          data: _schedules,
          loading: () => const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(semanticsLabel: 'Loading schedules'),
                SizedBox(height: Space.row),
                Text('Checking schedules…'),
              ],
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
        onAdd: _busy || !snapshot.hasValue ? null : () => _edit(),
        onTap: (index) => setState(() => _tab = index),
      ),
    );
  }

  Widget _schedules(SchedulerSnapshot snapshot) {
    final next = snapshot.nextOn;
    final isPaused = snapshot.manualUntil != null;
    final needsRecoveryHelp =
        snapshot.restorationFailed ||
        snapshot.overrideReason == 'recovery' ||
        snapshot.commandPhase == 'uncertain' ||
        snapshot.commandPhase == 'stalled';
    final setupHelp = needsRecoveryHelp || snapshot.transitionPending
        ? null
        : switch (snapshot.airplaneControlAccess) {
            AirplaneControlAccess.ready =>
              snapshot.exact ? null : 'Allow alarms to run schedules on time.',
            AirplaneControlAccess.required =>
              'Allow root access to switch automatically.',
            AirplaneControlAccess.denied =>
              'Restore root access to switch automatically.',
            AirplaneControlAccess.unavailable
                when snapshot.method != SwitchingMethod.root =>
              'Check ${snapshot.method.label} in Permissions.',
            AirplaneControlAccess.unavailable =>
              'Choose a switching method in Permissions.',
            AirplaneControlAccess.unsupported =>
              'Airplane-mode control is unavailable.',
            AirplaneControlAccess.unverified =>
              'Confirm airplane-mode control to finish setup.',
            AirplaneControlAccess.pending => null,
          };
    return PageList(
      controller: _home,
      children: [
        _status(snapshot),
        if (snapshot.detectionUnavailable) ...[
          const SizedBox(height: Space.row),
          const Panel(
            child: AlignedRow(
              icon: Icons.info_outline,
              title: 'Background detection unavailable',
              subtitle:
                  'Go Airplane can’t detect changes in the background. Check your session here.',
            ),
          ),
        ],
        if (snapshot.restorationFailed) ...[
          const SizedBox(height: Space.row),
          _recovery(snapshot),
        ] else if (needsRecoveryHelp) ...[
          const SizedBox(height: Space.sm),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _openSystemSettings,
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text(systemAirplaneSettingsLabel),
            ),
          ),
        ],
        if (setupHelp != null) ...[
          const SizedBox(height: Space.row),
          Panel(
            onTap: _openSetup,
            child: AlignedRow(
              icon: Icons.info_outline,
              title: 'Finish setup',
              subtitle: setupHelp,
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
        if (snapshot.quickEnd == null) ...[
          const SizedBox(height: Space.row),
          Panel(
            onTap: _busy || needsRecoveryHelp || snapshot.transitionPending
                ? null
                : () => _temporary(TemporaryAction.start),
            child: const AlignedRow(
              icon: Icons.timer_outlined,
              title: 'Quick session',
              subtitle: 'Turn on for a set duration',
              trailing: Icon(Icons.chevron_right),
              centerTrailing: true,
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
            key: schedule.id == _createdId ? _created : ValueKey(schedule.id),
            schedule: schedule,
            status: snapshot.statusOf(schedule.id),
            paused: isPaused,
            onToggle: _busy
                ? null
                : (enabled) =>
                      unawaited(_change('setEnabled', schedule.id, enabled)),
            onEdit: _busy ? null : () => unawaited(_edit(schedule)),
            onDelete: _busy ? null : () => unawaited(_delete(schedule)),
            onSkip:
                _busy ||
                    !schedule.isEnabled ||
                    snapshot.upcomingOccurrences[schedule.id] == null
                ? null
                : () => _temporary(
                    TemporaryAction.skip,
                    schedule: schedule,
                    occurrence: snapshot.upcomingOccurrences[schedule.id],
                  ),
            onDelay:
                _busy ||
                    !schedule.isEnabled ||
                    snapshot.upcomingOccurrences[schedule.id] == null
                ? null
                : () => _temporary(
                    TemporaryAction.delay,
                    schedule: schedule,
                    occurrence: snapshot.upcomingOccurrences[schedule.id],
                  ),
            exceptions: snapshot.occurrenceExceptions[schedule.id] ?? const [],
            onUndo: _busy
                ? null
                : (change) => _temporary(
                    TemporaryAction.undo,
                    schedule: schedule,
                    occurrence: change,
                  ),
          ),
          const SizedBox(height: Space.sm),
        ],
        if (snapshot.schedules.isEmpty) ...[
          const SizedBox(height: Space.row),
          FilledButton.icon(
            onPressed: _busy ? null : () => _edit(),
            icon: const Icon(Icons.add),
            label: const Text('Create a schedule'),
          ),
        ],
        const SizedBox(height: Space.panel),
        const Divider(),
        const SectionTitle('Presets', compact: true),
        for (final preset in SchedulePreset.values)
          PresetRow(
            preset: preset,
            saved: snapshot.savedPreset(preset),
            onTap: _busy
                ? null
                : () => unawaited(
                    _openPreset(preset, snapshot.savedPreset(preset)),
                  ),
          ),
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
    final recoveryPause =
        until != null && snapshot.overrideReason == 'recovery';
    final tint = snapshot.transitionPending && !error
        ? Signal.pending.ink(theme.brightness)
        : recoveryPause && !error
        ? Signal.pause.ink(theme.brightness)
        : colors.primary;
    final background = error || until != null
        ? colors.surfaceContainerLow
        : snapshot.transitionPending
        ? Color.alphaBlend(
            tint.withValues(alpha: .09),
            colors.surfaceContainerLow,
          )
        : colors.primaryContainer;
    final end = snapshot.nextOff;
    final handlesOff =
        snapshot.restorationOwned || snapshot.scheduledOffAt != null;
    final upcomingOff =
        !snapshot.scheduleWantsOn &&
            !snapshot.keepOn &&
            snapshot.essentialAccessReady
        ? snapshot.nextSessionEnd
        : null;
    final scheduledOff = snapshot.scheduledOffAt ?? upcomingOff;
    final state = switch (phase) {
      'stalled' => 'Switching needs attention',
      'uncertain' => 'Switching could not be confirmed',
      'settling' when snapshot.transitionPending => 'Checking airplane mode…',
      'running' when snapshot.autoResumePending => 'Resuming…',
      'running' when snapshot.commandTarget == true =>
        'Turning airplane mode on…',
      'running' => 'Turning airplane mode off…',
      _ when snapshot.transitionPending => 'Checking permissions…',
      _ when snapshot.restorationFailed => null,
      _ when recoveryPause => 'Scheduling paused for recovery',
      _ when until != null && observed == true && scheduledOff != null =>
        'Automatic turn-on paused',
      _
          when until != null &&
              (snapshot.overrideReason == 'manual_on' ||
                  snapshot.overrideReason == 'manual_off') =>
        'You paused scheduling',
      _ when until != null => 'Session paused',
      _ when snapshot.statuses.containsValue('failed') =>
        'A schedule needs attention',
      _ when observed == null => null,
      _
          when snapshot.quickEnd != null &&
              snapshot.restorationOwned &&
              observed == true =>
        'Quick session active',
      _
          when snapshot.scheduleWantsOn &&
              snapshot.restorationOwned &&
              observed == true =>
        'Scheduled session active',
      _ when snapshot.scheduleWantsOn => 'Schedule window active',
      _ when observed == true && upcomingOff != null =>
        'Next scheduled turn-off ${formatTransition(context, upcomingOff, relative: true)}.',
      _ when observed == true => 'You control when it turns off',
      _ when snapshot.nextOn != null && snapshot.essentialAccessReady =>
        'Ready for the next session',
      _ => null,
    };
    return Semantics(
      liveRegion: true,
      child: Panel(
        color: background,
        child: AlignedRow(
          icon: switch (observed) {
            true => Icons.airplanemode_active,
            false => Icons.airplanemode_inactive,
            null => Icons.flight_outlined,
          },
          title: 'Airplane mode',
          titlePill: AirplaneModePill(observed: observed),
          titleStyle: AppTypography.status.copyWith(color: colors.onSurface),
          iconColor: tint,
          subtitle: state,
          details: [
            if (until != null && !error && !snapshot.transitionPending)
              ..._pauseDetails(snapshot, until, scheduledOff)
            else if (until == null &&
                snapshot.scheduleWantsOn &&
                end != null) ...[
              if (handlesOff &&
                  !error &&
                  !snapshot.transitionPending &&
                  observed == true)
                SessionDeadline(end)
              else
                Text(
                  'Scheduled window ends ${formatTransition(context, end, relative: true)}.',
                ),
              if (!handlesOff && observed == true)
                const Text('You control when airplane mode turns off.'),
            ] else if (until == null && snapshot.scheduleWantsOn && end == null)
              const Text('These schedules have no shared end time.'),
            if (snapshot.quickEnd case final quickEnd?) ...[
              if (end != quickEnd || until != null)
                Text(
                  'Quick session ends ${formatTransition(context, quickEnd, relative: true)}.',
                ),
              Wrap(
                spacing: Space.sm,
                children: [
                  TextButton(
                    onPressed:
                        _busy ||
                            error ||
                            recoveryPause ||
                            snapshot.transitionPending
                        ? null
                        : () => _temporary(
                            TemporaryAction.extend,
                            maxExtension: snapshot.maxQuickExtension,
                          ),
                    child: const Text('Extend session'),
                  ),
                  TextButton(
                    onPressed: _busy || snapshot.transitionPending
                        ? null
                        : () => _temporary(TemporaryAction.end),
                    child: const Text('End session'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _temporary(
    TemporaryAction action, {
    Schedule? schedule,
    ScheduledOccurrence? occurrence,
    int? maxExtension,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        useSafeArea: false,
        builder: (context) => TemporaryScheduleDialog(
          action: action,
          scheduleId: schedule?.id,
          scheduleName: schedule?.name,
          occurrence: occurrence,
          maxExtension: maxExtension,
          preview: (arguments) => ref
              .read(schedulerServiceProvider)
              .call('temporaryPreview', arguments),
          apply: (arguments) => ref
              .read(scheduleProvider.notifier)
              .update('temporaryApply', arguments),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Widget> _pauseDetails(
    SchedulerSnapshot snapshot,
    DateTime until,
    DateTime? scheduledOff,
  ) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final recovering = snapshot.overrideReason == 'recovery';
    final end = snapshot.nextOff;
    final now = DateTime.now();
    // Native Resume still checks alarms and the live setting before requesting ON.
    final resumesWindow =
        !recovering &&
        snapshot.scheduleWantsOn &&
        snapshot.observed == false &&
        snapshot.commandPhase == null &&
        snapshot.root == 'authorized' &&
        snapshot.exact &&
        end != null &&
        end.isAfter(now) &&
        until.isAfter(now) &&
        (snapshot.statuses.containsValue('active') ||
            snapshot.quickEnd != null && snapshot.restorationOwned) &&
        snapshot.statuses.values.every(
          (status) =>
              status == 'active' || status == 'armed' || status == 'inactive',
        );
    final time = TimeOfDay.fromDateTime(until).format(context);
    final automatic = snapshot.autoResumePolicy;
    final earliest = snapshot.autoResumeAt;
    final smart = automatic == InterruptionPolicy.smart;
    final autoStatus = earliest != null && earliest.isAfter(now)
        ? '${smart ? 'Smart Resume available after' : 'Auto-resume no earlier than'} ${formatTransition(context, earliest, relative: true)}.'
        : !smart
        ? 'Waiting to resume. Android may delay the check.'
        : snapshot.autoResumeWait == 'android_opportunity' &&
              snapshot.smartResumeFollowUpEffective !=
                  SmartResumeFollowUp.onDemand
        ? 'Smart Resume is waiting. Android may delay the check.'
        : 'Waiting for your phone to lock with the screen off.';
    return [
      Wrap(
        spacing: Space.sm,
        runSpacing: Space.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Until $time', style: AppTypography.pauseDeadline),
          Text(
            formatDay(context, until),
            style: AppTypography.meta.copyWith(color: muted),
          ),
        ],
      ),
      if (!recovering && snapshot.observed == true && scheduledOff != null)
        SessionDeadline(scheduledOff),
      if (automatic != null) ...[
        const SizedBox(height: Space.xs),
        Text(autoStatus, style: AppTypography.body.copyWith(color: muted)),
      ],
      if (resumesWindow && automatic == null) ...[
        const SizedBox(height: Space.xs),
        Text(
          snapshot.stayPaused
              ? 'Auto-resume is off for this session.'
              : snapshot.autoResumeLimitReached
              ? 'Auto-resume limit reached. You can still resume manually.'
              : 'Resuming now turns airplane mode back on.',
          style: AppTypography.body.copyWith(color: muted),
        ),
      ],
      Wrap(
        spacing: Space.row,
        children: [
          TextButton(
            style: inlineActionStyle,
            onPressed: _busy ? null : () => _control('resumeAutomation'),
            child: const Text('Resume now'),
          ),
          if (automatic != null)
            TextButton(
              style: inlineActionStyle,
              onPressed: _busy
                  ? null
                  : () => _control('stayPaused', {
                      'session': snapshot.pauseSession,
                      'pause': snapshot.pauseToken,
                    }),
              child: const Text('Stay paused'),
            ),
        ],
      ),
    ];
  }

  Widget _recovery(SchedulerSnapshot snapshot) {
    final colors = Theme.of(context).colorScheme;
    return Panel(
      color: colors.errorContainer,
      child: AlignedRow(
        icon: Icons.warning_amber,
        title: 'Airplane mode needs attention',
        foreground: colors.onErrorContainer,
        subtitle: snapshot.transitionPending
            ? 'Use Android Settings to turn airplane mode off.'
            : 'Try turning it off again, or use Android Settings.',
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
                onPressed: _openSystemSettings,
                child: const Text(systemAirplaneSettingsLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openSystemSettings() =>
      openSystemAirplaneSettings(context, ref.read(schedulerServiceProvider));

  Future<void> _control(String method, [Map<String, Object?>? args]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(scheduleProvider.notifier)
          .update(method, args);
      if (!mounted) return;
      final operation = result['operation'] as Map?;
      final message = switch ((method, operation?['outcome'])) {
        ('stayPaused', _) => 'Automatic resumption cancelled.',
        ('recoverConnectivity', _) when operation?['pending'] == true =>
          'Turning airplane mode off…',
        ('recoverConnectivity', 'success') =>
          'Checking that airplane mode is off.',
        ('recoverConnectivity', _) =>
          'Couldn’t confirm airplane mode off. Try Android Settings.',
        ('resumeAutomation', _) when result['transitionPending'] == true =>
          'Switching airplane mode…',
        ('resumeAutomation', _) when result['manualUntil'] != null =>
          'Scheduling is still paused.',
        ('resumeAutomation', _)
            when result['outcome'] != 'success' ||
                result['restorationFailed'] == true ||
                result['commandPhase'] == 'uncertain' ||
                result['commandPhase'] == 'stalled' =>
          'Pause ended. Scheduling needs attention.',
        _ => 'Automatic scheduling resumed.',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (mounted) {
        final message = switch (method) {
          'stayPaused' =>
            'Couldn’t update this pause. Check the current session.',
          'resumeAutomation' => 'Couldn’t resume scheduling. Try again.',
          _ => 'Couldn’t start recovery. Try Android Settings.',
        };
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPreset(SchedulePreset preset, Schedule? saved) async {
    if (_busy) return;
    if (saved?.isEnabled == true) {
      await _edit(saved);
      return;
    }

    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => PresetPreview(preset: preset, saved: saved),
      );
      if (!mounted || confirmed != true) return;
      if (saved == null) {
        await _updateSchedule('enablePreset', {'presetId': preset.id});
      } else {
        await _updateSchedule('setEnabled', {'id': saved.id, 'enabled': true});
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
      if (mounted && savedId != null) {
        if (schedule == null) {
          if (_home.hasClients) _home.jumpTo(0);
          setState(() {
            _tab = 0;
            _createdId = savedId;
          });
          _revealCreated(savedId);
        }
        _showStatus(savedId);
      }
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
            style: destructiveButtonStyle(
              Theme.of(context).colorScheme,
              filled: true,
            ),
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
      await _updateSchedule(method, {'id': id, 'enabled': enabled});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updateSchedule(
    String method,
    Map<String, Object?> arguments,
  ) async {
    try {
      final result = await ref
          .read(scheduleProvider.notifier)
          .update(method, arguments);
      if (mounted) {
        if (method == 'deleteSchedule') {
          final message = result['outcome'] == 'success'
              ? 'Schedule deleted.'
              : 'Schedule deleted. Check the status of remaining schedules.';
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        } else {
          _showStatus(
            (result['savedId'] as String?) ?? arguments['id'] as String,
          );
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
