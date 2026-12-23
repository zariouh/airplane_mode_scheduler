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
      'Roboto',
    ], await rootBundle.loadString('assets/fonts/OFL-Roboto.txt'));
    yield LicenseEntryWithLineBreaks([
      'Lucide',
    ], await rootBundle.loadString('assets/fonts/LICENSE-Lucide.txt'));
  });
  const service = SchedulerService();
  final schedules = ScheduleNotifier(service);
  final clockFormat = readClockFormat();
  final appearanceFuture = _savedAppearance();
  final stage = await _savedStage(service);
  final appearance = await appearanceFuture;
  final clock = await clockFormat;
  runApp(
    ProviderScope(
      overrides: [
        initialClockFormat.overrideWithValue(clock),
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
