import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'theme.dart';

typedef Appearance = ({Palette palette, ThemeMode mode});
const defaultAppearance = (palette: Palette.violet, mode: ThemeMode.system);
const _key = 'appearance.v1';

Future<Appearance> readAppearance() async {
  final parts = (await SharedPreferencesAsync().getString(_key))?.split('/');
  if (parts == null || parts.length != 2) return defaultAppearance;
  return (
    palette: Palette.values.asNameMap()[parts.first] ?? Palette.violet,
    mode: ThemeMode.values.asNameMap()[parts.last] ?? ThemeMode.system,
  );
}

Future<void> syncSplashBrightness(ThemeMode mode) async {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await const MethodChannel(
      'com.airplane.scheduler/scheduler',
    ).invokeMethod<void>('syncAppearanceBrightness', mode.name);
  } on PlatformException {
    // The native starting window still follows Android's configuration.
  } on MissingPluginException {
    // Flutter-only tests and other targets can use the saved Flutter theme.
  }
}

final initialAppearance = Provider<Appearance>((_) => defaultAppearance);
final appearanceProvider = NotifierProvider<AppearanceController, Appearance>(
  AppearanceController.new,
);

class AppearanceController extends Notifier<Appearance> {
  Future<void> _queue = Future.value();
  late Appearance _saved;
  int _revision = 0;
  @override
  Appearance build() => _saved = ref.read(initialAppearance);

  Future<void> select({Palette? palette, ThemeMode? mode}) {
    final next = (palette: palette ?? state.palette, mode: mode ?? state.mode);
    if (state == next) return _queue;
    final revision = ++_revision;
    state = next;
    final write = _queue.then((_) async {
      await SharedPreferencesAsync().setString(
        _key,
        '${next.palette.name}/${next.mode.name}',
      );
      final brightnessChanged = _saved.mode != next.mode;
      _saved = next;
      if (brightnessChanged) unawaited(syncSplashBrightness(next.mode));
    });
    _queue = write.catchError((Object _) {
      if (_revision == revision) state = _saved;
    });
    return write;
  }
}

// Leave the device format in control until the user chooses an override.
const _clockKey = 'use24HourClock.v1';
Future<bool?> readClockFormat() async {
  try {
    return await SharedPreferencesAsync().getBool(_clockKey);
  } on PlatformException {
    return null;
  }
}

final initialClockFormat = Provider<bool?>((_) => null);
final clockFormatProvider = NotifierProvider<ClockFormat, bool?>(
  ClockFormat.new,
);

class ClockFormat extends Notifier<bool?> {
  @override
  bool? build() => ref.read(initialClockFormat);

  Future<void> select(bool value) async {
    await SharedPreferencesAsync().setBool(_clockKey, value);
    state = value;
  }
}
