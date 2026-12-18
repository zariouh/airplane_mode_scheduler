import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/theme.dart';
import '../providers/schedule_provider.dart';
import '../utils/format_transition.dart';
import '../widgets/empty_state.dart';
import '../widgets/product_layout.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  late Future<List<Object?>> _history;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _history = _load('history');
  }

  Future<List<Object?>> _load(String method) async {
    final result = await ref.read(schedulerServiceProvider).call(method);
    return result['entries'] as List<Object?>;
  }

  Future<void> _clear() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Clear history?'),
          content: const Text(
            'This removes recent activity. Your schedules stay in place.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: destructiveButtonStyle(
                Theme.of(context).colorScheme,
                filled: true,
              ),
              child: const Text('Clear history'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        final clear = _load('clearHistory');
        setState(() => _history = clear);
        await clear;
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('History cleared.')));
        }
      }
    } catch (_) {
      // The FutureBuilder presents the same error and a retry action.
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(scheduleProvider, (_, _) {
      if (!_clearing) setState(() => _history = _load('history'));
    });
    return FutureBuilder(
      future: _history,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return PageList(
            children: [
              EmptyState(
                icon: Icons.error_outline,
                title: 'History couldn’t load',
                message: 'Try loading your recent activity again.',
                action: TextButton(
                  onPressed: () => setState(() => _history = _load('history')),
                  child: const Text('Try again'),
                ),
              ),
            ],
          );
        }
        final history = snapshot.data;
        if (history == null) {
          return const Center(
            child: CircularProgressIndicator(semanticsLabel: 'Loading history'),
          );
        }
        if (history.isEmpty) {
          return const PageList(
            children: [
              EmptyState(
                icon: Icons.history,
                title: 'No activity yet',
                message: 'Scheduled and manual changes will appear here.',
              ),
            ],
          );
        }
        return PageList(
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: _clearing ? null : _clear,
                style: destructiveButtonStyle(Theme.of(context).colorScheme),
                child: const Text('Clear history'),
              ),
            ),
            const SizedBox(height: Space.sm),
            for (final item in history)
              if (item is Map)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.sm),
                  child: _HistoryEntry(
                    key: ValueKey(item['id'] ?? item),
                    entry: item,
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _HistoryEntry extends StatefulWidget {
  const _HistoryEntry({super.key, required this.entry});

  final Map entry;

  @override
  State<_HistoryEntry> createState() => _HistoryEntryState();
}

class _HistoryEntryState extends State<_HistoryEntry> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final target = entry['enable'] == 1 ? 'on' : 'off';
    final temporary = switch (entry['source']) {
      'quick start' => 'Quick session start requested',
      'quick extend' => 'Quick session extension saved',
      'quick end' => 'Quick session end requested',
      'quick complete' => 'Quick session completed',
      'exception skip' => 'Schedule occurrence skipped',
      'exception delay' => 'Schedule start delayed',
      'exception undo' => 'Temporary change undone',
      _ => null,
    };
    final title =
        temporary ??
        switch (entry['outcome']) {
          'success' => 'Airplane mode turned $target',
          'skipped' => 'No change needed',
          _ => 'Couldn’t confirm airplane mode $target',
        };
    final recorded = formatTransition(
      context,
      DateTime.fromMillisecondsSinceEpoch(entry['executedAt'] as int),
      relative: true,
    );
    final source = switch (entry['source']) {
      'alarm' => 'Scheduled change',
      'manual' => 'Manual change',
      'external resume' => 'Session resumed',
      'restoration alarm' || 'restoration retry' => 'Automatic restoration',
      _ => 'Schedule check',
    };
    final name = entry['scheduleName'] as String?;
    return Panel(
      onTap: () => setState(() => _expanded = !_expanded),
      child: AlignedRow(
        iconColor: switch (entry['outcome']) {
          'success' => Signal.active.ink(Theme.of(context).brightness),
          'skipped' => Theme.of(context).colorScheme.onSurfaceVariant,
          _ => Theme.of(context).colorScheme.error,
        },
        icon: switch (entry['outcome']) {
          'success' =>
            entry['enable'] == 1
                ? Icons.airplanemode_active
                : Icons.airplanemode_inactive,
          'skipped' => Icons.info_outline,
          _ => Icons.warning_amber_outlined,
        },
        title: title,
        subtitle: name == null ? '$source · $recorded' : '$name · $recorded',
        trailing: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
        details: [
          if (_expanded) ...[
            if (name != null && temporary == null) Text(source),
            if (entry['scheduledAt'] case final int timestamp)
              Text(
                'Scheduled for ${formatTransition(context, DateTime.fromMillisecondsSinceEpoch(timestamp), relative: true)}',
              ),
            if (temporary == null)
              Text(switch (entry['observed']) {
                0 => 'Android reported airplane mode off.',
                1 => 'Android reported airplane mode on.',
                _ => 'Android did not confirm the setting.',
              }),
            if (entry['reason'] case final String reason)
              Text(reason, style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}
