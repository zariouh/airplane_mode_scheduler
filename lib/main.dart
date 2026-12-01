import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'design/appearance.dart';
import 'app.dart';
import 'providers/schedule_provider.dart';
import 'screens/onboarding_screen.dart';
import 'services/scheduler_service.dart';

Future<Appearance> _savedAppearance() async {
  try {
    return await readAppearance();
  } on PlatformException {
    return defaultAppearance;
  }
}

Future<SetupStage> _savedStage(SchedulerService service) async {
  try {
    final response = await service.call('readSetupStage');
    return SetupStage.parse(response['stage'] as String?);
  } on PlatformException {
    // A launch metadata failure should not interrupt access to schedules.
    return SetupStage.complete;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Manrope',
    ], await rootBundle.loadString('assets/fonts/OFL-Manrope.txt'));
  });
  const service = SchedulerService();
  final schedules = ScheduleNotifier(service);
  final appearanceFuture = _savedAppearance();
  final stage = await _savedStage(service);
  final appearance = await appearanceFuture;
  runApp(
    ProviderScope(
      overrides: [
        initialAppearance.overrideWithValue(appearance),
        initialSetupStage.overrideWithValue(stage),
        scheduleProvider.overrideWith((_) => schedules),
      ],
      child: const AirplaneModeSchedulerApp(),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => syncSplashBrightness(appearance.mode),
  );
}
