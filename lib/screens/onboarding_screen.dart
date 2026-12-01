import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/theme.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../widgets/product_layout.dart';

enum SetupStage {
  welcome,
  root,
  alarms,
  notifications,
  review,
  skipped,
  complete;

  static SetupStage parse(String? value) =>
      values.where((stage) => stage.name == value).firstOrNull ?? complete;

  bool get finished => this == skipped || this == complete;

  static SetupStage missing(SchedulerSnapshot snapshot) =>
      snapshot.root != 'authorized' ||
          snapshot.switchingCapability != 'supported'
      ? root
      : alarms;
}

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.start,
    required this.onFinished,
    this.persist = true,
  });

  final SetupStage start;
  final VoidCallback onFinished;
  final bool persist;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  late SetupStage _stage = widget.start;
  bool _busy = false;
  bool _returnedFromAlarms = false;
  String? _notice;
  bool? _sessionControls;
  bool? _scheduleResults;

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await work();
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice =
              'Couldn’t complete this step. Try again or set it up later.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(SetupStage next) async {
    if (widget.persist) {
      await ref.read(schedulerServiceProvider).call('saveSetupStage', {
        'stage': next.name,
      });
    }
  }

  Future<void> _move(SetupStage next) async {
    await _save(next);
    if (!mounted) return;
    if (next.finished) {
      widget.onFinished();
    } else {
      setState(() {
        _stage = next;
        _notice = null;
      });
    }
  }

  Future<void> _authorize(SchedulerSnapshot snapshot) async {
    final service = ref.read(schedulerServiceProvider);
    final notifier = ref.read(scheduleProvider.notifier);
    final alreadyAuthorized = snapshot.root == 'authorized';
    final response = alreadyAuthorized
        ? await service.call('diagnostic')
        : await notifier.update('requestRoot');
    if (!mounted) return;
    if (!alreadyAuthorized &&
        (response['operation'] as Map?)?['outcome'] == 'success') {
      // A successful root prompt proves authorization. Probe the actual transport
      // separately with the established non-mutating diagnostic.
      await service.call('diagnostic');
      if (!mounted) return;
    }
    await notifier.refresh(afterExternalChange: true);
    if (!mounted) return;
    final current = ref.read(scheduleProvider).valueOrNull;
    if (current?.root == 'authorized' &&
            current?.switchingCapability == 'unknown' ||
        (response['operation'] as Map?)?['outcome'] == 'failed') {
      setState(
        () => _notice =
            'Root access or switching capability could not be confirmed.',
      );
    }
  }

  Future<void> _setNotifications(SchedulerSnapshot snapshot) async {
    final service = ref.read(schedulerServiceProvider);
    final notifier = ref.read(scheduleProvider.notifier);
    final session = _sessionControls ?? snapshot.sessionControls;
    final results = _scheduleResults ?? snapshot.notifications;
    await notifier.update('configureNotifications', {
      'session': session,
      'results': results,
    });
    if (!mounted) return;
    // If Android kills the process while permission is open, resume at the
    // review step and show the actual access instead of requesting it again.
    await _save(SetupStage.review);
    if ((session || results) && !snapshot.notificationsAllowed) {
      try {
        await service.open('requestNotifications');
      } catch (_) {
        // Review reads availability and offers the system settings route.
      }
    }
    if (!mounted) return;
    await notifier.refresh(afterExternalChange: true);
    if (mounted) setState(() => _stage = SetupStage.review);
  }

  SetupStage get _previous => switch (_stage) {
    SetupStage.root => widget.persist ? SetupStage.welcome : SetupStage.skipped,
    SetupStage.alarms => SetupStage.root,
    SetupStage.notifications => SetupStage.alarms,
    _ => SetupStage.notifications,
  };

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(scheduleProvider);
    final snapshot = state.valueOrNull;
    final rootSupported =
        snapshot?.root == 'authorized' &&
        snapshot?.switchingCapability == 'supported';
    final ready = rootSupported && snapshot?.exact == true;
    final step = switch (_stage) {
      SetupStage.root => 1,
      SetupStage.alarms => 2,
      SetupStage.notifications => 3,
      _ => null,
    };
    final (icon, title, description) = switch (_stage) {
      SetupStage.root => (
        Icons.security_outlined,
        'Allow root access',
        'Root access lets the app turn airplane mode on and off at your scheduled times. Approve the request in your root manager.',
      ),
      SetupStage.alarms => (
        Icons.alarm_outlined,
        'Let schedules run on time',
        'Allow alarms and reminders so schedules can switch airplane mode even when the app is closed.',
      ),
      SetupStage.notifications => (
        Icons.notifications_outlined,
        'Choose your notifications',
        'Both are optional. Android notification access lets your selected updates appear in the notification shade.',
      ),
      SetupStage.review =>
        ready
            ? (
                Icons.check_circle_outline,
                'You’re ready to schedule',
                'Choose when airplane mode should turn on and off.',
              )
            : (
                Icons.checklist_outlined,
                'Finish setup anytime',
                'Automatic switching needs additional access. Explore the app and return to setup whenever you’re ready.',
              ),
      _ => (
        Icons.flight,
        'Welcome to Airplane Mode Scheduler',
        'Automatically turn airplane mode on and off at the times you choose. This version requires a rooted Android phone.',
      ),
    };
    final colors = Theme.of(context).colorScheme;
    final rootMessage = switch ((
      snapshot?.root,
      snapshot?.switchingCapability,
    )) {
      ('authorized', 'supported') =>
        'Root access and airplane-mode control verified.',
      ('authorized', 'unsupported') =>
        'Root access is granted, but automatic switching is unavailable on this device.',
      ('authorized', _) =>
        'Root access granted. Check airplane-mode control to continue.',
      ('unavailable', _) =>
        'Root access appears unavailable. You can still explore schedules.',
      ('denied', _) =>
        'Root access was denied. Automatic switching needs your approval.',
      _ => null,
    };
    return PopScope(
      canPop: _stage == SetupStage.welcome && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy && _stage != SetupStage.welcome) {
          _run(() => _move(_previous));
        }
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          toolbarHeight: _stage == SetupStage.welcome ? 0 : null,
          leading: _stage == SetupStage.welcome
              ? null
              : IconButton(
                  tooltip: 'Back',
                  onPressed: _busy ? null : () => _run(() => _move(_previous)),
                  icon: const Icon(Icons.arrow_back),
                ),
          title: step == null
              ? null
              : Text('Setup · $step of 3', style: AppTypography.action),
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Space.maxWidth),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  Space.section,
                  Space.panel,
                  Space.section,
                  Space.section,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(Corners.control),
                        ),
                        child: Icon(
                          icon,
                          color: colors.onPrimaryContainer,
                          size: 28,
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.section),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    const SizedBox(height: Space.row),
                    Text(
                      description,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    if (_stage == SetupStage.root && rootMessage != null) ...[
                      const SizedBox(height: Space.panel),
                      Text(
                        rootMessage,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (_stage == SetupStage.alarms &&
                        (snapshot?.exact == true || _returnedFromAlarms)) ...[
                      const SizedBox(height: Space.panel),
                      Text(
                        snapshot?.exact == true
                            ? 'Alarm access granted.'
                            : 'Alarm access is still off. Automatic scheduling needs this access.',
                      ),
                    ],
                    if (_stage == SetupStage.notifications &&
                        snapshot != null) ...[
                      const SizedBox(height: Space.panel),
                      Panel(
                        child: Column(
                          children: [
                            _preference(
                              'Session controls',
                              'Resume an interrupted schedule from the notification shade.',
                              _sessionControls ?? snapshot.sessionControls,
                              (value) =>
                                  setState(() => _sessionControls = value),
                            ),
                            const SizedBox(height: Space.row),
                            const Divider(),
                            const SizedBox(height: Space.row),
                            _preference(
                              'Schedule notifications',
                              'See the results of scheduled switching.',
                              _scheduleResults ?? snapshot.notifications,
                              (value) =>
                                  setState(() => _scheduleResults = value),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_stage == SetupStage.review && snapshot != null) ...[
                      const SizedBox(height: Space.panel),
                      Panel(
                        child: Column(
                          children: [
                            _status(
                              'Root and switching',
                              rootSupported ? 'Verified' : 'Needs setup',
                              rootSupported,
                            ),
                            const SizedBox(height: Space.row),
                            _status(
                              'Alarms & reminders',
                              snapshot.exact ? 'Allowed' : 'Needs access',
                              snapshot.exact,
                            ),
                            if (snapshot.sessionControls ||
                                snapshot.notifications) ...[
                              const SizedBox(height: Space.row),
                              _status(
                                'Optional notifications',
                                snapshot.notificationsAllowed &&
                                        (!snapshot.sessionControls ||
                                            snapshot
                                                .sessionNotificationsAllowed) &&
                                        (!snapshot.notifications ||
                                            snapshot
                                                .scheduleNotificationsAllowed)
                                    ? 'Allowed'
                                    : 'Check Android notification settings',
                                snapshot.notificationsAllowed &&
                                    (!snapshot.sessionControls ||
                                        snapshot.sessionNotificationsAllowed) &&
                                    (!snapshot.notifications ||
                                        snapshot.scheduleNotificationsAllowed),
                              ),
                              if (!snapshot.notificationsAllowed ||
                                  snapshot.sessionControls &&
                                      !snapshot.sessionNotificationsAllowed ||
                                  snapshot.notifications &&
                                      !snapshot.scheduleNotificationsAllowed)
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _run(
                                          () => ref
                                              .read(schedulerServiceProvider)
                                              .open('notificationSettings'),
                                        ),
                                  child: const Text(
                                    'Android notification settings',
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    if (snapshot == null && _stage != SetupStage.welcome) ...[
                      const SizedBox(height: Space.panel),
                      if (state.hasError)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => ref
                                    .read(scheduleProvider.notifier)
                                    .refresh(),
                          child: const Text('Retry access check'),
                        )
                      else
                        const Text('Checking access…'),
                    ],
                    if (_notice != null ||
                        _busy ||
                        _stage == SetupStage.root &&
                            snapshot?.transitionPending == true) ...[
                      const SizedBox(height: Space.panel),
                      Semantics(
                        liveRegion: true,
                        child: Text(_notice ?? 'Checking access…'),
                      ),
                    ],
                    const SizedBox(height: Space.section),
                    ..._actions(snapshot, rootSupported, ready),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _status(String title, String subtitle, bool ready) => AlignedRow(
    icon: ready ? Icons.check_circle_outline : Icons.info_outline,
    title: title,
    subtitle: subtitle,
  );

  Widget _preference(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
  ) => AlignedRow(
    icon: Icons.notifications_outlined,
    title: title,
    subtitle: subtitle,
    trailing: Semantics(
      label: title,
      child: Switch(value: value, onChanged: _busy ? null : onChanged),
    ),
  );

  List<Widget> _actions(
    SchedulerSnapshot? snapshot,
    bool rootSupported,
    bool ready,
  ) {
    final choices =
        snapshot != null &&
        ((_sessionControls ?? snapshot.sessionControls) ||
            (_scheduleResults ?? snapshot.notifications));
    Widget primary(String title, Future<void> Function()? action) =>
        FilledButton(
          onPressed: action == null || _busy ? null : () => _run(action),
          child: Text(title),
        );
    Widget secondary(String title, SetupStage next) => TextButton(
      onPressed: _busy ? null : () => _run(() => _move(next)),
      child: Text(title),
    );
    switch (_stage) {
      case SetupStage.welcome:
        return [
          primary('Get started', () => _move(SetupStage.root)),
          secondary('Explore the app', SetupStage.skipped),
        ];
      case SetupStage.root:
        return [
          if (rootSupported)
            primary(
              'Continue',
              () => _move(
                snapshot?.exact == true
                    ? SetupStage.notifications
                    : SetupStage.alarms,
              ),
            )
          else
            primary(
              snapshot?.root == 'authorized'
                  ? 'Check airplane-mode control'
                  : 'Allow root access',
              snapshot == null || snapshot.transitionPending
                  ? null
                  : () => _authorize(snapshot),
            ),
          secondary('Set up later', SetupStage.review),
        ];
      case SetupStage.alarms:
        return [
          primary(
            snapshot?.exact == true ? 'Continue' : 'Allow alarms & reminders',
            snapshot == null
                ? null
                : () async {
                    if (snapshot.exact) {
                      await _move(SetupStage.notifications);
                    } else {
                      await ref
                          .read(schedulerServiceProvider)
                          .open('exactAlarmSettings');
                      if (mounted) setState(() => _returnedFromAlarms = true);
                    }
                  },
          ),
          secondary('Set up later', SetupStage.review),
        ];
      case SetupStage.notifications:
        return [
          primary(
            'Enable selected notifications',
            snapshot == null || !choices
                ? null
                : () => _setNotifications(snapshot),
          ),
          secondary('Not now', SetupStage.review),
        ];
      case SetupStage.review:
        return [
          primary(
            ready ? 'Start scheduling' : 'Explore the app',
            () => _move(ready ? SetupStage.complete : SetupStage.skipped),
          ),
        ];
      case SetupStage.skipped:
      case SetupStage.complete:
        return const [];
    }
  }
}
