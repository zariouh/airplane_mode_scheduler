import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/theme.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../utils/constants.dart';
import '../widgets/product_layout.dart';
import '../widgets/switching_method.dart';
import '../widgets/notification_preferences.dart';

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
  const OnboardingScreen({super.key, required this.onFinished});

  final Future<void> Function(SetupStage stage) onFinished;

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
    SchedulerSnapshot snapshot,
    NotificationPreference option,
    bool enabled,
  ) async {
    final service = ref.read(schedulerServiceProvider);
    final notifier = ref.read(scheduleProvider.notifier);
    final response = await notifier.update('configureNotifications', {
      'session': option == NotificationPreference.session
          ? enabled
          : snapshot.sessionControls,
      'results': option == NotificationPreference.updates
          ? enabled
          : snapshot.notifications,
      'problems': option == NotificationPreference.problems
          ? enabled
          : snapshot.problemNotifications,
    });
    if (!mounted) return;
    final updated = SchedulerSnapshot(response);
    final firstChoice = !NotificationPreference.values.any(
      (choice) => choice.selected(snapshot),
    );
    if (firstChoice && enabled && !updated.notificationsAllowed) {
      await service.open('requestSetupNotifications');
      if (mounted) await notifier.refresh(afterExternalChange: true);
    }
  }

  (_Access, String) _rootAccess(SchedulerSnapshot? snapshot, bool failed) {
    if (_request == _Request.root) {
      return (_Access.pending, 'Checking root access…');
    }
    if (snapshot == null) return _snapshotStatus(failed);
    return switch (snapshot.airplaneControlAccess) {
      AirplaneControlAccess.ready => (_Access.granted, 'Access granted'),
      AirplaneControlAccess.pending => (
        _Access.pending,
        snapshot.commandPhase == null
            ? 'Checking root access…'
            : 'Airplane mode is switching…',
      ),
      AirplaneControlAccess.unsupported => (
        _Access.retry,
        'Root access is granted. Airplane-mode control is unavailable.',
      ),
      AirplaneControlAccess.unverified when snapshot.root == 'authorized' => (
        _Access.retry,
        'Root access is granted. Airplane-mode control could not be confirmed.',
      ),
      AirplaneControlAccess.denied => (
        _Access.retry,
        'Access denied. Approve access in your root manager, then check access again.',
      ),
      AirplaneControlAccess.unavailable => (
        _Access.retry,
        'Root unavailable. Choose a switching method in Permissions.',
      ),
      AirplaneControlAccess.unverified => (
        _Access.retry,
        'Couldn’t verify root access. Check your root manager.',
      ),
      AirplaneControlAccess.required =>
        _rootCheckFailed
            ? (
                _Access.retry,
                'Couldn’t verify root access. Check your root manager.',
              )
            : (_Access.required, AppConstants.rootAccessPurpose),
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
    return (_Access.required, AppConstants.alarmsPurpose);
  }

  (_Access, String) _snapshotStatus(bool failed) =>
      failed && _request != _Request.refresh
      ? (_Access.retry, 'Couldn’t check access. Tap to check again.')
      : (_Access.pending, 'Checking access…');

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(scheduleProvider);
    final snapshot = state.valueOrNull;
    final root = _rootAccess(snapshot, state.hasError);
    final alarms = _alarmAccess(snapshot, state.hasError);
    final ready =
        snapshot?.essentialAccessReady == true && _request != _Request.root;
    final theme = Theme.of(context);
    final canGoBack = ModalRoute.canPopOf(context) == true;

    final finish = _busy
        ? null
        : () => _run(
            _Request.finish,
            () => widget.onFinished(
              ready ? SetupStage.complete : SetupStage.skipped,
            ),
            error: 'Couldn’t save your setup choice. Select it again.',
          );
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: canGoBack ? Space.touch : 0,
        automaticallyImplyLeading: canGoBack,
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                Space.section,
                Space.panel,
                Space.section,
                Space.section,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _welcome(theme),
                  const SizedBox(height: Space.panel),
                  const _SetupHeading('Essential access'),
                  Panel(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        if (snapshot != null) SwitchingMethodRow(snapshot),
                        if (snapshot != null &&
                            snapshot.method != SwitchingMethod.root)
                          ExperimentalAccess(snapshot)
                        else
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
                  const SizedBox(height: Space.row),
                  const _SetupHeading('Notifications', optional: true),
                  _notifications(snapshot),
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
                  const SizedBox(height: Space.row),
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
            child: Text('Go Airplane', style: AppTypography.status),
          ),
        ],
      ),
      const SizedBox(height: Space.row),
      const Text('Schedule airplane mode to turn on and off automatically.'),
      const SizedBox(height: Space.xs),
      Text(
        'Use root or choose an experimental option. Nightzuku needs to keep running. Digital assistant replaces your current assistant.\nIf access is lost, airplane mode may stay on. Turn it off in Quick Settings.',
        style: AppTypography.meta.copyWith(
          fontWeight: FontWeight.w400,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ],
  );

  Widget _notifications(SchedulerSnapshot? snapshot) => Panel(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final option in NotificationPreference.values) ...[
          if (option != NotificationPreference.session) const _SetupDivider(),
          _NotificationOption(
            title: option.title,
            icon: option.icon,
            description: option == NotificationPreference.updates
                ? null
                : option.description,
            value: option.selected(snapshot),
            onChanged: snapshot == null || _busy
                ? null
                : (value) => _run(
                    _Request.notifications,
                    () => _setNotification(snapshot, option, value),
                    error:
                        'Couldn’t update notifications. Check Android notification settings.',
                  ),
          ),
        ],
        BlockedNotificationPreferences(
          snapshot: snapshot,
          openSettings: _busy
              ? null
              : (method) => _run(
                  _Request.notifications,
                  () => ref.read(schedulerServiceProvider).open(method),
                  error: 'Couldn’t open notification settings.',
                ),
        ),
      ],
    ),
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
  vertical: Space.sm,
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
  final String? description;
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
  final String? description;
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
