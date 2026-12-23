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
      (baseline ? '1.13.3' : '1.19.0');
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
            if (!baseline && label == 'Automatic resume') {
              await tester.tap(find.text(label).last);
              await tester.pumpAndSettle();
            }
          }

          Future<void> mount({
            bool problem = false,
            Map<String, Object?> values = const {},
          }) async {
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
                        ...values,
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

          if (Platform.environment['SWITCHING_QA'] == '1') {
            if (width != 390 && !(narrow && palette == Palette.violet)) return;
            Future<void> permissions(String method, String status) async {
              await mount(
                values: {
                  ...state('armed').cast<String, Object?>(),
                  'switchingMethod': method,
                  'switchingStatus': status,
                  'root': status == 'ready' ? 'authorized' : 'denied',
                },
              );
              await open('Permissions');
              await show('Switching method', alignment: .22);
            }

            await permissions('root', 'ready');
            await open('Switching method');
            await capture('picker');
            if (palette != Palette.violet) return;
            if (!narrow) {
              await tester.tap(find.text('Digital assistant'));
              await tester.pumpAndSettle();
              await capture('consent');
            }
            for (final (method, status) in [
              ('nightzuku', 'missing'),
              ('nightzuku', 'permission'),
              ('assistant', 'permission'),
              ('assistant', 'ready'),
              ('nightzuku', 'ready'),
            ]) {
              await permissions(method, status);
              await capture('$method-$status');
            }
            return;
          }

          if (Platform.environment['CONSENT_QA'] == '1') {
            await mount(values: {'interruptionPolicy': 'manual'});
            await open('Automatic resume');
            await open('When locked');
            await capture('consent');
            return;
          }

          if (Platform.environment['EXPANSION_QA'] == '1') {
            if (name != 'violet-light') return;
            for (final scenario in [
              'partial',
              'visible',
              'oversized',
              'rapid',
              'drag',
            ]) {
              tester.view.physicalSize = Size(390, switch (scenario) {
                'visible' => 1300,
                'oversized' => 410,
                _ => 700,
              });
              await mount();
              await open('Automatic resume');
              final list = tester
                  .state<ScrollableState>(find.byType(Scrollable).first)
                  .position;
              list.jumpTo(list.maxScrollExtent);
              await tester.pumpAndSettle();
              final header = find.text('How automatic resume works');
              await capture('$scenario-0');
              await tester.tap(header);
              await tester.pump();
              await tester.pump();
              await capture('$scenario-1');
              await tester.pump(const Duration(milliseconds: 55));
              await capture('$scenario-2');
              if (scenario == 'rapid') {
                await tester.tap(header);
                await tester.pumpAndSettle();
                if (find
                    .text('3 automatic attempts per session')
                    .evaluate()
                    .isNotEmpty) {
                  await tester.tap(header);
                  await tester.pump();
                }
              }
              if (scenario == 'drag') {
                await tester.drag(
                  find.byType(ListView).first,
                  const Offset(0, 85),
                );
              }
              await tester.pump(const Duration(milliseconds: 65));
              await capture('$scenario-3');
              await tester.pumpAndSettle();
              await capture('$scenario-4');
            }
            return;
          }
          if (Platform.environment['AUTOMATION_QA'] == '1') {
            Future<void> automation(
              String scenario,
              Map<String, Object?> values, {
              bool advanced = true,
              String? dialog,
            }) async {
              await mount(
                values: {'smartResumeFollowUp': 'on_demand', ...values},
              );
              await open('Automatic resume');
              if (advanced) {
                await show('Checking again');
              }
              if (scenario == 'rules') {
                await open('How automatic resume works');
                await show('How automatic resume works');
              }
              if (dialog != null) await open(dialog);
              await capture(scenario);
              if (dialog != null && narrow) {
                final dialogScroll = find
                    .descendant(
                      of: find.byType(Dialog),
                      matching: find.byType(Scrollable),
                    )
                    .first;
                final position = tester
                    .state<ScrollableState>(dialogScroll)
                    .position;
                position.jumpTo(position.maxScrollExtent);
                await tester.pumpAndSettle();
                await capture('$scenario-end');
              }
              if (dialog != null) {
                expect(find.byType(Dialog), findsOneWidget);
                Navigator.of(tester.element(find.byType(Dialog))).pop();
                await tester.pumpAndSettle();
              }
              await tester.pageBack();
              await tester.pumpAndSettle();
            }

            await mount();
            await capture('main');
            await automation('smart', {}, advanced: false);
            await automation('rules', {}, advanced: false);
            await automation('picker', {}, dialog: 'Checking again');
            await automation('advanced', {});
            await automation('scheduled', {'smartResumeFollowUp': 'standard'});
            await automation('fallback', {
              'observerFallback': true,
              'observerBatteryAccess': true,
              'autoResumePolicy': 'smart',
              'smartResumeFollowUpEffective': 'android_managed',
            });
            if (palette == Palette.violet && (width == 390 || narrow)) {
              await automation('manual', {
                'interruptionPolicy': 'manual',
              }, advanced: false);
              await automation('timed', {
                'interruptionPolicy': 'timed',
              }, advanced: false);
              await automation('limit', {
                'autoResumeLimitReached': true,
              }, advanced: false);
              await automation('pending', {
                'autoResumePolicy': 'smart',
                'smartResumeFollowUpEffective': 'on_demand',
              }, advanced: false);
              await automation(
                'delay',
                {},
                advanced: false,
                dialog: 'Wait at least',
              );
              await automation('follow', {}, dialog: 'Checking again');
              await automation('expired', {
                'observerFallback': true,
                'observerReason': 'expired',
                'observerBatteryAccess': true,
              });
              await automation('job', {
                'autoResumePolicy': 'smart',
                'smartResumeFollowUpEffective': 'standard',
                'smartResumeFollowUpFallback': true,
              });
            }
            return;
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
          await show('Checking again');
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
          await show('Version $version', alignment: .78);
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
