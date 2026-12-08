import 'package:flutter/material.dart';

import '../services/scheduler_service.dart';
import 'product_layout.dart';

enum NotificationPreference {
  session(
    'Session controls',
    'View and control a session from notifications.',
    Icons.pause_circle_outline,
    'sessionControls',
    'notificationSessionSettings',
  ),
  updates(
    'Start and end updates',
    'Get notified when a session starts or finishes.',
    Icons.event_available_outlined,
    'notifications',
    'notificationUpdateSettings',
  ),
  problems(
    'Problems needing attention',
    'Get notified when scheduling needs your attention.',
    Icons.info_outline,
    'problemNotifications',
    'notificationProblemSettings',
  );

  const NotificationPreference(
    this.title,
    this.description,
    this.icon,
    this.method,
    this.settings,
  );
  final String title;
  final String description;
  final IconData icon;
  final String method;
  final String settings;

  bool selected(SchedulerSnapshot? snapshot) => switch (this) {
    session => snapshot?.sessionControls == true,
    updates => snapshot?.notifications == true,
    problems => snapshot?.problemNotifications == true,
  };

  bool allowed(SchedulerSnapshot snapshot) => switch (this) {
    session => snapshot.sessionNotificationsAllowed,
    updates => snapshot.scheduleNotificationsAllowed,
    problems => snapshot.problemNotificationsAllowed,
  };
}

class BlockedNotificationPreferences extends StatelessWidget {
  const BlockedNotificationPreferences({
    super.key,
    required this.snapshot,
    required this.openSettings,
  });

  final SchedulerSnapshot? snapshot;
  final ValueChanged<String>? openSettings;

  @override
  Widget build(BuildContext context) {
    final current = snapshot;
    if (current == null) return const SizedBox.shrink();
    final selected = NotificationPreference.values.where(
      (option) => option.selected(current),
    );
    if (selected.isEmpty) return const SizedBox.shrink();
    if (!current.notificationsAllowed) {
      return _guidance(
        context,
        'Notifications are blocked',
        'Allow notifications in Android Settings to use your selections.',
        'notificationSettings',
      );
    }
    final blocked = selected.where((option) => !option.allowed(current));
    if (blocked.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final option in blocked)
          _guidance(
            context,
            '${option.title} · Blocked by Android',
            'Allow this channel in Android Settings.',
            option.settings,
          ),
      ],
    );
  }

  Widget _guidance(
    BuildContext context,
    String title,
    String message,
    String settings,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(indent: Space.panel, endIndent: Space.panel),
      Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.panel,
          Space.row,
          Space.panel,
          0,
        ),
        child: Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: Space.xs),
              Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              TextButton(
                style: inlineActionStyle,
                onPressed: openSettings == null
                    ? null
                    : () => openSettings!(settings),
                child: const Text('Open notification settings'),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}
