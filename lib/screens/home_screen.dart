import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../models/schedule_model.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../utils/format_transition.dart';
import '../widgets/bottom_nav_bar.dart';
import '../widgets/empty_state.dart';
import '../widgets/quick_sleep_card.dart';
import '../widgets/schedule_card.dart';
import 'add_schedule_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final AppLifecycleListener _lifecycle;
  int _tab = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    unawaited(ref.read(scheduleProvider.notifier).refresh());
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(scheduleProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(['Schedules', 'History', 'Settings'][_tab]),
        actions: [
          if (_tab == 0)
            IconButton(
              tooltip: 'Refresh schedules',
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: switch (_tab) {
        1 => const HistoryScreen(),
        2 => const SettingsScreen(),
        _ => snapshot.when(
          data: _schedules,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: TextButton(
              onPressed: _refresh,
              child: const Text('Retry loading schedules'),
            ),
          ),
        ),
      },
      floatingActionButton: _tab == 0
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : () => _edit(),
              icon: const Icon(LucideIcons.plus),
              label: const Text('New Schedule'),
            )
          : null,
      bottomNavigationBar: BottomNavBar(
        currentIndex: _tab,
        onTap: (index) => setState(() => _tab = index),
      ),
    );
  }

  Widget _schedules(SchedulerSnapshot snapshot) {
    final observed = snapshot.observed;
    return ListView(
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        ListTile(
          leading: Icon(
            observed == true
                ? Icons.airplanemode_active
                : Icons.airplanemode_inactive,
          ),
          title: Text(
            observed == null
                ? 'Airplane mode unknown'
                : 'Airplane mode ${observed ? 'on' : 'off'}',
          ),
          subtitle: Text(
            'Next ON  ${formatTransition(context, snapshot.nextOn)}\n'
            'Next OFF  ${formatTransition(context, snapshot.nextOff)}',
          ),
        ),
        if (snapshot.manualUntil case final until?)
          ListTile(
            leading: const Icon(Icons.pan_tool_outlined),
            title: const Text('Manual override'),
            subtitle: Text('Until ${formatTransition(context, until)}'),
          ),
        if (snapshot.restorationFailed)
          const ListTile(
            leading: Icon(Icons.warning_amber),
            title: Text('Connectivity restoration needs attention'),
            subtitle: Text(
              'Check airplane mode and turn it off in Android Settings if needed.',
            ),
          ),
        if (snapshot.root != 'authorized' || !snapshot.exact)
          ListTile(
            leading: const Icon(Icons.settings),
            title: const Text('Automatic switching needs setup'),
            subtitle: Text(
              snapshot.root != 'authorized'
                  ? 'Root authorization is required. Android airplane-mode settings are available without it.'
                  : 'Allow Alarms & reminders to register exact transitions.',
            ),
            onTap: () => setState(() => _tab = 2),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: QuickSleepCard(
            onTap: () {
              if (!_busy) unawaited(_change('quickSleep'));
            },
          ),
        ),
        if (snapshot.schedules.isEmpty) const EmptyState(),
        for (final schedule in snapshot.schedules)
          ScheduleCard(
            key: ValueKey(schedule.id),
            schedule: schedule,
            status: snapshot.statusOf(schedule.id),
            onToggle: (enabled) {
              if (!_busy) {
                unawaited(_change('setEnabled', schedule.id, enabled));
              }
            },
            onEdit: () {
              if (!_busy) unawaited(_edit(schedule));
            },
            onDelete: () {
              if (!_busy) unawaited(_delete(schedule));
            },
          ),
      ],
    );
  }

  Future<void> _edit([Schedule? schedule]) async {
    final savedId = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => AddScheduleScreen(schedule: schedule)),
    );
    if (mounted && savedId != null) _showStatus(savedId);
  }

  Future<void> _delete(Schedule schedule) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${schedule.name}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && !_busy) {
      await _change('deleteSchedule', schedule.id);
    }
  }

  Future<void> _change(String method, [String? id, bool? enabled]) async {
    setState(() => _busy = true);
    try {
      final result = await ref.read(scheduleProvider.notifier).update(method, {
        'id': id,
        'enabled': enabled,
      });
      if (mounted) {
        if (method == 'deleteSchedule') {
          final message = result['outcome'] == 'success'
              ? 'Schedule deleted.'
              : 'Schedule deleted. Check the status of remaining schedules.';
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        } else {
          _showStatus((result['savedId'] as String?) ?? id!);
        }
      }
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

  void _showStatus(String id) {
    final snapshot = ref.read(scheduleProvider).valueOrNull;
    final status = snapshot?.statusOf(id);
    final message = switch (status) {
      ScheduleStatus.active || ScheduleStatus.armed => 'Schedule registered.',
      ScheduleStatus.inactive => 'Schedule saved and disabled.',
      ScheduleStatus.unsupported =>
        'Schedule saved. Authorize root to automate it.',
      ScheduleStatus.pending =>
        'Schedule saved. Allow Alarms & reminders to activate it.',
      _ =>
        snapshot?.operationReason ??
            'Schedule saved. Alarm registration or execution needs attention.',
    };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
