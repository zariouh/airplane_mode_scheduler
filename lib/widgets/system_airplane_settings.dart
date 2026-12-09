import 'package:flutter/material.dart';

import '../services/scheduler_service.dart';

const systemAirplaneSettingsLabel = 'Open system airplane-mode settings';

Future<void> openSystemAirplaneSettings(
  BuildContext context,
  SchedulerService service,
) async {
  try {
    await service.open('airplaneSettings');
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Use the airplane mode tile in Android Quick Settings.'),
      ),
    );
  }
}
