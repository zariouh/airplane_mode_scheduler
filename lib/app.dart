import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens/home_screen.dart';
import 'utils/constants.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'design/appearance.dart';
import 'design/theme.dart';

class AirplaneModeSchedulerApp extends ConsumerWidget {
  const AirplaneModeSchedulerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(appearanceProvider);
    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: kMaterialSupportedLanguages.map(Locale.new).toList(),
      localeListResolutionCallback: (preferred, _) {
        for (final locale in preferred ?? const <Locale>[]) {
          if (kMaterialSupportedLanguages.contains(locale.languageCode)) {
            return locale;
          }
        }
        return const Locale('en');
      },
      theme: productTheme(appearance.palette, Brightness.light),
      darkTheme: productTheme(appearance.palette, Brightness.dark),
      themeMode: appearance.mode,
      themeAnimationDuration:
          MediaQuery.maybeDisableAnimationsOf(context) == true
          ? Duration.zero
          : const Duration(milliseconds: 180),
      home: const HomeScreen(),
    );
  }
}
