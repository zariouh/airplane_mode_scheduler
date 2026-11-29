import 'package:flutter/material.dart';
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
      _saved = next;
    });
    _queue = write.catchError((Object _) {
      if (_revision == revision) state = _saved;
    });
    return write;
  }
}
