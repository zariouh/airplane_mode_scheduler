import 'dart:io';
import 'dart:ui' as ui;
import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'visual_qa_test.dart'
    show state, row, registerCaptureFonts, FixtureService;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(registerCaptureFonts);
  final out = Directory(Platform.environment['VISUAL_QA_DIR'] ?? 'build/review')
    ..createSync(recursive: true);
  for (final palette in Palette.values) {
    for (final brightness in Brightness.values) {
      for (final (width, scale) in [
        (390, 1.0),
        if (palette == Palette.violet && brightness == Brightness.dark) ...[
          (320, 1.0),
          (360, 1.0),
          (430, 1.0),
          (320, 1.65),
        ],
      ]) {
        final name = '${palette.name}-${brightness.name}-$width-$scale';
        testWidgets(name, (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(
            width.toDouble(),
            width == 320
                ? 720
                : width == 360
                ? 780
                : width == 430
                ? 932
                : 844,
          );
          tester.view.padding = const FakeViewPadding(top: 39, bottom: 30);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final key = GlobalKey();
          Future<void> shot(String screen) async {
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await tester.runAsync(() async {
              final image =
                  await (key.currentContext!.findRenderObject()!
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 1.5);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                '${out.path}/$name-$screen.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }

          Future<void> tap(String label) async {
            final matches = find.text(label);
            if (matches.evaluate().isEmpty) {
              tester
                  .state<ScrollableState>(find.byType(Scrollable).first)
                  .position
                  .jumpTo(0);
              await tester.pumpAndSettle();
            }
            if (matches.evaluate().isEmpty) {
              await tester.scrollUntilVisible(
                matches,
                150,
                scrollable: find.byType(Scrollable).first,
              );
            }
            final target = matches.last;
            if (target.hitTestable().evaluate().isEmpty) {
              await tester.ensureVisible(target);
            }
            await tester.pumpAndSettle();
            await tester.tap(target);
            await tester.pumpAndSettle();
          }

          Future<void> back() async {
            // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
          }

          final now = DateTime.now();
          final data = {
            ...state('one'),
            'version': '1.19.0',
            'schedules': [
              {
                ...row('sleep', 'Quick Sleep Mode'),
                'enableTime': '{"hour":0,"minute":10}',
                'disableTime': '{"hour":9,"minute":10}',
                'description': 'Private note',
              },
            ],
            'nextOn': DateTime(
              now.year,
              now.month,
              now.day + 1,
              0,
              10,
            ).millisecondsSinceEpoch,
            'nextSessionEnd': DateTime(
              now.year,
              now.month,
              now.day + 1,
              9,
              10,
            ).millisecondsSinceEpoch,
            'switchingCapability': 'supported',
            'sessionControls': true,
            'problemNotifications': true,
            'interruptionPolicy': 'smart',
            'interruptionDelay': 5,
            'smartResumeFollowUp': 'on_demand',
          };
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: ProviderScope(
                overrides: [
                  initialAppearance.overrideWithValue((
                    palette: palette,
                    mode: brightness == Brightness.dark
                        ? ThemeMode.dark
                        : ThemeMode.light,
                  )),
                  schedulerServiceProvider.overrideWithValue(
                    FixtureService(data),
                  ),
                ],
                child: const AirplaneModeSchedulerApp(),
              ),
            ),
          );
          await shot('home');
          await tester.tap(find.bySemanticsLabel('Add schedule'));
          await shot('editor');
          if (palette == Palette.violet) {
            await tap('Turn on');
            await shot('time');
            await back();
          }
          final wifi = find.bySemanticsLabel('Wi-Fi, At start or resume, On');
          await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
          await tester.pumpAndSettle();
          await tester.ensureVisible(wifi);
          await tester.pumpAndSettle();
          await tester.tap(wifi);
          await tester.pumpAndSettle();
          final end = find.bySemanticsLabel('Wi-Fi, At the end, Off');
          await tester.ensureVisible(end);
          await tester.pumpAndSettle();
          await tester.tap(end);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Wi-Fi'));
          await shot('wifi');
          await back();
          await tap('Discard');
          await tap('Settings');
          await shot('settings');
          await tap('Appearance');
          await shot('appearance');
          await tap('Appearance');
          if (palette == Palette.violet) {
            await tap('Permissions');
            await shot('permissions');
            await tap('Switching method');
            await shot('methods');
            await back();
            await tap('Automatic resume');
            await tap('Automatic resume');
            await shot('automatic');
            await tap('Checking again');
            await shot('follow-up');
          }
        });
      }
    }
  }
}
