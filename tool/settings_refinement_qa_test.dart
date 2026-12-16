import 'dart:io';
import 'dart:ui' as ui;

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'visual_qa_test.dart' show FixtureService, registerCaptureFonts, state;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(registerCaptureFonts);
  final output = Directory(
    Platform.environment['VISUAL_QA_DIR'] ?? 'build/settings-refinement-qa',
  )..createSync(recursive: true);
  final baseline = Platform.environment['VISUAL_QA_BASELINE'] == '1';
  final version =
      Platform.environment['VISUAL_QA_VERSION'] ??
      (baseline ? '1.13.3' : '1.13.7');
  for (final palette in baseline ? [Palette.violet] : Palette.values) {
    for (final brightness in Brightness.values) {
      for (final width in [
        390.0,
        if (!baseline) 320.0,
        if (!baseline && palette == Palette.violet) ...[360.0, 430.0],
      ]) {
        final narrow = width == 320;
        final name =
            '${palette.name}-${brightness.name}${width == 390 ? '' : '-${width.toInt()}dp'}';
        testWidgets('render Settings layout in $name', (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, switch (width) {
            320 => 700,
            360 => 800,
            430 => 932,
            _ => 844,
          });
          tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
          tester.platformDispatcher.textScaleFactorTestValue = narrow
              ? 1.65
              : 1;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final key = GlobalKey();
          Future<void> capture(String screen) async {
            expect(tester.takeException(), isNull, reason: '$name $screen');
            await tester.runAsync(() async {
              final boundary =
                  key.currentContext!.findRenderObject()
                      as RenderRepaintBoundary;
              final image = await boundary.toImage(pixelRatio: 1.5);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                '${output.path}/$name-$screen.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }

          Future<void> show(String label, {double alignment = .10}) async {
            final finder = find.text(label);
            final scrollable = find.byType(Scrollable).first;
            if (finder.hitTestable().evaluate().isEmpty) {
              tester.state<ScrollableState>(scrollable).position.jumpTo(0);
              await tester.pumpAndSettle();
            }
            await tester.scrollUntilVisible(
              finder,
              145,
              scrollable: scrollable,
            );
            await Scrollable.ensureVisible(
              tester.element(finder),
              alignment: alignment,
            );
            await tester.pumpAndSettle();
          }

          Future<void> open(String label) async {
            await show(label);
            await tester.tap(find.text(label).first);
            await tester.pumpAndSettle();
          }

          Future<void> mount({bool problem = false}) async {
            await tester.pumpWidget(
              RepaintBoundary(
                key: key,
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
                      _SettingsFixture({
                        ...state('active'),
                        'root': problem ? 'denied' : 'authorized',
                        'switchingCapability': problem
                            ? 'unknown'
                            : 'supported',
                        'exact': !problem,
                        'observed': true,
                        'restorationOwned': !problem,
                        'interruptionPolicy': 'smart',
                        'interruptionDelay': narrow ? 60 : 5,
                        'sessionControls': true,
                        'notifications': false,
                        'notificationsAllowed': !problem,
                        'problemNotifications': true,
                        'smartResumeFollowUp': 'android_managed',
                        'detectionFallback': true,
                        'interruptionDetection': 'android_managed',
                      }, version),
                    ),
                  ],
                  child: const AirplaneModeSchedulerApp(),
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Settings').last);
            await tester.pumpAndSettle();
          }

          await mount();
          await capture('main');
          if (baseline) {
            await show('Interruptions');
            await capture('resume');
            await open('Advanced');
            await show('Open system airplane-mode settings');
            await capture('help');
            return;
          }
          if (narrow) {
            await show('Permissions');
            final title = tester.renderObject<RenderParagraph>(
              find.text('Permissions'),
            );
            final painter = TextPainter(
              text: title.text,
              textDirection: TextDirection.ltr,
              textScaler: title.textScaler,
            )..layout();
            expect(painter.width, lessThanOrEqualTo(title.size.width));
            painter.dispose();
          }
          await open('Automatic resume');
          final title = tester.renderObject<RenderParagraph>(
            find.text('Automatic resume'),
          );
          expect(title.didExceedMaxLines, isFalse, reason: '$name page title');
          await capture('resume');
          await open('Advanced options');
          await show('Detecting changes');
          await capture('advanced');
          if (narrow) {
            await show('Checking again');
            await capture('advanced-follow-up');
          }
          await tester.pageBack();
          await tester.pumpAndSettle();
          await open('Notifications');
          await show('Session controls');
          await capture('notifications');
          await open('Notifications');
          await open('Appearance');
          await show('Color theme');
          await capture('appearance');
          await open('Appearance');
          await open('Permissions');
          await show('Root access');
          await capture('permissions');
          await open('Permissions');
          await open('Help & about');
          await show('Android airplane mode settings');
          await capture('help');
          await show('App version', alignment: .78);
          await capture('help-more');
          if (palette == Palette.violet) {
            await mount(problem: true);
            await open('Notifications');
            await show('Session controls');
            await capture('notifications-blocked');
            await open('Notifications');
            await show('Permissions');
            await capture('permissions-attention');
          }
        });
      }
    }
  }
}

class _SettingsFixture extends FixtureService {
  const _SettingsFixture(super.data, this.version);
  final String version;

  @override
  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? arguments,
  ]) => method == 'appVersion'
      ? Future.value({'version': version})
      : super.call(method, arguments);
}
