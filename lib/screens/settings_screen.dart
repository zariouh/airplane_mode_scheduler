import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/theme.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../utils/constants.dart';
import '../widgets/product_layout.dart';
import '../widgets/system_airplane_settings.dart';
import '../widgets/appearance_panel.dart';

const _actionPadding = EdgeInsets.symmetric(
  horizontal: Space.panel,
  vertical: Space.row,
);
// Full-width ink is clipped by the enclosing panel at its outer corners.
const _groupDivider = Divider(
  height: 1,
  indent: Space.panel,
  endIndent: Space.panel,
);

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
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

  Future<void> _open(String method) =>
      _run(() => ref.read(schedulerServiceProvider).open(method));

  Future<void> _openSystemSettings() =>
      openSystemAirplaneSettings(context, ref.read(schedulerServiceProvider));

  Future<void> _copyDiagnostics() => _run(() async {
    final result = await ref
        .read(schedulerServiceProvider)
        .call('diagnosticReport');
    await Clipboard.setData(ClipboardData(text: result['report'] as String));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Diagnostic report copied.')),
      );
    }
  });

  Future<void> _confirmHandover() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Keep airplane mode on?'),
        content: const Text(
          'Airplane mode will stay on after this schedule ends. You can turn it off yourself at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Keep on'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _toggle('keepAirplaneOn');
  }

  Future<void> _toggle(String method, [bool? value]) => _run(() async {
    final result = method == 'diagnostic'
        ? await ref.read(schedulerServiceProvider).call(method)
        : await ref.read(scheduleProvider.notifier).update(method, {
            'enabled': value,
          });
    final operation = result['operation'] as Map?;
    if (mounted && operation != null) {
      final message = switch ((method, operation['outcome'])) {
        ('requestRoot', 'success') => 'Root access granted.',
        ('requestRoot', _) =>
          'Couldn’t get root access. Check your root manager.',
        ('diagnostic', 'success') =>
          'Airplane mode checked. The report is ready to copy.',
        ('diagnostic', _) =>
          'Couldn’t check airplane mode. See the diagnostic report.',
        ('keepAirplaneOn', 'success') => 'Airplane mode will stay on.',
        _ when operation['pending'] == true => 'Switching airplane mode…',
        (_, 'success') => 'Airplane mode updated.',
        (_, 'skipped') => 'Airplane mode stayed as it was.',
        _ => 'Couldn’t confirm the change. Check Android Settings.',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  });

  Widget _notificationControl(
    SchedulerSnapshot? snapshot,
    String method,
    String title,
    String subtitle,
    IconData icon,
    bool value,
  ) => AlignedRow(
    icon: icon,
    title: title,
    subtitle: subtitle,
    trailing: Semantics(
      label: title,
      child: Switch(
        value: value,
        onChanged: _busy || snapshot == null
            ? null
            : (enabled) => _run(() async {
                final notifier = ref.read(scheduleProvider.notifier);
                final service = ref.read(schedulerServiceProvider);
                await notifier.update(method, {'enabled': enabled});
                if (enabled && !snapshot.notificationsAllowed) {
                  await service.open('requestNotifications');
                  await notifier.refresh();
                }
              }),
      ),
    ),
  );

  Future<void> _chooseInterruptionDetection(SchedulerSnapshot snapshot) async {
    final selected = await showDialog<InterruptionDetection>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Interruption detection'),
        children: [
          for (final mode in InterruptionDetection.values)
            AlignedRow(
              icon: mode == snapshot.interruptionDetection
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              title: mode.label,
              subtitle: mode.description,
              padding: _actionPadding,
              onTap: () => Navigator.pop(context, mode),
            ),
        ],
      ),
    );
    if (!mounted ||
        selected == null ||
        selected == snapshot.interruptionDetection) {
      return;
    }
    await _run(() async {
      await ref.read(scheduleProvider.notifier).update(
        'interruptionDetection',
        {'mode': selected.wire},
      );
    });
  }

  Future<void> _chooseInterruptionPolicy(SchedulerSnapshot snapshot) async {
    final selected = await showDialog<InterruptionPolicy>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('After an interruption'),
        children: [
          for (final policy in InterruptionPolicy.values)
            AlignedRow(
              icon: policy == snapshot.interruptionPolicy
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              title: policy.label,
              subtitle: policy.description,
              padding: _actionPadding,
              onTap: () => Navigator.pop(context, policy),
            ),
        ],
      ),
    );
    if (!mounted ||
        selected == null ||
        selected == snapshot.interruptionPolicy) {
      return;
    }
    if (selected != InterruptionPolicy.manual) {
      final consent = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text('Enable ${selected.label.toLowerCase()}?'),
          content: Text(
            '${selected.description} Automatic resumption can interrupt calls or background activity. '
            'The delay is the earliest it can resume. Android may check later.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enable'),
            ),
          ],
        ),
      );
      if (!mounted || consent != true) return;
    }
    await _setInterruptionPreference(selected, snapshot.interruptionDelay);
  }

  Future<void> _chooseSmartFollowUp(SchedulerSnapshot snapshot) async {
    final selected = await showDialog<SmartResumeFollowUp>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Smart Resume follow-up'),
        children: [
          for (final mode in SmartResumeFollowUp.values)
            AlignedRow(
              icon: mode == snapshot.smartResumeFollowUp
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              title: mode.label,
              subtitle: mode.description,
              padding: _actionPadding,
              onTap: () => Navigator.pop(context, mode),
            ),
        ],
      ),
    );
    if (!mounted ||
        selected == null ||
        selected == snapshot.smartResumeFollowUp) {
      return;
    }
    await _run(() async {
      await ref.read(scheduleProvider.notifier).update('smartResumeFollowUp', {
        'mode': selected.wire,
      });
    });
  }

  Future<void> _chooseInterruptionDelay(SchedulerSnapshot snapshot) async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Earliest resumption'),
        children: [
          for (final delay in [5, 10, 15, 30, 60])
            AlignedRow(
              icon: delay == snapshot.interruptionDelay
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              title: '$delay minutes',
              padding: _actionPadding,
              onTap: () => Navigator.pop(context, delay),
            ),
        ],
      ),
    );
    if (mounted && minutes != null && minutes != snapshot.interruptionDelay) {
      await _setInterruptionPreference(snapshot.interruptionPolicy, minutes);
    }
  }

  Future<void> _setInterruptionPreference(
    InterruptionPolicy policy,
    int minutes,
  ) => _run(() async {
    await ref.read(scheduleProvider.notifier).update(
      'interruptionPreferences',
      {'policy': policy.name, 'minutes': minutes},
    );
  });

  bool _advanced = false;

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(scheduleProvider).valueOrNull;
    final systemLinkStyle = inlineActionStyle.copyWith(
      textStyle: WidgetStatePropertyAll(AppTypography.meta),
    );
    final root = snapshot?.root;
    final observed = snapshot?.observed;
    final locked = _busy || snapshot?.transitionPending == true;
    final rootUnavailable =
        root == 'denied' || root == 'available' || root == 'unavailable';
    final switchingNeedsHelp =
        snapshot != null &&
        (observed == null ||
            snapshot.overrideReason == 'recovery' ||
            snapshot.commandPhase == 'uncertain' ||
            snapshot.commandPhase == 'stalled' ||
            snapshot.restorationFailed);
    final rootExplanation = switch (root) {
      'authorized' when snapshot?.switchingCapability == 'unsupported' =>
        'Access granted. Airplane-mode switching is unavailable.',
      'authorized' => 'Access granted',
      'denied' => 'Access denied. Check your root manager.',
      'available' => 'Allow access to switch airplane mode automatically.',
      'unavailable' => 'Automatic switching requires a rooted Android phone.',
      _ => 'Checking access…',
    };
    return PageList(
      children: [
        Panel(
          child: AlignedRow(
            icon: observed == true
                ? Icons.airplanemode_active
                : Icons.airplanemode_inactive,
            title: 'Airplane mode',
            subtitle: switch (observed) {
              true => 'On',
              false => 'Off',
              null => 'Status unknown',
            },
            trailing: Semantics(
              label: 'Airplane mode',
              child: SizedBox(
                height: Space.touch,
                child: Switch(
                  value: observed ?? false,
                  onChanged: locked || root != 'authorized' || observed == null
                      ? null
                      : (value) => _toggle('manual', value),
                ),
              ),
            ),
            details: [
              if ((snapshot?.restorationOwned == true ||
                      snapshot?.scheduledOffAt != null) &&
                  observed == true)
                TextButton(
                  style: inlineActionStyle,
                  onPressed: locked ? null : _confirmHandover,
                  child: const Text('Keep airplane mode on'),
                ),
              if (switchingNeedsHelp && !rootUnavailable)
                TextButton(
                  style: systemLinkStyle,
                  onPressed: _openSystemSettings,
                  child: const Text(systemAirplaneSettingsLabel),
                ),
            ],
          ),
        ),
        const SectionTitle('Permissions'),
        Panel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              AlignedRow(
                icon: Icons.security_outlined,
                title: 'Root access',
                subtitle: rootExplanation,
                padding: const EdgeInsets.fromLTRB(
                  Space.panel,
                  Space.panel,
                  Space.panel,
                  Space.row,
                ),
                details: [
                  if (rootUnavailable) ...[
                    TextButton(
                      style: inlineActionStyle,
                      onPressed: locked ? null : () => _toggle('requestRoot'),
                      child: Text(
                        root == 'unavailable'
                            ? 'Try root access'
                            : 'Allow root access',
                      ),
                    ),
                    TextButton(
                      style: systemLinkStyle,
                      onPressed: _openSystemSettings,
                      child: const Text(systemAirplaneSettingsLabel),
                    ),
                  ],
                ],
              ),
              _groupDivider,
              AlignedRow(
                icon: Icons.alarm_outlined,
                title: 'Alarms & reminders',
                subtitle: snapshot?.exact == true
                    ? 'Access granted'
                    : 'Allow alarms to run schedules on time.',
                trailing: const Icon(Icons.chevron_right),
                padding: _actionPadding,
                feedbackRadius: 0,
                onTap: _busy ? null : () => _open('exactAlarmSettings'),
              ),
            ],
          ),
        ),
        const SectionTitle('Appearance'),
        const AppearancePanel(),
        const SectionTitle('Interruptions'),
        Panel(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AlignedRow(
                icon: Icons.radar_outlined,
                title: 'Interruption detection',
                subtitle: snapshot?.detectionFallback == true
                    ? 'Android-managed · Using Standard for this session'
                    : snapshot?.interruptionDetection.label,
                trailing: const Icon(Icons.chevron_right),
                padding: _actionPadding,
                feedbackRadius: 0,
                onTap: _busy || snapshot == null
                    ? null
                    : () => _chooseInterruptionDetection(snapshot),
              ),
              _groupDivider,
              AlignedRow(
                icon: Icons.pause_circle_outline,
                title:
                    snapshot?.interruptionPolicy.label ??
                    'After an interruption',
                subtitle: snapshot?.interruptionPolicy.description,
                trailing: const Icon(Icons.chevron_right),
                padding: _actionPadding,
                feedbackRadius: 0,
                onTap: _busy || snapshot == null
                    ? null
                    : () => _chooseInterruptionPolicy(snapshot),
              ),
              if (snapshot != null &&
                  snapshot.interruptionPolicy != InterruptionPolicy.manual) ...[
                _groupDivider,
                AlignedRow(
                  icon: Icons.timer_outlined,
                  title: '${snapshot.interruptionDelay} minute minimum delay',
                  subtitle: 'Android may check later.',
                  trailing: const Icon(Icons.chevron_right),
                  padding: _actionPadding,
                  feedbackRadius: 0,
                  onTap: _busy
                      ? null
                      : () => _chooseInterruptionDelay(snapshot),
                ),
              ],
              if (snapshot?.interruptionPolicy == InterruptionPolicy.smart) ...[
                _groupDivider,
                AlignedRow(
                  icon: Icons.bedtime_outlined,
                  title: 'Smart Resume follow-up',
                  subtitle: snapshot!.smartResumeFollowUpFallback
                      ? 'Android-managed · Using Standard for this pause'
                      : snapshot.smartResumeFollowUpEffective != null &&
                            snapshot.smartResumeFollowUpEffective !=
                                snapshot.smartResumeFollowUp
                      ? 'Android-managed · Applies to the next interruption'
                      : snapshot.smartResumeFollowUp.label,
                  trailing: const Icon(Icons.chevron_right),
                  padding: _actionPadding,
                  feedbackRadius: 0,
                  onTap: _busy ? null : () => _chooseSmartFollowUp(snapshot),
                ),
              ],
              const Padding(
                padding: EdgeInsets.fromLTRB(
                  Space.panel,
                  Space.xs,
                  Space.panel,
                  Space.panel,
                ),
                child: Text(
                  'Resume policy and delay changes apply to future interruptions.',
                ),
              ),
            ],
          ),
        ),
        const SectionTitle('Notifications'),
        Panel(
          child: Column(
            children: [
              _notificationControl(
                snapshot,
                'sessionControls',
                'Session controls',
                'Resume an interrupted schedule from a notification.',
                Icons.pause_circle_outline,
                snapshot?.sessionControls == true,
              ),
              const SizedBox(height: Space.sm),
              const Divider(),
              const SizedBox(height: Space.sm),
              _notificationControl(
                snapshot,
                'notifications',
                'Schedule notifications',
                'Announce scheduled switching results.',
                Icons.notifications_outlined,
                snapshot?.notifications == true,
              ),
              const SizedBox(height: Space.row),
              Text(
                snapshot?.androidManagedDetection == true
                    ? 'Android may delay interruption detection while the phone rests. Scheduled switching keeps its original deadlines.'
                    : 'Interruption monitoring runs for the first 90 minutes of a session, then checks approximately every two hours. Android may delay background checks. Scheduled switching keeps its original deadlines.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (snapshot != null &&
                  (!snapshot.notificationsAllowed ||
                      !snapshot.sessionNotificationsAllowed ||
                      !snapshot.scheduleNotificationsAllowed))
                TextButton(
                  onPressed: () => _open('notificationSettings'),
                  child: const Text('Android notification settings'),
                ),
            ],
          ),
        ),
        const SectionTitle('More settings'),
        Panel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              AlignedRow(
                icon: Icons.tune,
                title: 'Advanced',
                subtitle: 'Troubleshooting and licenses',
                trailing: Icon(
                  _advanced ? Icons.expand_less : Icons.expand_more,
                ),
                padding: _actionPadding,
                feedbackRadius: 0,
                expanded: _advanced,
                onTap: () => setState(() => _advanced = !_advanced),
              ),
              if (_advanced) ...[
                _groupDivider,
                AlignedRow(
                  icon: Icons.open_in_new,
                  title: systemAirplaneSettingsLabel,
                  trailing: const Icon(Icons.chevron_right),
                  padding: _actionPadding,
                  feedbackRadius: 0,
                  onTap: _openSystemSettings,
                ),
                if (root == 'authorized')
                  AlignedRow(
                    icon: Icons.security_outlined,
                    title: 'Check root access',
                    padding: _actionPadding,
                    feedbackRadius: 0,
                    onTap: locked ? null : () => _toggle('requestRoot'),
                  ),
                AlignedRow(
                  icon: Icons.fact_check_outlined,
                  title: 'Check airplane-mode control',
                  subtitle: 'Read the current setting and root access.',
                  padding: _actionPadding,
                  feedbackRadius: 0,
                  onTap: locked || root != 'authorized'
                      ? null
                      : () => _toggle('diagnostic'),
                ),
                AlignedRow(
                  icon: Icons.copy_outlined,
                  title: 'Copy diagnostic report',
                  subtitle: 'Copy the full report for troubleshooting.',
                  padding: _actionPadding,
                  feedbackRadius: 0,
                  onTap: _busy ? null : _copyDiagnostics,
                ),
                AlignedRow(
                  icon: Icons.article_outlined,
                  title: 'Open-source licenses',
                  padding: _actionPadding,
                  feedbackRadius: 0,
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: AppConstants.appName,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
