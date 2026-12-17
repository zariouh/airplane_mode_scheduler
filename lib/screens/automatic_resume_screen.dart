import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../widgets/product_layout.dart';
import '../widgets/settings_group.dart';
import '../widgets/settings_picker.dart';

const _delays = [5, 10, 15, 30, 60];
const _detectionHelp =
    'How Go Airplane notices that you turned airplane mode off.';
const _followUpHelp =
    'How Go Airplane checks whether your phone is locked if you’re still using it when the wait ends.';
const _enableObserver =
    'To use the on-demand observer, choose Android-managed under Detecting changes.';
const _cancellation =
    'Changing this will cancel the current automatic resume. You can still resume manually.';
const _consent =
    'Turning airplane mode back on can interrupt calls and downloads, even when your phone is locked.';

class AutomaticResumeScreen extends ConsumerStatefulWidget {
  const AutomaticResumeScreen({super.key});

  @override
  ConsumerState<AutomaticResumeScreen> createState() => _AutomaticResumeState();
}

class _AutomaticResumeState extends ConsumerState<AutomaticResumeScreen> {
  bool _busy = false;
  SchedulerSnapshot? get _current => ref.read(scheduleProvider).valueOrNull;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t save your automatic resume settings.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _change({
    InterruptionPolicy? policy,
    int? delay,
  }) => _run(() async {
    final initial = _current;
    if (initial == null ||
        (policy ?? initial.interruptionPolicy) == initial.interruptionPolicy &&
            (delay ?? initial.interruptionDelay) == initial.interruptionDelay) {
      return;
    }
    final enabling = policy != null && policy != InterruptionPolicy.manual;
    var consentNeeded = enabling;
    (String?, String?)? confirmedPause;

    // The snapshot describes the request the preference change would cancel.
    // A command already running is separate, and the request may change while a dialog is open.
    while (mounted) {
      final current = _current;
      if (current == null) return;
      final nextPolicy = policy ?? current.interruptionPolicy;
      final minutes = delay ?? current.interruptionDelay;
      if (nextPolicy == current.interruptionPolicy &&
          minutes == current.interruptionDelay) {
        return;
      }
      final pause = (current.pauseSession, current.pauseToken);
      final cancels =
          current.hasAutomaticResumeRequest && confirmedPause != pause;
      if (!consentNeeded && !cancels) {
        await ref.read(scheduleProvider.notifier).update(
          'interruptionPreferences',
          {'policy': nextPolicy.name, 'minutes': minutes},
        );
        return;
      }
      final warning = [
        if (cancels) _cancellation,
        if (consentNeeded) _consent,
      ].join('\n\n');
      if (!await _confirm(
        consentNeeded ? 'Enable automatic resume?' : 'Change automatic resume?',
        warning,
        consentNeeded ? 'Enable' : 'Save change',
      )) {
        return;
      }
      if (cancels) confirmedPause = pause;
      consentNeeded = false;
    }
  });

  Future<void> _chooseDelay(SchedulerSnapshot snapshot) async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (_) => SettingsPicker<int>(
        icon: Icons.timer_outlined,
        title: 'Wait at least',
        selected: snapshot.interruptionDelay,
        options: _delays,
        label: (value) => '$value minutes',
      ),
    );
    if (mounted && minutes != null) await _change(delay: minutes);
  }

  Future<void> _chooseDetection(SchedulerSnapshot snapshot) async {
    final mode = await showDialog<InterruptionDetection>(
      context: context,
      builder: (_) => SettingsPicker<InterruptionDetection>(
        icon: Icons.radar_outlined,
        introduction: 'How should Go Airplane notice the change?',
        experimental: (value) => value != InterruptionDetection.standard,
        title: 'Detecting changes',
        selected: snapshot.interruptionDetection,
        options: InterruptionDetection.values,
        label: (value) => value.label,
        description: (value) => value.description,
        note: snapshot.interruptionPolicy == InterruptionPolicy.manual
            ? 'With Manually selected, allow Session controls notifications for background detection.'
            : snapshot.smartResumeFollowUp == SmartResumeFollowUp.onDemand &&
                  snapshot.interruptionPolicy == InterruptionPolicy.smart
            ? 'The on-demand observer requires Android-managed detection. Your choice will be saved.'
            : null,
      ),
    );
    if (!mounted || mode == null || mode == _current?.interruptionDetection) {
      return;
    }
    await _run(
      () => ref.read(scheduleProvider.notifier).update(
        'interruptionDetection',
        {'mode': mode.wire},
      ),
    );
  }

  Future<void> _chooseFollowUp(SchedulerSnapshot snapshot) async {
    final mode = await showDialog<SmartResumeFollowUp>(
      context: context,
      builder: (_) => SettingsPicker<SmartResumeFollowUp>(
        icon: Icons.bedtime_outlined,
        introduction: 'What if your phone is still in use after the wait?',
        experimental: (value) => value != SmartResumeFollowUp.standard,
        title: 'Checking again',
        selected: snapshot.smartResumeFollowUp,
        options: SmartResumeFollowUp.values.where(
          (option) =>
              option != SmartResumeFollowUp.onDemand ||
              snapshot.observerAvailable,
        ),
        label: (value) => value.label,
        description: (value) => value.description,
        note: [
          if (!snapshot.observerAvailable)
            snapshot.detectionFallback
                ? 'The observer is unavailable while this session uses Standard detection.'
                : _enableObserver,
          if (snapshot.hasAutomaticResumeRequest)
            'Standard applies now. After a Standard check, Android-managed starts with the next pause.',
          if (snapshot.observerAvailable &&
              snapshot.hasAutomaticResumeRequest &&
              snapshot.smartResumeFollowUp != SmartResumeFollowUp.onDemand)
            'The observer takes effect with the next pause.',
        ].join(' '),
      ),
    );
    if (!mounted ||
        mode == null ||
        mode == _current?.smartResumeFollowUp ||
        mode == SmartResumeFollowUp.onDemand &&
            _current?.observerAvailable != true) {
      return;
    }
    await _run(
      () => ref.read(scheduleProvider.notifier).update('smartResumeFollowUp', {
        'mode': mode.wire,
      }),
    );
  }

  Future<void> _openObserverBatterySettings() async {
    try {
      await ref.read(schedulerServiceProvider).call('observerBatterySettings');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Android battery settings are unavailable.'),
          ),
        );
      }
    }
  }

  String? _followUpSummary(SchedulerSnapshot snapshot) {
    final saved = snapshot.smartResumeFollowUp;
    final current = snapshot.smartResumeFollowUpEffective;
    if (snapshot.observerStarting) return 'Starting observer…';
    if (snapshot.smartResumeFollowUpFallback) {
      return 'Using Standard for this pause.';
    }
    if (saved == SmartResumeFollowUp.onDemand && !snapshot.observerAvailable) {
      return current == SmartResumeFollowUp.standard
          ? 'Using Standard now.'
          : 'Using Android-managed checks for now.';
    }
    if (snapshot.observerFallback) {
      return 'Observer unavailable. Using Android-managed checks for this pause.';
    }
    if (current != null && current != saved) {
      final name = switch (current) {
        SmartResumeFollowUp.standard => 'Standard',
        SmartResumeFollowUp.androidManaged => 'Android-managed',
        SmartResumeFollowUp.onDemand => 'on-demand observer',
      };
      return 'Using $name now. Your choice takes effect with the next pause.';
    }
    return null;
  }

  Widget _advancedRow({
    required IconData icon,
    required String title,
    required String description,
    required String value,
    required bool experimental,
    String? status,
    required VoidCallback onTap,
  }) => AlignedRow(
    icon: icon,
    title: title,
    subtitle: description,
    padding: settingsRowPadding,
    trailing: const Icon(Icons.chevron_right),
    onTap: _busy ? null : onTap,
    details: [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            value,
            style: Theme.of(context).textTheme.labelLarge!.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          if (experimental) const ExperimentalBadge(),
        ],
      ),
      if (status != null)
        Text(status, style: Theme.of(context).textTheme.bodyMedium),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(scheduleProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: MediaQuery.textScalerOf(context).scale(kToolbarHeight),
        title: const Text('Automatic resume', softWrap: true, maxLines: 2),
      ),
      body: PageList(
        children: [
          const _SettingNote(
            'When you turn airplane mode off during a session, how should it turn back on?',
          ),
          if (snapshot?.autoResumeLimitReached == true)
            const _SettingNote(
              'Automatic resume limit reached. Resume manually until this session ends.',
            )
          else if (snapshot?.hasAutomaticResumeRequest == true)
            const _SettingNote(
              'Automatic resume is pending. Choose Stay paused to prevent it for this session.',
            ),
          Panel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final policy in InterruptionPolicy.values) ...[
                  if (policy != InterruptionPolicy.manual) settingsDivider,
                  _choice(
                    title: policy.label,
                    description: policy.description,
                    selected: policy == snapshot?.interruptionPolicy,
                    onTap: _busy || snapshot == null
                        ? null
                        : () => _change(policy: policy),
                  ),
                ],
                if (snapshot != null &&
                    snapshot.interruptionPolicy !=
                        InterruptionPolicy.manual) ...[
                  settingsDivider,
                  AlignedRow(
                    icon: Icons.timer_outlined,
                    title: 'Wait at least',
                    subtitle: '${snapshot.interruptionDelay} minutes',
                    trailing: const Icon(Icons.chevron_right),
                    padding: settingsRowPadding,
                    onTap: _busy ? null : () => _chooseDelay(snapshot),
                  ),
                  const _SettingNote(
                    'The wait starts when Go Airplane notices you turned airplane mode off. Resuming may take longer.',
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Space.row),
          SettingsGroup(
            icon: Icons.info_outline,
            title: 'How automatic resume works',
            children: [
              if (snapshot?.interruptionPolicy == InterruptionPolicy.manual)
                const _SettingNote(
                  'Airplane mode stays off until you choose Resume now or turn it back on yourself.',
                )
              else
                _Rules(
                  locked:
                      snapshot?.interruptionPolicy == InterruptionPolicy.smart,
                ),
            ],
          ),
          if (snapshot != null) ...[
            const SizedBox(height: Space.row),
            SettingsGroup(
              icon: Icons.tune,
              title: 'Advanced options',
              children: [
                _advancedRow(
                  icon: Icons.radar_outlined,
                  title: 'Detecting changes',
                  description: _detectionHelp,
                  experimental:
                      snapshot.interruptionDetection !=
                      InterruptionDetection.standard,
                  value: snapshot.interruptionDetection.label,
                  status: snapshot.detectionFallback
                      ? 'Using Standard this session.'
                      : null,
                  onTap: () => _chooseDetection(snapshot),
                ),
                if (snapshot.interruptionPolicy ==
                    InterruptionPolicy.smart) ...[
                  settingsDivider,
                  _advancedRow(
                    icon: Icons.bedtime_outlined,
                    title: 'Checking again',
                    description: _followUpHelp,
                    experimental:
                        snapshot.smartResumeFollowUp !=
                        SmartResumeFollowUp.standard,
                    value: snapshot.smartResumeFollowUp.label,
                    status: _followUpSummary(snapshot),
                    onTap: () => _chooseFollowUp(snapshot),
                  ),
                  if (snapshot.smartResumeFollowUp ==
                      SmartResumeFollowUp.onDemand)
                    Padding(
                      padding: settingsRowPadding.copyWith(
                        top: 0,
                        left:
                            settingsRowPadding.left +
                            Space.iconLane +
                            Space.row,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            !snapshot.observerAvailable
                                ? snapshot.detectionFallback
                                      ? 'The observer is unavailable for this session.'
                                      : _enableObserver
                                : snapshot.observerBatteryAccess
                                ? snapshot.observerFallback ||
                                          snapshot.smartResumeFollowUpFallback
                                      ? 'Background access allowed.'
                                      : 'Background access allowed. If the observer stops, Android-managed checks take over.'
                                : 'Android may require unrestricted battery access to listen for locks with the app closed.',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          if (snapshot.observerAvailable &&
                              !snapshot.observerBatteryAccess)
                            TextButton(
                              style: inlineActionStyle,
                              onPressed: _openObserverBatterySettings,
                              child: const Text(
                                'Open Android battery settings',
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

Widget _choice({
  required String title,
  String? description,
  required bool selected,
  required VoidCallback? onTap,
}) => MergeSemantics(
  child: Semantics(
    selected: selected,
    inMutuallyExclusiveGroup: true,
    child: AlignedRow(
      icon: selected ? Icons.radio_button_checked : Icons.radio_button_off,
      title: title,
      subtitle: description,
      padding: settingsRowPadding,
      onTap: onTap,
    ),
  ),
);

class _SettingNote extends StatelessWidget {
  const _SettingNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: settingsRowPadding,
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
  );
}

class _Rules extends StatelessWidget {
  const _Rules({required this.locked});
  final bool locked;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final emphasis = theme.textTheme.bodyMedium!.copyWith(
      fontWeight: FontWeight.w600,
    );
    Widget rule(IconData icon, String heading, String body) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: theme.colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(heading, style: emphasis),
              const SizedBox(height: 4),
              Text(body, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
    Widget action(String name, String body) => Text.rich(
      TextSpan(
        children: [
          TextSpan(text: name, style: emphasis),
          TextSpan(text: body),
        ],
      ),
      style: theme.textTheme.bodyMedium,
    );
    return Padding(
      padding: settingsRowPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          rule(
            Icons.timer_outlined,
            'New wait after each pause',
            locked
                ? 'Once the change is detected, the wait starts. Android may check later. Keep the phone locked with the screen off.'
                : 'The wait starts when the change is detected. Android may delay the check.',
          ),
          const SizedBox(height: 14),
          rule(
            Icons.repeat,
            '3 automatic attempts per session',
            'One per pause. After that, resume manually.',
          ),
          const SizedBox(height: 14),
          rule(
            Icons.schedule,
            '5 minutes must remain',
            'With less time left, Go Airplane won’t resume automatically. The session ends at the original time.',
          ),
          const Divider(height: 24),
          action('Resume now', ' turns airplane mode back on.'),
          const SizedBox(height: 6),
          action(
            'Stay paused',
            ' prevents automatic resume for the rest of this session.',
          ),
        ],
      ),
    );
  }
}
