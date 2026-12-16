import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../widgets/product_layout.dart';
import '../widgets/settings_group.dart';

const _delays = [5, 10, 15, 30, 60];
const _detectionHelp =
    'How Go Airplane notices that you turned airplane mode off.';
const _followUpHelp =
    'How Go Airplane finds another chance to resume when your phone isn’t ready.';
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

  Future<T?> _choose<T>({
    required String title,
    required T selected,
    required Iterable<T> options,
    required String Function(T) label,
    String Function(T)? description,
    String? note,
  }) => showDialog<T>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        for (final option in options)
          _choice(
            title: label(option),
            description: description?.call(option),
            selected: option == selected,
            onTap: () => Navigator.pop(context, option),
          ),
        if (note != null) _SettingNote(note),
      ],
    ),
  );

  Future<void> _chooseDelay(SchedulerSnapshot snapshot) async {
    final minutes = await _choose(
      title: 'Wait at least',
      selected: snapshot.interruptionDelay,
      options: _delays,
      label: (value) => '$value minutes',
    );
    if (mounted && minutes != null) await _change(delay: minutes);
  }

  Future<void> _chooseDetection(SchedulerSnapshot snapshot) async {
    final mode = await _choose(
      title: 'Detecting changes',
      selected: snapshot.interruptionDetection,
      options: InterruptionDetection.values,
      label: (value) => value.label,
      description: (value) => value.description,
      note:
          'Android restrictions can limit monitoring or delay checks. '
          'With Manually selected, background detection depends on Session controls and Android allowing those notifications.',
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
    final mode = await _choose(
      title: 'Checking again',
      selected: snapshot.smartResumeFollowUp,
      options: SmartResumeFollowUp.values,
      label: (value) => value.label,
      description: (value) => value.description,
      note:
          'Standard waits 15 minutes after the first check and 30 minutes after the next one. '
          'Android may deliver either check later.\n\n'
          'Switching to Standard applies to the current pause. If a Standard check has already run, '
          'switching to Android-managed applies to the next time a session pauses. '
          'The on-demand observer is available for new interruptions.',
    );
    if (!mounted || mode == null || mode == _current?.smartResumeFollowUp) {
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

  Widget _advancedRow({
    required IconData icon,
    required String title,
    required String description,
    required String value,
    required VoidCallback onTap,
  }) => AlignedRow(
    icon: icon,
    title: title,
    subtitle: description,
    padding: settingsRowPadding,
    trailing: const Icon(Icons.chevron_right),
    onTap: _busy ? null : onTap,
    details: [Text(value, style: Theme.of(context).textTheme.labelLarge)],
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
            'Choose what happens if you turn airplane mode off during a session.',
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
                    'The wait starts when Go Airplane notices airplane mode is off. Android may take longer.',
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Space.row),
          const SettingsGroup(
            icon: Icons.info_outline,
            title: 'How automatic resume works',
            children: [
              _SettingNote(
                'Go Airplane can attempt to resume once per interruption, up to three times per session. '
                'At least five minutes must remain, and the ending time stays the same.\n\n'
                'Android may check later or may skip resuming if the conditions aren’t met. '
                'You can resume manually at any time. Stay paused turns off automatic resume for that session.',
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
                  value: snapshot.detectionFallback
                      ? '${snapshot.interruptionDetection.label} · Using Standard this session'
                      : snapshot.interruptionDetection.label,
                  onTap: () => _chooseDetection(snapshot),
                ),
                if (snapshot.interruptionPolicy ==
                    InterruptionPolicy.smart) ...[
                  settingsDivider,
                  _advancedRow(
                    icon: Icons.bedtime_outlined,
                    title: 'Checking again',
                    description: _followUpHelp,
                    value: switch (snapshot.smartResumeFollowUpEffective) {
                      _ when snapshot.smartResumeFollowUpFallback =>
                        '${snapshot.smartResumeFollowUp.label} · Using Standard for this pause',
                      _ when snapshot.observerStarting =>
                        '${snapshot.smartResumeFollowUp.label} · Starting observer',
                      _ when snapshot.observerFallback =>
                        '${snapshot.smartResumeFollowUp.label} · Using Android-managed for this pause',
                      final mode? when mode != snapshot.smartResumeFollowUp =>
                        '${snapshot.smartResumeFollowUp.label} · Next pause. Using ${mode.label} now.',
                      _ => snapshot.smartResumeFollowUp.label,
                    },
                    onTap: () => _chooseFollowUp(snapshot),
                  ),
                  if (snapshot.smartResumeFollowUp ==
                      SmartResumeFollowUp.onDemand)
                    Padding(
                      padding: settingsRowPadding,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            snapshot.interruptionDetection ==
                                    InterruptionDetection.standard
                                ? 'The observer uses Android-managed detection. With Standard detection, Smart Resume uses Android-managed follow-up.'
                                : snapshot.observerBatteryAccess
                                ? 'Background battery access is allowed. If Android can’t start the observer, Smart Resume uses Android-managed follow-up.'
                                : 'Android may need to allow Go Airplane to run in the background to start the observer while the app is closed.',
                          ),
                          if (snapshot.interruptionDetection !=
                                  InterruptionDetection.standard &&
                              !snapshot.observerBatteryAccess)
                            TextButton(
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
