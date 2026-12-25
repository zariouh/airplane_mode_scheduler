import '../design/glyph.dart';
import '../models/schedule_model.dart';
import '../design/theme.dart';
import 'dialog_heading.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import 'product_layout.dart';
import 'settings_group.dart';
import 'settings_picker.dart';
import 'system_airplane_settings.dart';

class SwitchingMethodRow extends ConsumerWidget {
  const SwitchingMethodRow(this.snapshot, {super.key, this.compact = false});
  final bool compact;
  final SchedulerSnapshot snapshot;

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final selected = await showDialog<SwitchingMethod>(
      context: context,
      builder: (_) => SettingsPicker(
        title: 'Switching method',
        options: SwitchingMethod.values,
        selected: snapshot.method,
        label: (method) => method.label,
        description: (method) =>
            method == SwitchingMethod.assistant &&
                snapshot.schedules.any(
                  (s) =>
                      s.wifiStart != WifiChoice.system ||
                      s.wifiEnd != WifiChoice.system,
                )
            ? '${method.description} Saved Wi-Fi choices won’t run.'
            : method.description,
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
        builder: (context) => DecisionDialog(
          title: 'Use ${selected.label}?',
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                selected == SwitchingMethod.assistant
                    ? 'This replaces your current digital assistant. Go Airplane does not listen to you or read your screen.'
                    : 'Nightzuku needs to be running. You may need to start it again after restarting your phone.',
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Glyph.info,
                      color: Theme.of(context).colorScheme.primary,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'If access is lost, airplane mode may stay on. Turn it off in Quick Settings.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ],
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
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    if (compact) {
      return TonalInkWell(
        onTap: () => _choose(context, ref),
        child: Padding(
          padding: settingsRowPadding,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Switching method',
                      style: AppTypography.body.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 7,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(snapshot.method.label, style: AppTypography.title),
                        if (snapshot.method != SwitchingMethod.root)
                          const ExperimentalBadge(),
                      ],
                    ),
                    if (snapshot.airplaneControlAccess ==
                        AirplaneControlAccess.ready) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Access granted',
                        style: AppTypography.meta.copyWith(
                          color: Signal.active.ink(colors.brightness),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Glyph.chevronRight,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      );
    }
    return AlignedRow(
      title: 'Switching method',
      icon: Icons.swap_horiz_rounded,
      padding: settingsRowPadding,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _choose(context, ref),
    );
  }
}

class ExperimentalAccess extends ConsumerWidget {
  const ExperimentalAccess(
    this.snapshot, {
    super.key,
    this.detailsOnly = false,
  });
  final bool detailsOnly;
  final SchedulerSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assistant = snapshot.method == SwitchingMethod.assistant;
    final status = snapshot.methodStatus;
    final help = switch (status) {
      'ready' => 'Access granted',
      'unsupported' => 'This phone doesn’t support this method.',
      'untrusted' =>
        'Use the official Nightzuku apps and start the non-root server.',
      'stub' =>
        'Install the Nightzuku compatibility stub, then open Nightzuku.',
      'missing' =>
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
    final links = <Widget>[
      if (assistant && status != 'unsupported')
        link('Open default apps', 'assistantSettings')
      else if (status == 'permission')
        link('Allow access', 'nightPermission')
      else if (status == 'offline')
        link('Open Nightzuku', 'nightOpen')
      else if (status != 'ready' && status != 'unsupported')
        link('Get Nightzuku and stub', 'nightDownload'),
      if (status != 'ready')
        link(systemAirplaneSettingsLabel, 'airplaneSettings'),
    ];
    if (detailsOnly) {
      if (links.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: settingsRowPadding.copyWith(top: 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [if (status != 'ready') Text(help), ...links],
        ),
      );
    }
    return AlignedRow(
      title: snapshot.method.label,
      titlePill: const ExperimentalBadge(),
      icon: assistant ? Icons.assistant_outlined : Icons.verified_user_outlined,
      subtitle: help,
      padding: settingsRowPadding,
      details: links,
    );
  }
}
