import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/theme.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../widgets/product_layout.dart';

enum SetupStage {
  pending,
  skipped,
  complete;

  static SetupStage parse(String? value) => switch (value) {
    'welcome' || 'root' || 'alarms' || 'notifications' || 'review' => pending,
    'skipped' => skipped,
    _ => complete,
  };

  bool get finished => this != pending;
}

enum _Request { root, alarms, notifications, refresh, finish }

enum _RootStatus {
  checking('Checking…', 'Confirming access and switching capability.'),
  required(
    'Required',
    'Approve access in your root manager to allow switching.',
  ),
  granted('Granted', 'Airplane-mode control is available.'),
  denied('Denied', 'Allow access in your root manager, then retry.'),
  unavailable('Unavailable', 'The app couldn’t find a root provider.'),
  unverified(
    'Could not verify',
    'Check current access and airplane-mode control.',
  ),
  unsupported('Granted', 'Airplane-mode control is unavailable on this phone.');

  const _RootStatus(this.label, this.description);
  final String label;
  final String description;
}

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onFinished,
    this.persist = true,
  });

  final VoidCallback onFinished;
  final bool persist;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  _Request? _request;
  bool _alarmRequested = false;
  bool _notificationsExpanded = false;
  bool _rootCheckFailed = false;
  String? _notice;

  Future<void> _run(
    _Request request,
    Future<void> Function() action,
    String error,
  ) async {
    if (_request != null) return;
    setState(() {
      _request = request;
      _notice = null;
      if (request == _Request.root) _rootCheckFailed = false;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          if (request == _Request.root) _rootCheckFailed = true;
          _notice = error;
        });
      }
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  Future<void> _authorize(SchedulerSnapshot snapshot) async {
    final service = ref.read(schedulerServiceProvider);
    final notifier = ref.read(scheduleProvider.notifier);
    if (snapshot.root != 'authorized') {
      final response = await notifier.update('requestRoot');
      if (!mounted) return;
      if ((response['operation'] as Map?)?['outcome'] != 'success') {
        if (ref.read(scheduleProvider).valueOrNull?.root != 'denied') {
          setState(() => _rootCheckFailed = true);
        }
        return;
      }
    }
    await service.call('diagnostic');
    if (mounted) await notifier.refresh(afterExternalChange: true);
  }

  Future<void> _openAlarms() async {
    await ref.read(schedulerServiceProvider).open('exactAlarmSettings');
    if (mounted) setState(() => _alarmRequested = true);
  }

  Future<void> _setNotification(
    SchedulerSnapshot snapshot, {
    bool? session,
    bool? results,
  }) async {
    final service = ref.read(schedulerServiceProvider);
    final notifier = ref.read(scheduleProvider.notifier);
    final response = await notifier.update('configureNotifications', {
      'session': session ?? snapshot.sessionControls,
      'results': results ?? snapshot.notifications,
    });
    if (!mounted) return;
    final updated = SchedulerSnapshot(response);
    final firstChoice = !snapshot.sessionControls && !snapshot.notifications;
    if (firstChoice &&
        (session == true || results == true) &&
        !updated.notificationsAllowed) {
      await service.open('requestSetupNotifications');
      if (mounted) await notifier.refresh(afterExternalChange: true);
    }
  }

  Future<void> _finish(bool ready) async {
    if (widget.persist) {
      await ref.read(schedulerServiceProvider).call('saveSetupStage', {
        'stage': ready ? 'complete' : 'skipped',
      });
    }
    if (mounted) widget.onFinished();
  }

  _RootStatus _rootStatus(SchedulerSnapshot? snapshot) {
    if (snapshot == null) {
      return _rootCheckFailed ? _RootStatus.unverified : _RootStatus.checking;
    }
    if (_request == _Request.root) return _RootStatus.checking;
    return switch ((snapshot.root, snapshot.switchingCapability)) {
      ('authorized', 'supported') => _RootStatus.granted,
      ('authorized', 'unsupported') => _RootStatus.unsupported,
      ('authorized', _) => _RootStatus.unverified,
      ('denied', _) => _RootStatus.denied,
      _ when _rootCheckFailed => _RootStatus.unverified,
      ('unavailable', _) => _RootStatus.unavailable,
      _ => _RootStatus.required,
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(scheduleProvider);
    final snapshot = state.valueOrNull;
    final root = _rootStatus(snapshot);
    final alarms = snapshot?.exact == true;
    final ready = root == _RootStatus.granted && alarms;
    final (primaryLabel, primary) = _primary(
      snapshot,
      root,
      alarms,
      state.hasError,
    );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: widget.persist ? 0 : Space.touch,
        automaticallyImplyLeading: !widget.persist,
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                Space.section,
                Space.panel,
                Space.section,
                Space.section,
              ),
              children: [
                Row(
                  children: [
                    if (widget.persist) ...[
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(Corners.control),
                        ),
                        child: Icon(
                          Icons.flight,
                          color: colors.onPrimaryContainer,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: Space.row),
                    ],
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          widget.persist ? 'Set up scheduling' : 'Finish setup',
                          style: AppTypography.status,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.row),
                if (widget.persist)
                  const Text('Choose when airplane mode turns on and off.'),
                if (widget.persist || root != _RootStatus.granted)
                  Padding(
                    padding: EdgeInsets.only(
                      top: widget.persist ? Space.xs : 0,
                    ),
                    child: Text(
                      'Automatic switching requires a rooted Android phone.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SectionTitle('Essential access'),
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _Capability(
                        key: const ValueKey('root-capability'),
                        title: 'Root access',
                        icon: Icons.security_outlined,
                        status: snapshot == null && state.hasError
                            ? 'Could not check'
                            : root.label,
                        description: snapshot == null && state.hasError
                            ? 'Retry to check access on this phone.'
                            : root.description,
                        granted: root == _RootStatus.granted,
                      ),
                      const Divider(
                        indent: Space.panel,
                        endIndent: Space.panel,
                      ),
                      _Capability(
                        key: const ValueKey('alarms-capability'),
                        title: 'Alarms & reminders',
                        icon: Icons.alarm_outlined,
                        status: switch (snapshot) {
                          null when state.hasError => 'Could not check',
                          null => 'Checking…',
                          _ when _request == _Request.alarms =>
                            'Opening Android Settings…',
                          _ when alarms => 'Allowed',
                          _ when _alarmRequested => 'Not allowed',
                          _ => 'Required',
                        },
                        description: alarms
                            ? 'Scheduled changes can run on time.'
                            : 'Allows scheduled changes to run on time.',
                        granted: alarms,
                      ),
                    ],
                  ),
                ),
                if (widget.persist) ...[
                  const SectionTitle('Notifications · Optional'),
                  _notifications(snapshot),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: Space.row),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _notice!,
                      style: TextStyle(color: colors.error),
                    ),
                  ),
                ],
                const SizedBox(height: Space.section),
                if (ready) ...[
                  Semantics(
                    liveRegion: true,
                    child: AlignedRow(
                      icon: Icons.check_circle_outline,
                      iconColor: Signal.active.ink(theme.brightness),
                      title: 'Ready to schedule',
                    ),
                  ),
                  const SizedBox(height: Space.row),
                ],
                FilledButton(
                  onPressed: _request == null ? primary : null,
                  child: Text(primaryLabel),
                ),
                if (!ready && widget.persist)
                  TextButton(
                    onPressed: _request == null
                        ? () => _run(
                            _Request.finish,
                            () => _finish(false),
                            'Couldn’t save your setup choice. Try again.',
                          )
                        : null,
                    child: const Text('Explore the app'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  (String, VoidCallback?) _primary(
    SchedulerSnapshot? snapshot,
    _RootStatus root,
    bool alarms,
    bool failed,
  ) {
    if (_request == _Request.root) return ('Checking root access…', null);
    if (_request == _Request.alarms) return ('Opening Android Settings…', null);
    if (snapshot == null) {
      if (!failed) return ('Checking setup…', null);
      return (
        'Retry setup check',
        () => _run(
          _Request.refresh,
          () => ref.read(scheduleProvider.notifier).refresh(),
          'Couldn’t check access. Try again.',
        ),
      );
    }
    if (snapshot.transitionPending && root != _RootStatus.granted) {
      return ('Checking setup…', null);
    }
    if (root == _RootStatus.granted) {
      if (alarms) {
        return (
          'Open schedules',
          () => _run(
            _Request.finish,
            () => _finish(true),
            'Couldn’t save your setup choice. Try again.',
          ),
        );
      }
      return (
        'Allow alarms & reminders',
        () => _run(
          _Request.alarms,
          _openAlarms,
          'Couldn’t open Alarms & reminders. Look for it under Special app access in Android Settings.',
        ),
      );
    }
    final label = switch (root) {
      _RootStatus.denied => 'Retry root access',
      _RootStatus.unavailable => 'Check for root access',
      _RootStatus.unverified || _RootStatus.unsupported =>
        snapshot.root == 'authorized'
            ? 'Check airplane-mode control'
            : 'Retry root access',
      _ => 'Allow root access',
    };
    return (
      label,
      () => _run(
        _Request.root,
        () => _authorize(snapshot),
        'Couldn’t check root access. Try again.',
      ),
    );
  }

  Widget _notifications(SchedulerSnapshot? snapshot) {
    final selected =
        (snapshot?.sessionControls == true ? 1 : 0) +
        (snapshot?.notifications == true ? 1 : 0);
    final blockedChannels =
        snapshot != null &&
        snapshot.notificationsAllowed &&
        (snapshot.sessionControls && !snapshot.sessionNotificationsAllowed ||
            snapshot.notifications && !snapshot.scheduleNotificationsAllowed);
    final accessBlocked =
        selected > 0 && snapshot?.notificationsAllowed == false;
    final summary = switch ((selected, accessBlocked, blockedChannels)) {
      (0, _, _) => 'Choose interruption controls or switching updates.',
      (1, true, _) => '1 selected · Android access off',
      (2, true, _) => '2 selected · Android access off',
      (1, _, true) => '1 selected · Channel blocked',
      (2, _, true) => '2 selected · Channel blocked',
      (1, _, _) => '1 feature on',
      _ => '2 features on',
    };
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AlignedRow(
            icon: Icons.notifications_outlined,
            title: 'Notification preferences',
            subtitle: summary,
            trailing: Icon(
              _notificationsExpanded ? Icons.expand_less : Icons.expand_more,
            ),
            expanded: _notificationsExpanded,
            padding: const EdgeInsets.all(Space.panel),
            onTap: () => setState(
              () => _notificationsExpanded = !_notificationsExpanded,
            ),
          ),
          if (_notificationsExpanded) ...[
            const Divider(indent: Space.panel, endIndent: Space.panel),
            if (snapshot == null)
              const Padding(
                padding: EdgeInsets.all(Space.panel),
                child: Text('Preferences appear after the setup check.'),
              )
            else ...[
              _notificationOption(
                'Session controls',
                'Resume interrupted schedules from the notification shade.',
                Icons.pause_circle_outline,
                snapshot.sessionControls,
                snapshot.notificationsAllowed &&
                    !snapshot.sessionNotificationsAllowed,
                (value) => _setNotification(snapshot, session: value),
              ),
              _notificationOption(
                'Schedule notifications',
                'Receive updates when scheduled switching occurs.',
                Icons.event_available_outlined,
                snapshot.notifications,
                snapshot.notificationsAllowed &&
                    !snapshot.scheduleNotificationsAllowed,
                (value) => _setNotification(snapshot, results: value),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.panel,
                  0,
                  Space.panel,
                  Space.sm,
                ),
                child: Text(
                  snapshot.notificationsAllowed
                      ? 'Android notification access is available.'
                      : 'Android notification access is off.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (accessBlocked || blockedChannels)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.panel),
                  child: TextButton(
                    style: inlineActionStyle,
                    onPressed: _request == null
                        ? () => _run(
                            _Request.notifications,
                            () => ref
                                .read(schedulerServiceProvider)
                                .open('notificationSettings'),
                            'Couldn’t open Android notification settings.',
                          )
                        : null,
                    child: const Text('Android notification settings'),
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _notificationOption(
    String title,
    String description,
    IconData icon,
    bool value,
    bool blocked,
    Future<void> Function(bool) change,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(
      Space.panel,
      Space.row,
      Space.panel,
      Space.row,
    ),
    child: Row(
      children: [
        Expanded(
          child: AlignedRow(
            icon: icon,
            title: title,
            subtitle: blocked
                ? '$description Android channel blocked.'
                : description,
          ),
        ),
        const SizedBox(width: Space.sm),
        Semantics(
          label: title,
          child: Switch(
            value: value,
            onChanged: _request == null
                ? (next) => _run(
                    _Request.notifications,
                    () => change(next),
                    'Couldn’t update notifications. Check Android notification settings.',
                  )
                : null,
          ),
        ),
      ],
    ),
  );
}

class _Capability extends StatelessWidget {
  const _Capability({
    super.key,
    required this.title,
    required this.icon,
    required this.status,
    required this.description,
    required this.granted,
  });

  final String title;
  final IconData icon;
  final String status;
  final String description;
  final bool granted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 46 + 3 * MediaQuery.textScalerOf(context).scale(14),
      ),
      child: Semantics(
        liveRegion: true,
        child: AlignedRow(
          icon: granted ? Icons.check_circle_outline : icon,
          iconColor: granted ? Signal.active.ink(theme.brightness) : null,
          title: title,
          padding: const EdgeInsets.symmetric(
            horizontal: Space.panel,
            vertical: Space.row,
          ),
          details: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: status.endsWith('…') ? '$status ' : '$status. ',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: description),
                ],
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
