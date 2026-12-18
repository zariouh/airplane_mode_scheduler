import 'dart:io';
import 'dart:ui' as ui;
import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';

final today = DateTime.now();
final end = DateTime(today.year, today.month, today.day + 1, 7);
final next = DateTime(today.year, today.month, today.day + 1, 22);
final nextEnd = DateTime(today.year, today.month, today.day + 2, 7);

Map<String, Object?> row(
  String id,
  String name, {
  bool enabled = true,
  bool overnight = true,
}) => {
  'id': id,
  'name': name,
  'description': id == 'work' ? 'Afternoon time away from my phone' : '',
  'enableTime': id == 'weekend'
      ? '{"hour":9,"minute":30}'
      : overnight
      ? '{"hour":22,"minute":0}'
      : '{"hour":14,"minute":0}',
  'disableTime': id == 'weekend'
      ? '{"hour":10,"minute":0}'
      : overnight
      ? '{"hour":7,"minute":0}'
      : '{"hour":14,"minute":30}',
  'daysOfWeek': id == 'weekend'
      ? '[false,false,false,false,false,true,true]'
      : overnight
      ? '[true,true,true,true,true,true,true]'
      : '[true,true,true,true,true,false,false]',
  'isEnabled': enabled ? 1 : 0,
  'createdAt': '2026-04-03T16:00:00.000',
};

Map<Object?, Object?> state(String scenario) {
  final active = {
    'active',
    'paused',
    'manual-pause',
    'recovery-pause',
    'paused-24h',
    'pending',
    'pending-unknown',
    'stalled',
    'recovery',
    'overlap',
  }.contains(scenario);
  final empty = scenario == 'empty';
  final multiple = scenario == 'multiple';
  return {
    'interruptionPolicy': 'manual',
    'interruptionDelay': 15,
    'schedules': empty
        ? []
        : [
            row(
              'sleep',
              scenario == 'long'
                  ? 'Evening reading and a quiet night before the early train'
                  : 'Evening wind-down',
            ),
            if (scenario == 'long')
              {
                ...row('work', 'A long note'),
                'description':
                    'A quiet afternoon to read, rest, and prepare for the week. This longer note remains available in the schedule editor.',
              },
            if (scenario == 'overlap')
              {
                ...row('overlap', 'Quiet hours'),
                'enableTime': '{"hour":23,"minute":0}',
                'disableTime': '{"hour":6,"minute":30}',
              },
            if (multiple) row('work', 'Focus time', overnight: false),
            if (multiple)
              row(
                'weekend',
                'Weekend mornings',
                enabled: false,
                overnight: false,
              ),
          ],
    'statuses': empty
        ? {}
        : {
            'sleep': active ? 'active' : 'armed',
            if (scenario == 'overlap') 'overlap': 'active',
            if (scenario == 'long') 'work': 'armed',
            if (multiple) 'work': 'armed',
            if (multiple) 'weekend': 'inactive',
          },
    'root': scenario == 'denied'
        ? 'denied'
        : empty
        ? 'unavailable'
        : 'authorized',
    'exact': !empty,
    'observed': switch (scenario) {
      'unknown' || 'pending-unknown' => null,
      'active' || 'overlap' || 'recovery' || 'stalled' || 'independent' => true,
      _ => false,
    },
    'scheduleWantsOn': active,
    'activeScheduleIds': active ? ['sleep'] : [],
    'nextOn': empty ? null : next.millisecondsSinceEpoch,
    'nextOff': empty ? null : (active ? end : nextEnd).millisecondsSinceEpoch,
    'nextSessionEnd': empty ? null : nextEnd.millisecondsSinceEpoch,
    'restorationOwned':
        active && scenario != 'manual-pause' && scenario != 'recovery-pause',
    'manualUntil': switch (scenario) {
      'paused' ||
      'manual-pause' ||
      'recovery-pause' ||
      'paused-24h' => end.millisecondsSinceEpoch,
      _ => null,
    },
    'overrideReason': switch (scenario) {
      'manual-pause' => 'manual_off',
      'recovery-pause' => 'recovery',
      'paused' || 'paused-24h' => 'android_off',
      _ => null,
    },
    'transitionPending': const {
      'pending',
      'pending-unknown',
      'stalled',
    }.contains(scenario),
    'commandPhase': switch (scenario) {
      'pending' || 'pending-unknown' => 'running',
      'stalled' => 'stalled',
      _ => null,
    },
    'commandTarget': scenario.startsWith('pending'),
    'restorationFailed': scenario == 'recovery' || scenario == 'stalled',
    'notifications': true,
    'notificationsAllowed': true,
  };
}

class FixtureService extends SchedulerService {
  const FixtureService(this.data);
  final Map<Object?, Object?> data;
  @override
  Stream<SchedulerSnapshot> get updates => const Stream.empty();
  @override
  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (method == 'history') {
      return {
        'entries': [
          {
            'enable': 0,
            'observed': 0,
            'outcome': 'success',
            'source': 'restoration alarm',
            'executedAt': today
                .subtract(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'scheduleName': 'Evening wind-down',
          },
          {
            'enable': 1,
            'observed': 1,
            'outcome': 'success',
            'source': 'alarm',
            'executedAt': today
                .subtract(const Duration(hours: 9))
                .millisecondsSinceEpoch,
            'scheduleName': 'Evening wind-down',
          },
          {
            'enable': 0,
            'observed': 1,
            'outcome': 'failed',
            'source': 'restoration retry',
            'reason': 'Previous root command is still running',
            'executedAt': today
                .subtract(const Duration(days: 1))
                .millisecondsSinceEpoch,
          },
        ],
      };
    }
    return data;
  }
}

Future<void> registerCaptureFonts() async {
  final sdk = Platform.environment['FLUTTER_ROOT'];
  if (sdk == null) {
    throw StateError('Set FLUTTER_ROOT to the Flutter SDK directory.');
  }
  final material = FontLoader('MaterialIcons')
    ..addFont(
      File(
        '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ).readAsBytes().then(ByteData.sublistView),
    );
  final face = FontLoader(AppTypography.family)
    ..addFont(rootBundle.load('assets/fonts/Manrope.ttf'));
  await Future.wait([material.load(), face.load()]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(registerCaptureFonts);
  final output = Directory(
    Platform.environment['VISUAL_QA_DIR'] ?? 'build/visual-qa',
  )..createSync(recursive: true);
  final cases = [
    'empty',
    'one',
    'multiple',
    'active',
    'paused',
    'manual-pause',
    'recovery-pause',
    'paused-24h',
    'independent',
    'stalled',
    'settings-denied',
    'settings-stalled',
    'quick-tools',
    'quick-preview',
    'pending',
    'unknown',
    'pending-unknown',
    'small-active',
    'small-unknown',
    'small-24h',
    'recovery',
    'overlap',
    'settings',
    'settings-advanced',
    'history',
    'editor',
    'small-large-text',
    'light-24h',
    'settings-stock',
    'edit-existing',
    'time-picker',
    'small-picker',
    'picker-input',
    'delete-confirmation',
    'history-details',
    'small-schedules',
    'small-editor',
    'small-settings',
    'large',
    'keyboard',
    'menu',
    'long',
    'small-days',
    'handover',
    'small-root',
    'settings-appearance',
    for (final palette in Palette.values)
      for (final brightness in ['light', 'dark'])
        for (final screen in [
          'active',
          'off',
          'paused',
          'picker',
          'appearance',
        ])
          '${palette.name}-$brightness-$screen',
  ];
  final selection = Platform.environment['VISUAL_QA_SCENES']?.split(',');
  final baseline = Platform.environment['VISUAL_QA_BASELINE'] == '1';
  for (final name in cases.where((name) => selection?.contains(name) ?? true)) {
    testWidgets('render $name', (tester) async {
      final narrow = name.startsWith('small-');
      final dark = name.contains('-dark-');
      final palette =
          Palette.values.asNameMap()[name.split('-').first] ?? Palette.violet;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = narrow
          ? const Size(320, 680)
          : name == 'large'
          ? const Size(680, 940)
          : const Size(390, 844);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
      addTearDown(tester.view.resetPadding);
      tester.platformDispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      tester.platformDispatcher.textScaleFactorTestValue = narrow ? 1.65 : 1;
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = name.endsWith(
        '-24h',
      );
      tester.platformDispatcher.localesTestValue = name.endsWith('-24h')
          ? const [Locale('en', 'GB')]
          : const [Locale('en', 'US')];
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final key = GlobalKey();
      final scenario = switch (name) {
        'settings' ||
        'settings-advanced' ||
        'editor' ||
        'light-24h' ||
        'edit-existing' ||
        'time-picker' ||
        'delete-confirmation' ||
        'small-schedules' ||
        'small-editor' => 'multiple',
        'settings-stock' || 'small-settings' => 'empty',
        'small-large-text' => 'paused',
        'small-unknown' => 'unknown',
        'small-24h' => 'paused-24h',
        'large' || 'menu' || 'keyboard' || 'small-days' => 'multiple',
        'handover' || 'small-root' => 'active',
        'settings-denied' => 'denied',
        'settings-stalled' => 'stalled',
        'quick-tools' || 'quick-preview' => 'multiple',
        _ when name.endsWith('-paused') => 'paused',
        _ when name.endsWith('-active') => 'active',
        _ => name,
      };
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ProviderScope(
            overrides: [
              initialAppearance.overrideWithValue((
                palette: palette,
                mode: ThemeMode.system,
              )),
              schedulerServiceProvider.overrideWithValue(
                FixtureService(state(scenario)),
              ),
            ],
            child: const AirplaneModeSchedulerApp(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (name.contains('settings') ||
          name.endsWith('-appearance') ||
          name == 'handover' ||
          name == 'small-root') {
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        if (name.endsWith('-appearance')) {
          await tester.scrollUntilVisible(find.text('Appearance mode'), 200);
          await tester.ensureVisible(find.text('Appearance mode'));
          await tester.pumpAndSettle();
        }
        if (name == 'small-root') {
          await tester.scrollUntilVisible(
            find.text(baseline ? 'Check root access' : 'Root access'),
            100,
          );
          await Scrollable.ensureVisible(
            tester.element(find.text('Root access')),
            alignment: 0.3,
          );
          await tester.pumpAndSettle();
        }
        if (name == 'settings-advanced') {
          await tester.scrollUntilVisible(
            find.text('Help & about').hitTestable(),
            160,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Help & about'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Copy diagnostic report'));
          await tester.pumpAndSettle();
        }
      }
      if (name.startsWith('quick-')) {
        final quickSleep = find.text('Quick Sleep');
        await tester.scrollUntilVisible(quickSleep.hitTestable(), 160);
        await tester.pumpAndSettle();
        if (name == 'quick-preview') {
          await tester.tap(quickSleep);
          await tester.pumpAndSettle();
        }
      }
      if (name.startsWith('history')) {
        await tester.tap(find.text('History'));
        await tester.pumpAndSettle();
        if (name == 'history-details') {
          await tester.tap(find.text('Couldn’t confirm airplane mode off'));
          await tester.pumpAndSettle();
        }
      }
      if (['editor', 'small-editor', 'keyboard', 'small-days'].contains(name) ||
          (name.endsWith('-picker') || name == 'picker-input')) {
        final control = find.byTooltip('Add schedule');
        await tester.tap(control);
        await tester.pumpAndSettle();
        if (name == 'small-days') {
          await tester.scrollUntilVisible(
            find.text('Start days'),
            160,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.drag(find.byType(ListView).first, const Offset(0, -250));
          await tester.pumpAndSettle();
        }
        if (name == 'keyboard') {
          await tester.tap(find.byType(TextFormField).first);
          tester.view.viewInsets = const FakeViewPadding(bottom: 290);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
        }
        if (name.endsWith('-picker') || name == 'picker-input') {
          await tester.ensureVisible(find.text('Turn off'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Turn off'));
          await tester.pumpAndSettle();
          if (name == 'picker-input') {
            await tester.tap(find.byIcon(Icons.keyboard_outlined));
            await tester.pumpAndSettle();
          }
        }
      }
      if (name == 'edit-existing' ||
          name == 'delete-confirmation' ||
          name == 'menu') {
        await tester.ensureVisible(
          find.byTooltip('Options for Evening wind-down'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Options for Evening wind-down'));
        await tester.pumpAndSettle();
        if (name != 'menu') {
          await tester.tap(
            find.text(
              name == 'edit-existing' ? 'Edit schedule' : 'Delete schedule',
            ),
          );
        }
        await tester.pumpAndSettle();
      }
      if (name == 'small-schedules') {
        await tester.scrollUntilVisible(find.text('Weekend mornings'), 180);
        await tester.ensureVisible(find.text('Weekend mornings'));
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1.5);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${output.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    });
  }
}
