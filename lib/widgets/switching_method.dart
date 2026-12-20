import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import 'product_layout.dart';
import 'settings_group.dart';
import 'settings_picker.dart';
import 'system_airplane_settings.dart';

class SwitchingMethodRow extends ConsumerWidget {
  const SwitchingMethodRow(this.snapshot, {super.key});
  final SchedulerSnapshot snapshot;

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final selected = await showDialog<SwitchingMethod>(
      context: context,
      builder: (_) => SettingsPicker(
        title: 'Switching method',
        icon: Icons.swap_horiz_rounded,
        options: SwitchingMethod.values,
        selected: snapshot.method,
        label: (method) => method.label,
        description: (method) => method.description,
        experimental: (method) => method != SwitchingMethod.root,
      ),
    );
    if (!context.mounted || selected == null || selected == snapshot.method) {
      return;
    }
    if (snapshot.scheduleWantsOn ||
        snapshot.restorationOwned ||
        snapshot.transitionPending) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Finish the current session before changing switching methods.',
          ),
        ),
      );
      return;
    }
    if (snapshot.method == SwitchingMethod.assistant &&
        snapshot.methodStatus == 'ready') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose another assistant in Android settings first.'),
        ),
      );
      return;
    }
    if (selected != SwitchingMethod.root) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text('Use ${selected.label}?'),
          content: Text(
            [
              if (selected == SwitchingMethod.assistant)
                'Choosing Go Airplane replaces your current assistant. It offers airplane mode shortcuts without listening or reading your screen.'
              else
                'Nightzuku needs to be running. You may need to start it again after restarting your phone.',
              'If access is lost, airplane mode may stay on. You can turn it off in Quick Settings.',
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (!context.mounted || accepted != true) return;
    }
    try {
      await ref.read(scheduleProvider.notifier).update('selectSwitching', {
        'method': selected.name,
      });
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Couldn’t change switching method. Check Permissions.',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => AlignedRow(
    title: 'Switching method',
    icon: Icons.swap_horiz_rounded,
    padding: settingsRowPadding,
    trailing: const Icon(Icons.chevron_right),
    onTap: () => _choose(context, ref),
  );
}

class ExperimentalAccess extends ConsumerWidget {
  const ExperimentalAccess(this.snapshot, {super.key});
  final SchedulerSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assistant = snapshot.method == SwitchingMethod.assistant;
    final status = snapshot.methodStatus;
    final help = switch (status) {
      'ready' => 'Authorized · Available',
      'unsupported' => 'This phone doesn’t support this method.',
      'untrusted' =>
        'Check the official Nightzuku apps and use the non-root server.',
      'missing' || 'stub' =>
        'Install Nightzuku and its Shizuku compatibility stub. Start Nightzuku, then allow Go Airplane.',
      'permission' when assistant =>
        'In Default apps, choose Go Airplane as your digital assistant. This replaces your current assistant.',
      'permission' => 'Allow Go Airplane in Nightzuku.',
      _ when assistant =>
        'Assistant unavailable. Check your default assistant.',
      _ => 'Start Nightzuku, then return here to check access.',
    };
    Future<void> open(String name) async {
      try {
        await ref.read(schedulerServiceProvider).open(name);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Couldn’t open setup. Check access in Android settings.',
              ),
            ),
          );
        }
      }
    }

    Widget link(String label, String action) => TextButton(
      style: TextButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: EdgeInsets.zero,
        minimumSize: const Size(48, 48),
      ),
      onPressed: () => open(action),
      child: Text(label),
    );
    return AlignedRow(
      title: snapshot.method.label,
      titlePill: const ExperimentalBadge(),
      icon: assistant ? Icons.assistant_outlined : Icons.verified_user_outlined,
      subtitle: help,
      padding: settingsRowPadding,
      details: [
        if (assistant)
          link('Open default apps', 'assistantSettings')
        else if (status == 'permission')
          link('Allow access', 'nightPermission')
        else if (status != 'ready' && status != 'unsupported')
          link('Get Nightzuku and stub', 'nightDownload'),
        if (status != 'ready')
          link(systemAirplaneSettingsLabel, 'airplaneSettings'),
      ],
    );
  }
}
