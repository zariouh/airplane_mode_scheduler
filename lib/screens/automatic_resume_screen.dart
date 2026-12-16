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
    'How Go Airplane checks again if you’re still using your phone.';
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
      note: snapshot.interruptionPolicy == InterruptionPolicy.manual
          ? 'With Manually selected, allow Session controls notifications for background detection.'
          : snapshot.smartResumeFollowUp == SmartResumeFollowUp.onDemand &&
                snapshot.interruptionPolicy == InterruptionPolicy.smart
          ? 'Standard keeps your observer choice saved but uses Android-managed checks instead.'
          : 'Android may limit monitoring or delay checks.',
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
        if (snapshot.observerAvailable) 'The observer starts with a new pause.',
      ].join(' '),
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

  String _followUpSummary(SchedulerSnapshot snapshot) {
    final saved = snapshot.smartResumeFollowUp;
    final current = snapshot.smartResumeFollowUpEffective;
    if (snapshot.observerStarting) return 'Starting observer…';
    if (snapshot.smartResumeFollowUpFallback) {
      return 'Using Standard for this pause. Saved choice · ${saved.label}';
    }
    if (saved == SmartResumeFollowUp.onDemand && !snapshot.observerAvailable) {
      return current == SmartResumeFollowUp.standard
          ? 'Using Standard now. On-demand observer saved.'
          : 'Using Android-managed. On-demand observer saved.';
    }
    if (snapshot.observerFallback) {
      return 'Using Android-managed for this pause. On-demand observer saved.';
    }
    if (current != null && current != saved) {
      final name = switch (current) {
        SmartResumeFollowUp.standard => 'Standard',
        SmartResumeFollowUp.androidManaged => 'Android-managed',
        SmartResumeFollowUp.onDemand => 'on-demand observer',
      };
      return 'Using $name now. Next pause · ${saved.label}';
    }
    return saved.label;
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
                'Each pause starts a new wait. Go Airplane makes one automatic attempt per pause, up to three per session. After that, resume manually.\n\n'
                'At least five minutes must remain. The session ends at the original time. Android may delay the check or the phone may stay paused.\n\n'
                'Use Resume now to resume manually. Stay paused turns off automatic resume for this session.',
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
                    value: _followUpSummary(snapshot),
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
                                ? 'Background access allowed. If Android stops the observer, Android-managed checks take over.'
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
