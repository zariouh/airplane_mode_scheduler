import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/schedule_provider.dart';
import '../utils/format_transition.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  late Future<List<Object?>> _history;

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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear execution history?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => _history = _load('clearHistory'));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(scheduleProvider, (_, _) {
      setState(() => _history = _load('history'));
    });
    return FutureBuilder(
      future: _history,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() => _history = _load('history')),
              child: const Text('Retry loading history'),
            ),
          );
        }
        final history = snapshot.data;
        if (history == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (history.isEmpty) {
          return const Center(child: Text('No execution history yet.'));
        }
        return ListView.builder(
          itemCount: history.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _clear,
                  child: const Text('Clear history'),
                ),
              );
            }
            final entry = history[index - 1]! as Map;
            final title = entry['enable'] == 1 ? 'Turn ON' : 'Turn OFF';
            final observed = switch (entry['observed']) {
              0 => 'OFF',
              1 => 'ON',
              _ => 'unknown',
            };
            final details = [
              if (entry['scheduleName'] case final String name) name,
              '${entry['outcome']} · ${entry['source']} · observed $observed',
              if (entry['scheduledAt'] case final int timestamp)
                'Scheduled ${formatTransition(context, DateTime.fromMillisecondsSinceEpoch(timestamp))}',
              'Executed ${formatTransition(context, DateTime.fromMillisecondsSinceEpoch(entry['executedAt'] as int))}',
              if (entry['reason'] case final String reason) reason,
            ];
            return ListTile(
              title: Text(title),
              subtitle: Text(details.join('\n')),
            );
          },
        );
      },
    );
  }
}
