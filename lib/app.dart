import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'providers/schedule_provider.dart';
import 'utils/constants.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'design/appearance.dart';
import 'design/theme.dart';

final initialSetupStage = Provider<SetupStage>((_) => SetupStage.complete);

class AirplaneModeSchedulerApp extends ConsumerStatefulWidget {
  const AirplaneModeSchedulerApp({super.key});

  @override
  ConsumerState<AirplaneModeSchedulerApp> createState() =>
      _AirplaneModeSchedulerAppState();
}

class _AirplaneModeSchedulerAppState
    extends ConsumerState<AirplaneModeSchedulerApp> {
  late SetupStage _setup;
  late final AppLifecycleListener _lifecycle;
  bool _leftForeground = false;

  @override
  void initState() {
    super.initState();
    _setup = ref.read(initialSetupStage);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) {
          if (_leftForeground) {
            unawaited(
              ref
                  .read(scheduleProvider.notifier)
                  .refresh(afterExternalChange: true),
            );
          }
          _leftForeground = false;
        } else if (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) {
          _leftForeground = true;
        }
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _finishFirstSetup(SetupStage stage) async {
    await ref.read(schedulerServiceProvider).call('saveSetupStage', {
      'stage': stage.name,
    });
    if (mounted) setState(() => _setup = stage);
  }

  @override
  Widget build(BuildContext context) {
    final clock = ref.watch(clockFormatProvider);
    final appearance = ref.watch(appearanceProvider);
    final brightness = switch (appearance.mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
    return MaterialApp(
      title: AppConstants.appName,
      builder: (context, child) => clock == null
          ? child!
          : MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(alwaysUse24HourFormat: clock),
              child: child!,
            ),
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
      theme: productTheme(appearance.palette, brightness),
      themeAnimationDuration:
          MediaQuery.maybeDisableAnimationsOf(context) == true
          ? Duration.zero
          : const Duration(milliseconds: 180),
      home: _setup.finished
          ? const HomeScreen()
          : OnboardingScreen(onFinished: _finishFirstSetup),
    );
  }
}
