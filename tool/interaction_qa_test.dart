import 'dart:io';
import 'dart:ui' as ui;

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'visual_qa_test.dart' show FixtureService, registerCaptureFonts, state;

void main() {
  _VisualBinding();
  setUpAll(registerCaptureFonts);
  final output = Directory(
    Platform.environment['VISUAL_QA_DIR'] ?? 'build/visual-qa',
  )..createSync(recursive: true);
  final baseline = Platform.environment['VISUAL_QA_BASELINE'] == '1';

  for (final palette in baseline ? [Palette.violet] : Palette.values) {
    for (final dark in [false, true]) {
      for (final narrow in [
        false,
        if (!baseline && palette == Palette.violet && !dark) true,
      ]) {
        final prefix =
            '${palette.name}-${dark ? 'dark' : 'light'}${narrow ? '-narrow' : ''}';
        testWidgets('capture interaction overlays in $prefix', (tester) async {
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
          final key = GlobalKey();

          Future<void> capture(String label) async {
            expect(tester.takeException(), isNull, reason: label);
            await tester.runAsync(() async {
              final boundary =
                  key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await boundary.toImage(pixelRatio: 1.5);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                '${output.path}/$prefix-$label.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }

          Future<void> show(Finder finder) async {
            await tester.scrollUntilVisible(
              finder.hitTestable(),
              145,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
          }

          Future<void> press(
            Finder finder,
            String label, {
            bool release = false,
            bool cancelled = false,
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
            if (cancelled) await capture('$label-cancelled');
          }

          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: ProviderScope(
                overrides: [
                  initialAppearance.overrideWithValue((
                    palette: palette,
                    mode: dark ? ThemeMode.dark : ThemeMode.light,
                  )),
                  schedulerServiceProvider.overrideWithValue(
                    FixtureService(state('multiple')),
                  ),
                ],
                child: const AirplaneModeSchedulerApp(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Settings'));
          await tester.pumpAndSettle();
          if (!baseline && find.text('Alarms & reminders').evaluate().isEmpty) {
            await show(find.text('Permissions'));
            await tester.tap(find.text('Permissions'));
            await tester.pumpAndSettle();
          }
          final alarms = find.text('Alarms & reminders');
          await show(alarms);
          await press(alarms, 'alarms', cancelled: true);
          final advanced = find.text('Help & about');
          await show(advanced);
          await press(advanced, 'advanced', release: true);
          await capture('advanced-released');

          await tester.tap(find.text('Home'));
          await tester.pumpAndSettle();
          final menu = find.byTooltip('Options for Evening wind-down');
          await show(menu);
          await tester.tap(menu);
          await tester.pumpAndSettle();
          await press(find.text('Edit schedule'), 'edit');
          await press(find.text('Delete schedule'), 'delete', cancelled: true);
          if (!baseline && !narrow) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
            await capture('menu-focused');
          }
          await tester.tapAt(const Offset(2, 40));
          await tester.pumpAndSettle();
          if (baseline) return;

          await tester.tap(find.bySemanticsLabel('Add schedule'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Use a preset'));
          await tester.pumpAndSettle();
          final preset = find.text('Evening Wind Down');
          await tester.ensureVisible(preset);
          await capture('presets');
          await press(preset, 'preset', release: true);
          await capture('preview');
          await press(find.text('Add schedule'), 'confirm');
          await press(find.text('Cancel'), 'cancel', release: true);
          expect(find.text('Add Evening Wind Down?'), findsNothing);
        });
      }
    }
  }
}

class _VisualBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}
