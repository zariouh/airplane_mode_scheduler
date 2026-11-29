import 'package:flutter/material.dart';

import 'product_layout.dart';

class QuickSleepCard extends StatelessWidget {
  const QuickSleepCard({super.key, required this.onTap, required this.saved});

  final VoidCallback? onTap;
  final bool saved;

  @override
  Widget build(BuildContext context) {
    final start = const TimeOfDay(hour: 22, minute: 0).format(context);
    final end = const TimeOfDay(hour: 7, minute: 0).format(context);
    return Material(
      color: Colors.transparent,
      child: AlignedRow(
        icon: Icons.nights_stay_outlined,
        onTap: onTap,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.panel,
          vertical: Space.xs,
        ),
        title: 'Quick Sleep',
        subtitle: saved
            ? 'Use your saved bedtime schedule'
            : 'Every day, $start – $end next day',
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}
