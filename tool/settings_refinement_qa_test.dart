import 'dart:io';
import 'dart:ui' as ui;

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/widgets/system_airplane_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'visual_qa_test.dart'
    show FixtureService, registerCaptureFonts, row, state;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(registerCaptureFonts);
  final output = Directory(
    Platform.environment['VISUAL_QA_DIR'] ?? 'build/settings-refinement-qa',
  )..createSync(recursive: true);
  final baseline = Platform.environment['VISUAL_QA_BASELINE'] == '1';

  for (final palette in baseline ? [Palette.violet] : Palette.values) {
    for (final brightness in Brightness.values) {
      for (final narrow in [false, true]) {
        final variant =
            '${palette.name}-${brightness.name}${narrow ? '-narrow' : ''}';
        testWidgets('render Settings and schedules in $variant', (
          tester,
        ) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = narrow
              ? const Size(320, 680)
              : const Size(390, 844);
          tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
          tester.platformDispatcher.textScaleFactorTestValue = narrow
              ? 1.65
              : 1;
          tester.platformDispatcher.alwaysUse24HourFormatTestValue = narrow;
          tester.platformDispatcher.localesTestValue = narrow
              ? const [Locale('en', 'GB')]
              : const [Locale('en', 'US')];
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.platformDispatcher.clearAllTestValues);

          final boundaryKey = GlobalKey();
          Future<void> capture(String label) async {
            expect(tester.takeException(), isNull, reason: label);
            await tester.runAsync(() async {
              final boundary =
                  boundaryKey.currentContext!.findRenderObject()
                      as RenderRepaintBoundary;
              final image = await boundary.toImage(pixelRatio: 1.5);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                '${output.path}/$variant-$label.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }

          Future<void> show(Finder finder) async {
            await tester.scrollUntilVisible(
              finder,
              130,
              scrollable: find.byType(Scrollable).first,
            );
            await Scrollable.ensureVisible(
              tester.element(finder),
              alignment: .18,
            );
            await tester.pumpAndSettle();
          }

          Future<void> held(
            Finder finder,
            String label, {
            bool release = false,
          }) async {
            final gesture = await tester.startGesture(tester.getCenter(finder));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 130));
            await tester.pump(const Duration(milliseconds: 420));
            await capture(label);
            if (release) {
              await gesture.up();
            } else {
              await gesture.cancel();
            }
            await tester.pumpAndSettle();
          }

          final schedule = {
            ...row('quick-sleep', 'Night reading and sleep'),
            'description': 'Keep the evening quiet until breakfast.',
          };
          final evening = {
            ...row('evening-wind-down', 'Weekday wind down', overnight: false),
            'enableTime': '{"hour":19,"minute":30}',
            'disableTime': '{"hour":21,"minute":30}',
          };
          Future<void> mount(Map<Object?, Object?> snapshot) =>
              tester.pumpWidget(
                RepaintBoundary(
                  key: boundaryKey,
                  child: ProviderScope(
                    key: UniqueKey(),
                    overrides: [
                      initialAppearance.overrideWithValue((
                        palette: palette,
                        mode: brightness == Brightness.dark
                            ? ThemeMode.dark
                            : ThemeMode.light,
                      )),
                      schedulerServiceProvider.overrideWithValue(
                        _VisualService(snapshot),
                      ),
                    ],
                    child: const AirplaneModeSchedulerApp(),
                  ),
                ),
              );
          await mount({
            ...state('one'),
            'exact': false,
            'nextOn': null,
            'schedules': [schedule, evening],
            'statuses': {'quick-sleep': 'armed', 'evening-wind-down': 'armed'},
            'presetScheduleIds': {
              'quick-sleep': 'quick-sleep',
              'evening-wind-down': 'evening-wind-down',
            },
          });
          await tester.pumpAndSettle();
          await capture('toolbar');
          await show(find.text('Keep the evening quiet until breakfast.'));
          await capture('timing');
          await show(find.text('Quick Sleep'));
          await capture('presets');

          await tester.tap(find.text('Settings'));
          await tester.pumpAndSettle();
          final alarms = find.text('Alarms & reminders');
          await show(alarms);
          await capture('alarms-rest');
          await held(alarms, 'alarms-held');
          await capture('alarms-cancelled');
          await held(alarms, 'alarms-held-release', release: true);
          await capture('alarms-released');

          final advanced = find.text('Advanced');
          await show(advanced);
          await capture('advanced-rest');
          await held(advanced, 'advanced-held');
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          Focus.of(tester.element(advanced)).requestFocus();
          await tester.pumpAndSettle();
          await capture('advanced-focused');
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.tap(advanced);
          await tester.pumpAndSettle();

          final system = find.text(systemAirplaneSettingsLabel);
          await show(system);
          await capture('advanced-open');
          await held(system, 'system-held');
          await capture('system-cancelled');
          await show(find.text('Copy diagnostic report'));
          await capture('advanced-end');

          if (!baseline) {
            for (final (status, label, paused) in [
              ('active', 'Active now', false),
              ('active', 'Paused', true),
              ('armed', 'Upcoming', false),
              ('inactive', 'Disabled', false),
              ('pending', 'Alarm access needed', false),
              ('failed', 'Needs attention', false),
              ('unsupported', 'Setup needed', false),
            ]) {
              await mount({
                ...state(
                  paused
                      ? 'paused'
                      : status == 'active'
                      ? 'active'
                      : 'one',
                ),
                'schedules': status == 'inactive'
                    ? [
                        {...evening, 'isEnabled': 0},
                      ]
                    : [schedule],
                'statuses': {
                  status == 'inactive' ? 'evening-wind-down' : 'quick-sleep':
                      status,
                },
                'nextOn': null,
              });
              await tester.pumpAndSettle();
              await show(find.text(label));
              await capture('status-${paused ? 'paused' : status}');
            }
          }
        });
      }
    }
  }
}

class _VisualService extends FixtureService {
  const _VisualService(super.data);

  @override
  Future<void> open(String method) async {}
}
