import '../design/glyph.dart';
import '../widgets/dialog_heading.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/appearance.dart';
import '../design/theme.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../utils/constants.dart';
import '../widgets/product_layout.dart';
import '../widgets/switching_method.dart';
import '../widgets/notification_preferences.dart';
import '../widgets/system_airplane_settings.dart';
import '../widgets/appearance_panel.dart';
import '../widgets/settings_group.dart';
import 'automatic_resume_screen.dart';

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
          const SnackBar(content: Text('Couldn’t complete this action.')),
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
      builder: (context) => DecisionDialog(
        title: 'Keep airplane mode on?',
        content: const Text(
          'Airplane mode will stay on after this session ends until you turn it off.',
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
    if (method == 'diagnostic' && mounted) {
      await ref
          .read(scheduleProvider.notifier)
          .refresh(afterExternalChange: true);
    }
    final operation = result['operation'] as Map?;
    if (mounted && operation != null) {
      final message = switch ((method, operation['outcome'])) {
        ('requestRoot', 'success') => 'Root access granted.',
        ('requestRoot', _) =>
          'Couldn’t get root access. Check your root manager.',
        ('diagnostic', _) when operation['observed'] == true =>
          'Airplane mode is on.',
        ('diagnostic', _) when operation['observed'] == false =>
          'Airplane mode is off.',
        ('diagnostic', _) =>
          'Couldn’t read airplane mode. See the diagnostic report.',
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
    NotificationPreference option,
  ) => AlignedRow(
    icon: option.icon,
    title: option.title,
    subtitle: option.description,
    padding: settingsRowPadding,
    trailing: Semantics(
      label: option.title,
      child: Switch(
        value: option.selected(snapshot),
        onChanged: _busy || snapshot == null
            ? null
            : (enabled) => _run(() async {
                final notifier = ref.read(scheduleProvider.notifier);
                final service = ref.read(schedulerServiceProvider);
                await notifier.update(option.method, {'enabled': enabled});
                if (enabled && !snapshot.notificationsAllowed) {
                  await service.open('requestNotifications');
                  await notifier.refresh();
                }
              }),
      ),
    ),
  );

  late final Future<String?> _version = _installedVersion();
  Future<String?> _installedVersion() async {
    try {
      final result = await ref
          .read(schedulerServiceProvider)
          .call('appVersion');
      return result['version'] as String?;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(scheduleProvider);
    final snapshot = state.valueOrNull;
    final appearance = ref.watch(appearanceProvider);
    final systemLinkStyle = inlineActionStyle.copyWith(
      textStyle: WidgetStatePropertyAll(AppTypography.meta),
    );
    final root = snapshot?.root;
    final observed = snapshot?.observed;
    final locked = _busy || snapshot?.transitionPending == true;
    final canChange = !locked && root == 'authorized' && observed != null;
    final rootUnavailable =
        root == 'denied' || root == 'available' || root == 'unavailable';
    final switchingNeedsHelp =
        snapshot != null &&
        (observed == null ||
            snapshot.overrideReason == 'recovery' ||
            snapshot.commandPhase == 'uncertain' ||
            snapshot.commandPhase == 'stalled' ||
            snapshot.restorationFailed);
    final policy = snapshot?.interruptionPolicy;
    final selectedNotifications = NotificationPreference.values.where(
      (option) => option.selected(snapshot),
    );
    final notificationsBlocked =
        snapshot != null &&
        selectedNotifications.any(
          (option) =>
              !snapshot.notificationsAllowed || !option.allowed(snapshot),
        );

    return Semantics(
      label: 'Settings',
      container: true,
      explicitChildNodes: true,
      child: SafeArea(
        bottom: false,
        child: PageList(
          top: 12,
          children: [
            SettingsGroup(
              roomyHeader: true,
              compact: true,
              icon: observed == true ? Glyph.planeTakeoff : Glyph.planeLanding,
              title: 'Airplane mode now',
              subtitle: switch (observed) {
                true
                    when snapshot?.transitionPending == true &&
                        !switchingNeedsHelp =>
                  'On · Change in progress',
                false
                    when snapshot?.transitionPending == true &&
                        !switchingNeedsHelp =>
                  'Off · Change in progress',
                true => 'On',
                false => 'Off',
                null => 'Status unknown',
              },
              children: [
                AlignedRow(
                  icon: observed == true
                      ? Glyph.planeTakeoff
                      : Glyph.planeLanding,
                  padding: settingsRowPadding,
                  title: 'Airplane mode',
                  subtitle: 'Change the current airplane mode setting.',
                  trailing: Semantics(
                    label: 'Airplane mode now',
                    child: SizedBox(
                      height: Space.touch,
                      child: Switch(
                        value: observed ?? false,
                        onChanged: canChange
                            ? (value) => _toggle('manual', value)
                            : null,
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
                        child: const Text('Keep on after session ends'),
                      ),
                    if (switchingNeedsHelp && !rootUnavailable)
                      TextButton(
                        style: systemLinkStyle,
                        onPressed: _openSystemSettings,
                        child: const Text(systemAirplaneSettingsLabel),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            SettingsGroup(
              roomyHeader: true,
              title: 'Automatic resume',
              icon: Glyph.refreshCw,
              subtitle: policy == null
                  ? null
                  : policy == InterruptionPolicy.manual
                  ? policy.label
                  : '${policy.label} · ${waitLabel(snapshot!.interruptionDelay)}',
              children: [
                AlignedRow(
                  icon: Glyph.refreshCw,
                  title: 'Automatic resume',
                  subtitle: switch (policy) {
                    null => null,
                    InterruptionPolicy.manual => policy.label,
                    _ =>
                      snapshot!.interruptionDelay == 0
                          ? 'When locked · Immediately'
                          : '${policy.label} · Wait at least ${snapshot.interruptionDelay} minutes',
                  },
                  trailing: const Icon(Glyph.chevronRight),
                  padding: settingsRowPadding,
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const AutomaticResumeScreen(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SettingsGroup(
              roomyHeader: true,
              title: 'Notifications',
              showSummaryWhenExpanded: false,
              icon: Glyph.bell,
              subtitle: notificationsBlocked
                  ? 'Blocked in Android settings'
                  : switch (selectedNotifications.length) {
                      0 when snapshot != null => 'All off',
                      3 when snapshot != null => 'All on',
                      final count when snapshot != null => '$count of 3 on',
                      _ => null,
                    },
              children: [
                for (final option in NotificationPreference.values) ...[
                  if (option != NotificationPreference.session) settingsDivider,
                  _notificationControl(snapshot, option),
                ],
                const _Detail(
                  'Turning notifications off doesn’t stop your schedules.',
                ),
                BlockedNotificationPreferences(
                  snapshot: snapshot,
                  openSettings: _busy ? null : _open,
                ),
              ],
            ),
            const SizedBox(height: 10),
            SettingsGroup(
              roomyHeader: true,
              title: 'Appearance',
              icon: Glyph.palette,
              subtitle:
                  '${appearance.palette.label} · ${switch (appearance.mode) {
                    ThemeMode.system => 'Follow system',
                    ThemeMode.light => 'Light',
                    ThemeMode.dark => 'Dark',
                  }}',
              children: const [AppearancePanel()],
            ),
            const SizedBox(height: 10),
            SettingsGroup(
              roomyHeader: true,
              title: 'Permissions',
              icon: Glyph.shieldCheck,
              subtitle: switch (snapshot?.essentialAccessReady) {
                true => 'Satisfied',
                false => 'Action needed',
                null when state.hasError => 'Not verified',
                _ => 'Checking access…',
              },
              keepOpen:
                  snapshot?.essentialAccessReady == false || state.hasError,
              children: [
                if (snapshot == null && state.hasError)
                  _helpAction(
                    Icons.refresh,
                    'Check permissions',
                    () => _run(
                      () => ref.read(scheduleProvider.notifier).refresh(),
                    ),
                  ),
                if (snapshot != null)
                  SwitchingMethodRow(snapshot, compact: true),
                if (snapshot != null && snapshot.method != SwitchingMethod.root)
                  ExperimentalAccess(snapshot, detailsOnly: true)
                else if (snapshot?.airplaneControlAccess !=
                    AirplaneControlAccess.ready)
                  AlignedRow(
                    title: 'Root access',
                    icon: Icons.security_outlined,
                    subtitle: AppConstants.rootAccessPurpose,
                    padding: settingsRowPadding,
                    details: [
                      Text(switch (snapshot?.airplaneControlAccess) {
                        AirplaneControlAccess.ready =>
                          'Granted · Switching verified',
                        AirplaneControlAccess.denied =>
                          'Denied. Check your root manager.',
                        AirplaneControlAccess.required => 'Not granted',
                        AirplaneControlAccess.unavailable =>
                          'Unavailable. Choose another switching method or check root access.',
                        AirplaneControlAccess.unsupported =>
                          'Granted · Switching unavailable',
                        AirplaneControlAccess.unverified
                            when root == 'authorized' =>
                          'Granted · Switching not verified',
                        AirplaneControlAccess.pending => 'Check pending',
                        _ => 'Not verified',
                      }, style: Theme.of(context).textTheme.labelLarge),
                      if (rootUnavailable)
                        TextButton(
                          style: inlineActionStyle,
                          onPressed: locked
                              ? null
                              : () => _toggle('requestRoot'),
                          child: Text(
                            root == 'unavailable'
                                ? 'Check root access'
                                : 'Allow root access',
                          ),
                        ),
                      if (root == 'authorized' &&
                          snapshot?.airplaneControlAccess !=
                              AirplaneControlAccess.ready)
                        TextButton(
                          style: inlineActionStyle,
                          onPressed: locked
                              ? null
                              : () => _toggle('diagnostic'),
                          child: const Text('Check airplane mode status'),
                        ),
                      if (rootUnavailable ||
                          snapshot?.airplaneControlAccess ==
                              AirplaneControlAccess.unsupported)
                        TextButton(
                          style: systemLinkStyle,
                          onPressed: _openSystemSettings,
                          child: const Text(systemAirplaneSettingsLabel),
                        ),
                    ],
                  ),
                settingsDivider,
                AlignedRow(
                  title: 'Alarms & reminders',
                  icon: Icons.alarm_outlined,
                  subtitle: snapshot?.exact == true
                      ? 'Granted'
                      : AppConstants.alarmsPurpose,
                  trailing: snapshot?.exact == true
                      ? Icon(
                          Glyph.circleCheck,
                          size: 20,
                          color: Signal.active.ink(
                            Theme.of(context).brightness,
                          ),
                        )
                      : const Icon(Glyph.chevronRight),
                  padding: settingsRowPadding,
                  onTap: _busy || snapshot == null
                      ? null
                      : () => _open('exactAlarmSettings'),
                  details: [
                    if (snapshot?.exact != true)
                      Text(switch (snapshot?.exact) {
                        true => 'Granted',
                        false => 'Not granted',
                        _ => 'Not verified',
                      }, style: Theme.of(context).textTheme.labelLarge),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            FutureBuilder<String?>(
              future: _version,
              builder: (context, version) => SettingsGroup(
                roomyHeader: true,
                subtitle: version.hasData ? 'Version ${version.data}' : null,
                title: 'Help & about',
                icon: Glyph.info,

                children: [
                  _helpAction(
                    Icons.open_in_new,
                    'Android airplane mode settings',
                    _openSystemSettings,
                  ),
                  settingsDivider,
                  if (snapshot?.method == SwitchingMethod.root) ...[
                    _helpAction(
                      Icons.security_outlined,
                      'Check root access',
                      locked || snapshot == null
                          ? null
                          : () => _toggle('requestRoot'),
                      description: 'Check whether Go Airplane has root access.',
                    ),
                    settingsDivider,
                  ],
                  _helpAction(
                    Icons.fact_check_outlined,
                    'Check airplane mode status',
                    locked || snapshot == null
                        ? null
                        : () => _toggle('diagnostic'),
                    description:
                        'Read the current setting without switching it.',
                  ),
                  settingsDivider,
                  _helpAction(
                    Icons.copy_outlined,
                    'Copy diagnostic report',
                    _busy ? null : _copyDiagnostics,
                    description:
                        'Copy details to share when reporting a problem.',
                  ),
                  settingsDivider,
                  _helpAction(
                    Icons.open_in_new,
                    'Release notes',
                    () => _open('releaseNotes'),
                  ),
                  settingsDivider,
                  _helpAction(
                    Icons.code,
                    'Source code',
                    () => _open('repository'),
                  ),
                  settingsDivider,
                  _helpAction(
                    Icons.bug_report_outlined,
                    'Report a problem',
                    () => _open('reportProblem'),
                  ),
                  settingsDivider,
                  _helpAction(
                    Icons.article_outlined,
                    'Open-source licenses',
                    () => showLicensePage(
                      context: context,
                      applicationName: AppConstants.appName,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _helpAction(
    IconData icon,
    String title,
    VoidCallback? onTap, {
    String? description,
  }) => AlignedRow(
    icon: icon,
    title: title,
    subtitle: description,
    padding: settingsRowPadding,
    trailing: const Icon(Glyph.chevronRight),
    onTap: onTap,
  );
}

class _Detail extends StatelessWidget {
  const _Detail(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: settingsRowPadding,
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
  );
}
