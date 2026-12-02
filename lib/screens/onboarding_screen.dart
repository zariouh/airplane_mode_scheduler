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

enum _Access { required, pending, granted, retry }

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
  late final AppLifecycleListener _lifecycle;
  _Request? _request;
  bool _alarmSettingsOpen = false;
  bool _alarmSettingsFailed = false;
  bool _rootCheckFailed = false;
  String? _notice;

  bool get _busy => _request != null || _alarmSettingsOpen;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_alarmSettingsOpen) setState(() => _alarmSettingsOpen = false);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _run(
    _Request request,
    Future<void> Function() action, {
    String? error,
  }) async {
    if (_busy) return;
    setState(() {
      _request = request;
      _notice = null;
      if (request == _Request.root) _rootCheckFailed = false;
      if (request == _Request.alarms) _alarmSettingsFailed = false;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          if (request == _Request.root) _rootCheckFailed = true;
          if (request == _Request.alarms) {
            _alarmSettingsOpen = false;
            _alarmSettingsFailed = true;
          }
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
        setState(() => _rootCheckFailed = true);
        return;
      }
    }
    await service.call('diagnostic');
    if (mounted) await notifier.refresh(afterExternalChange: true);
  }

  Future<void> _openAlarms() async {
    // The settings intent completes as soon as Android accepts it. Keep the
    // permission actions guarded until the app resumes from the system screen.
    _alarmSettingsOpen = true;
    await ref.read(schedulerServiceProvider).open('exactAlarmSettings');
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

  (_Access, String) _rootAccess(SchedulerSnapshot? snapshot, bool failed) {
    if (_request == _Request.root) {
      return (_Access.pending, 'Checking root access…');
    }
    if (snapshot == null) return _snapshotStatus(failed);
    return switch ((snapshot.root, snapshot.switchingCapability)) {
      ('authorized', 'supported') => (_Access.granted, 'Access granted'),
      _ when snapshot.transitionPending => (
        _Access.pending,
        'Airplane mode is switching…',
      ),
      ('authorized', 'unsupported') => (
        _Access.retry,
        'Root access is granted. Airplane-mode control is unavailable.',
      ),
      ('authorized', _) => (
        _Access.retry,
        'Root access is granted. Airplane-mode control could not be confirmed.',
      ),
      ('denied', _) => (
        _Access.retry,
        'Access denied. Approve access in your root manager, then retry.',
      ),
      ('unavailable', _) => (
        _Access.retry,
        'Root unavailable. Automatic switching needs a rooted phone.',
      ),
      _ when _rootCheckFailed => (
        _Access.retry,
        'Couldn’t verify root access. Try again.',
      ),
      _ => (_Access.required, 'Allow automatic airplane-mode switching.'),
    };
  }

  (_Access, String) _alarmAccess(SchedulerSnapshot? snapshot, bool failed) {
    if (snapshot?.exact == true) return (_Access.granted, 'Access granted');
    if (_alarmSettingsOpen || _request == _Request.alarms) {
      return (_Access.pending, 'Waiting for Android Settings…');
    }
    if (snapshot == null) return _snapshotStatus(failed);
    if (_alarmSettingsFailed) {
      return (
        _Access.retry,
        'Couldn’t open Android Settings. Look under Special app access.',
      );
    }
    return (_Access.required, 'Allow schedules to run on time.');
  }

  (_Access, String) _snapshotStatus(bool failed) =>
      failed && _request != _Request.refresh
      ? (_Access.retry, 'Couldn’t check access. Tap to retry.')
      : (_Access.pending, 'Checking access…');

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(scheduleProvider);
    final snapshot = state.valueOrNull;
    final root = _rootAccess(snapshot, state.hasError);
    final alarms = _alarmAccess(snapshot, state.hasError);
    final ready = root.$1 == _Access.granted && alarms.$1 == _Access.granted;
    final theme = Theme.of(context);

    final finish = _busy
        ? null
        : () => _run(
            _Request.finish,
            () => _finish(ready),
            error: 'Couldn’t save your setup choice. Try again.',
          );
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
                _welcome(theme),
                const SizedBox(height: Space.panel),
                const _SetupHeading('Essential access'),
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _Capability(
                        key: const ValueKey('root-capability'),
                        title: 'Root access',
                        icon: Icons.security_outlined,
                        access: root.$1,
                        description: root.$2,
                        onTap: _accessAction(
                          root.$1,
                          snapshot == null
                              ? _refresh
                              : () => _run(
                                  _Request.root,
                                  () => _authorize(snapshot),
                                ),
                        ),
                      ),
                      const _SetupDivider(),
                      _Capability(
                        key: const ValueKey('alarms-capability'),
                        title: 'Alarms & reminders',
                        icon: Icons.alarm_outlined,
                        access: alarms.$1,
                        description: alarms.$2,
                        onTap: _accessAction(
                          alarms.$1,
                          snapshot == null
                              ? _refresh
                              : () => _run(_Request.alarms, _openAlarms),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.persist) ...[
                  const SizedBox(height: Space.section),
                  const _SetupHeading('Notifications', optional: true),
                  _notifications(snapshot),
                ],
                if (_notice case final notice?) ...[
                  const SizedBox(height: Space.row),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      notice,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
                const SizedBox(height: Space.section),
                if (ready)
                  FilledButton(
                    onPressed: finish,
                    child: const Text('Open schedules'),
                  )
                else
                  FilledButton.tonal(
                    onPressed: finish,
                    child: const Text('Explore the app'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  VoidCallback? _accessAction(_Access access, VoidCallback action) =>
      !_busy && (access == _Access.required || access == _Access.retry)
      ? action
      : null;

  void _refresh() => _run(
    _Request.refresh,
    () => ref.read(scheduleProvider.notifier).refresh(),
  );

  Widget _welcome(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: Space.row,
        runSpacing: Space.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (widget.persist)
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(Corners.control),
              ),
              child: Icon(
                Icons.flight,
                color: theme.colorScheme.onPrimaryContainer,
                size: 26,
              ),
            ),
          Semantics(
            header: true,
            child: Text(
              widget.persist ? 'Go Airplane' : 'Finish setup',
              style: AppTypography.status,
            ),
          ),
        ],
      ),
      if (widget.persist) ...[
        const SizedBox(height: Space.row),
        const Text(
          'Automatically switch airplane mode on and off at the times you choose.',
        ),
        const SizedBox(height: Space.xs),
        Text(
          'Requires a rooted Android phone.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ],
  );

  Widget _notifications(SchedulerSnapshot? snapshot) {
    final session = snapshot?.sessionControls ?? false;
    final results = snapshot?.notifications ?? false;
    final blocked = snapshot != null && (session || results)
        ? _notificationProblem(snapshot)
        : null;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _NotificationOption(
            title: 'Session controls',
            icon: Icons.pause_circle_outline,
            description: 'Resume interrupted schedules from notifications.',
            value: session,
            onChanged: snapshot == null || _busy
                ? null
                : (value) => _changeNotification(snapshot, session: value),
          ),
          const _SetupDivider(),
          _NotificationOption(
            title: 'Schedule notifications',
            icon: Icons.event_available_outlined,
            description: 'Receive scheduled switching updates.',
            value: results,
            onChanged: snapshot == null || _busy
                ? null
                : (value) => _changeNotification(snapshot, results: value),
          ),
          if (blocked case (final heading, final description)) ...[
            const _SetupDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.panel,
                Space.row,
                Space.panel,
                0,
              ),
              child: Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      heading,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: Space.xs),
                    Text(
                      description,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    TextButton(
                      style: inlineActionStyle,
                      onPressed: _busy
                          ? null
                          : () => _run(
                              _Request.notifications,
                              () => ref
                                  .read(schedulerServiceProvider)
                                  .open('notificationSettings'),
                              error: 'Couldn’t open notification settings.',
                            ),
                      child: const Text('Open notification settings'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  (String, String)? _notificationProblem(SchedulerSnapshot snapshot) {
    if (!snapshot.notificationsAllowed) {
      return (
        'Notifications are blocked',
        'Allow notifications in Android Settings to use your selections.',
      );
    }
    final sessionBlocked =
        snapshot.sessionControls && !snapshot.sessionNotificationsAllowed;
    final resultsBlocked =
        snapshot.notifications && !snapshot.scheduleNotificationsAllowed;
    return switch ((sessionBlocked, resultsBlocked)) {
      (true, true) => (
        'Notification channels are blocked',
        'Allow both selected channels in Android Settings.',
      ),
      (true, false) => (
        'Session controls are blocked',
        'Allow the Session controls channel in Android Settings.',
      ),
      (false, true) => (
        'Schedule notifications are blocked',
        'Allow the Schedule notifications channel in Android Settings.',
      ),
      _ => null,
    };
  }

  void _changeNotification(
    SchedulerSnapshot snapshot, {
    bool? session,
    bool? results,
  }) => _run(
    _Request.notifications,
    () => _setNotification(snapshot, session: session, results: results),
    error:
        'Couldn’t update notifications. Check Android notification settings.',
  );
}

class _SetupHeading extends StatelessWidget {
  const _SetupHeading(this.title, {this.optional = false});

  final String title;
  final bool optional;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.row),
      child: Semantics(
        header: true,
        child: Wrap(
          spacing: Space.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            if (optional)
              Text(
                'Optional',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SetupDivider extends StatelessWidget {
  const _SetupDivider();

  @override
  Widget build(BuildContext context) =>
      const Divider(indent: Space.panel, endIndent: Space.panel);
}

const _setupRowPadding = EdgeInsets.symmetric(
  horizontal: Space.panel,
  vertical: Space.row,
);

class _Capability extends StatelessWidget {
  const _Capability({
    super.key,
    required this.title,
    required this.icon,
    required this.access,
    required this.description,
    this.onTap,
  });

  final String title;
  final IconData icon;
  final _Access access;
  final String description;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trailing = switch (access) {
      _Access.required => const Icon(Icons.chevron_right),
      _Access.retry => const Icon(Icons.refresh),
      _Access.granted => Icon(
        Icons.check,
        color: Signal.active.ink(theme.brightness),
      ),
      _Access.pending =>
        MediaQuery.disableAnimationsOf(context)
            ? const Icon(Icons.hourglass_empty, size: 20)
            : const Padding(
                padding: EdgeInsets.all(Space.xs),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
    };
    return MergeSemantics(
      child: Semantics(
        liveRegion: true,
        button: onTap != null,
        child: AlignedRow(
          icon: icon,
          title: title,
          subtitle: description,
          centerTrailing: true,
          trailing: SizedBox.square(dimension: Space.iconLane, child: trailing),
          onTap: onTap,
          feedbackRadius: Corners.panel,
          padding: _setupRowPadding,
        ),
      ),
    );
  }
}

class _NotificationOption extends StatelessWidget {
  const _NotificationOption({
    required this.title,
    required this.icon,
    required this.description,
    required this.value,
    this.onChanged,
  });

  final String title;
  final IconData icon;
  final String description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    final control = ExcludeFocus(
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: Switch(value: value, onChanged: change),
        ),
      ),
    );
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: change != null,
        child: LayoutBuilder(
          builder: (context, constraints) {
            const inlineInsets =
                2 * Space.panel +
                Space.iconLane +
                2 * Space.row +
                Space.sm +
                Space.touch;
            // Give long words enough space at larger accessibility sizes.
            final inline =
                constraints.maxWidth - inlineInsets >=
                7 * MediaQuery.textScalerOf(context).scale(14);
            return AlignedRow(
              icon: icon,
              title: title,
              subtitle: description,
              onTap: change == null ? null : () => change(!value),
              centerTrailing: true,
              trailing: inline ? control : null,
              details: inline
                  ? const []
                  : [
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: control,
                      ),
                    ],
              feedbackRadius: Corners.panel,
              padding: _setupRowPadding,
            );
          },
        ),
      ),
    );
  }
}
