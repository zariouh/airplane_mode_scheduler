import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'design/appearance.dart';
import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Manrope',
    ], await rootBundle.loadString('assets/fonts/OFL-Manrope.txt'));
  });
  var appearance = defaultAppearance;
  try {
    appearance = await readAppearance();
  } on PlatformException {
    // Scheduling remains available if the platform preference store cannot open.
  }
  runApp(
    ProviderScope(
      overrides: [initialAppearance.overrideWithValue(appearance)],
      child: const AirplaneModeSchedulerApp(),
    ),
  );
}
