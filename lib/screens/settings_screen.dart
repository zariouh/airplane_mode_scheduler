import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/schedule_provider.dart';
import '../utils/constants.dart';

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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String method) =>
      _run(() => ref.read(schedulerServiceProvider).open(method));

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
        title: const Text('Keep airplane mode on?'),
        content: const Text(
          'The scheduler will stop trying to turn it off. You will need to turn it off yourself.',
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
      final message =
          operation['reason'] as String? ??
          (method == 'requestRoot'
              ? 'Root authorized.'
              : 'Airplane-mode state verified.');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  });

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(scheduleProvider).valueOrNull;
    final root = snapshot?.root;
    final observed = snapshot?.observed;
    final rootExplanation = switch (root) {
      'authorized' => 'Root is authorized.',
      'denied' => 'Root authorization was denied or revoked.',
      'available' =>
        'A root provider was detected. Authorize this app to automate airplane mode.',
      'unavailable' =>
        'No root provider detected. You can use Android’s airplane-mode settings.',
      _ => 'Checking root access.',
    };
    return ListView(
      children: [
        ListTile(
          leading: const Icon(Icons.security),
          title: const Text('Root access'),
          subtitle: Text(rootExplanation),
          trailing: TextButton(
            onPressed: _busy ? null : () => _toggle('requestRoot'),
            child: const Text('Authorize'),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.alarm),
          title: const Text('Alarms & reminders'),
          subtitle: Text(
            snapshot?.exact == true
                ? 'Exact alarms allowed'
                : 'Exact alarms need access',
          ),
          onTap: _busy ? null : () => _open('exactAlarmSettings'),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.airplanemode_active),
          title: const Text('Airplane mode'),
          subtitle: const Text(
            'Manual changes pause switching until the next ON or OFF boundary.',
          ),
          value: observed ?? false,
          onChanged:
              _busy ||
                  root != 'authorized' ||
                  observed == null ||
                  snapshot?.transitionPending == true
              ? null
              : (value) => _toggle('manual', value),
        ),
        if (snapshot?.restorationOwned == true && observed == true)
          ListTile(
            title: const Text('Keep airplane mode on'),
            subtitle: const Text('Take over from the scheduled session.'),
            onTap: _busy || snapshot?.transitionPending == true
                ? null
                : _confirmHandover,
          ),
        ListTile(
          title: const Text('Open Android airplane-mode settings'),
          trailing: const Icon(Icons.open_in_new),
          onTap: _busy ? null : () => _open('airplaneSettings'),
        ),
        ListTile(
          title: const Text('Check airplane-mode control'),
          subtitle: const Text('Read root access and the Android setting.'),
          onTap: _busy || root != 'authorized'
              ? null
              : () => _toggle('diagnostic'),
        ),
        ListTile(
          leading: const Icon(Icons.copy),
          title: const Text('Copy diagnostic report'),
          subtitle: const Text(
            'Copy recent alarm, command, and recovery events.',
          ),
          onTap: _busy ? null : _copyDiagnostics,
        ),
        SwitchListTile(
          secondary: const Icon(Icons.notifications_outlined),
          title: const Text('Schedule notifications'),
          subtitle: Text(
            snapshot?.notificationsAllowed == false
                ? 'Android notification access is off.'
                : 'See schedule outcomes and connectivity warnings.',
          ),
          value: snapshot?.notifications ?? false,
          onChanged: _busy || snapshot == null
              ? null
              : (enabled) => _run(() async {
                  final notifier = ref.read(scheduleProvider.notifier);
                  final service = ref.read(schedulerServiceProvider);
                  await notifier.update('notifications', {'enabled': enabled});
                  if (enabled && !snapshot.notificationsAllowed) {
                    await service.open('requestNotifications');
                    await notifier.refresh();
                  }
                }),
        ),
        const Divider(),
        ListTile(
          title: const Text('Open-source licenses'),
          onTap: () => showLicensePage(
            context: context,
            applicationName: AppConstants.appName,
          ),
        ),
      ],
    );
  }
}
