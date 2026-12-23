import 'dart:io';
import 'dart:ui' as ui;

import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/widgets/duration_choice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/temporary_schedule_test.dart'
    show TemporaryFixture, mountTemporary, openTemporaryMenu;
import 'visual_qa_test.dart' show registerCaptureFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(registerCaptureFonts);
  final out = Directory(
    Platform.environment['VISUAL_QA_DIR'] ?? 'build/temporary-qa',
  )..createSync(recursive: true);
  final configurations = [
    for (final palette in Palette.values)
      for (final brightness in ThemeMode.values.where(
        (mode) => mode != ThemeMode.system,
      ))
        for (final scene in [
          'quick',
          'delay',
          'custom-review',
          'quick-refresh',
          'delay-refresh',
        ])
          (palette, brightness, scene),
    for (final scene in [
      'schedules',
      'empty',
      'custom',
      'custom-narrow',
      'custom-narrow-rest',
      'custom-empty',
      'custom-invalid',
      'custom-extend',
      'transition-in',
      'transition-out',
      'overlap',
      'active',
      'extend',
      'end',
      'menu',
      'skip',
      'delay-short',
      'delay-custom',
      'delay-keyboard',
      'delay-overnight',
      'delay-invalid',
      'skipped',
      'delayed',
      'setup',
      'paused',
      'recovery',
    ])
      (Palette.violet, ThemeMode.dark, scene),
    for (final scene in [
      'quick-narrow',
      'delay-narrow',
      'quick-refresh-narrow',
      'delay-refresh-narrow',
    ])
      (Palette.mint, ThemeMode.dark, scene),
  ];
  for (final (palette, brightness, scene) in configurations) {
    testWidgets('render ${palette.name} ${brightness.name} $scene', (
      tester,
    ) async {
      final narrow = scene.endsWith('-narrow') || scene == 'custom-narrow-rest';
      tester.view.physicalSize = narrow
          ? const Size(320, 730)
          : scene == 'active'
          ? const Size(540, 900)
          : const Size(390, 850);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
      tester.platformDispatcher.textScaleFactorTestValue = narrow ? 1.65 : 1;
      tester.platformDispatcher.alwaysUse24HourFormatTestValue =
          brightness == ThemeMode.light;
      tester.platformDispatcher.localesTestValue = brightness == ThemeMode.light
          ? const [Locale('en', 'GB')]
          : const [Locale('en', 'US')];
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final fixture = TemporaryFixture(
        empty: scene == 'empty',
        active: [
          'active',
          'extend',
          'custom-extend',
          'end',
          'paused',
        ].contains(scene),
        overlap:
            ['overlap', 'extend', 'end', 'delay-overnight'].contains(scene) ||
            scene.contains('-refresh'),
        setup: scene == 'setup',
        recovery: scene == 'recovery',
        paused: scene == 'paused',
        starts:
            [
              'delay-short',
              'delay-custom',
              'delay-keyboard',
              'delay-invalid',
            ].contains(scene)
            ? DateTime(2026, 12, 12, 16, 29)
            : null,
        length: switch (scene) {
          'delay-short' || 'delay-invalid' => 30,
          'delay-custom' || 'delay-keyboard' => 15,
          'delay' => 180,
          _ => null,
        },
        exception: switch (scene) {
          'skipped' => 'skip',
          'delayed' => 'delay',
          _ => null,
        },
      );
      final key = GlobalKey();
      await mountTemporary(
        tester,
        fixture,
        appearance: (palette: palette, mode: brightness),
        captureKey: key,
      );
      if (scene.startsWith('quick') ||
          scene == 'overlap' ||
          scene.startsWith('transition-') ||
          scene.startsWith('custom') && scene != 'custom-extend') {
        await tester.tap(find.text('Quick session'));
        await tester.pumpAndSettle();
      }
      if (scene.startsWith('transition-')) {
        await tester.tap(find.text('Custom duration'));
        await tester.pump();
        if (scene == 'transition-out') {
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Back to presets'));
          await tester.pump();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
      }
      if (scene.startsWith('custom') && scene != 'custom-extend') {
        await tester.tap(find.text('Custom duration'));
        await tester.pumpAndSettle();
        final minutes = find.widgetWithText(TextField, 'Minutes');
        if (scene == 'custom-empty' || scene == 'custom-invalid') {
          await tester.enterText(minutes, scene == 'custom-empty' ? '' : '60');
          await tester.testTextInput.receiveAction(TextInputAction.done);
        }
        if (scene == 'custom' || scene == 'custom-narrow') {
          await tester.enterText(minutes, '47');
          tester.view.viewInsets = const FakeViewPadding(bottom: 235);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Sat, Dec 12'));
        }
        await tester.pumpAndSettle();
      }
      if (scene == 'extend' || scene == 'custom-extend' || scene == 'end') {
        await tester.tap(
          find.text(scene == 'end' ? 'End session' : 'Extend session'),
        );
        await tester.pumpAndSettle();
        if (scene == 'custom-extend') {
          await tester.tap(find.text('Custom duration'));
          await tester.pumpAndSettle();
        }
      }
      if (scene == 'menu' ||
          scene == 'skip' ||
          scene.startsWith('delay') && scene != 'delayed') {
        await openTemporaryMenu(tester);
        if (scene != 'menu') {
          await tester.tap(
            find.text(
              scene == 'skip' ? 'Skip next session' : 'Delay next start',
            ),
          );
          await tester.pumpAndSettle();
        }
      }
      if (['delay-custom', 'delay-keyboard', 'delay-invalid'].contains(scene)) {
        if (find.byType(TextField).evaluate().isEmpty) {
          await tester.tap(find.text('Custom delay'));
          await tester.pumpAndSettle();
        }
        final minutes = find.widgetWithText(TextField, 'Minutes');
        await tester.ensureVisible(minutes);
        await tester.pumpAndSettle();
        await tester.enterText(minutes, scene == 'delay-invalid' ? '30' : '5');
        if (scene == 'delay-keyboard') {
          tester.view.viewInsets = const FakeViewPadding(bottom: 265);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
          await tester.ensureVisible(
            find.text('The start time changes. The end time stays the same.'),
          );
        } else {
          await tester.testTextInput.receiveAction(TextInputAction.done);
        }
        await tester.pumpAndSettle();
      }
      final refresh = scene.contains('-refresh');
      if (refresh) {
        fixture.deferPreviews = true;
        await tester.tap(find.text('15 minutes'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Updating preview…'), findsNothing);
        if (narrow) {
          await tester.ensureVisible(
            scene.startsWith('delay')
                ? find.text(
                    'The start time changes. The end time stays the same.',
                  )
                : find.textContaining(
                    'A recurring schedule extends airplane mode.',
                  ),
          );
          await tester.pump();
        }
      }
      if (scene == 'quick-narrow' || scene == 'delay-narrow') {
        final preset = find.widgetWithText(DurationChoice, '15 minutes');
        final custom = find.widgetWithText(
          DurationChoice,
          scene == 'quick-narrow' ? 'Custom duration' : 'Custom delay',
        );
        expect(tester.getSize(preset).width, tester.getSize(custom).width);
        await tester.ensureVisible(
          find.text(
            scene == 'quick-narrow'
                ? '10:30 PM'
                : 'The start time changes. The end time stays the same.',
          ),
        );
        await tester.pumpAndSettle();
      }
      if (scene == 'delayed' || scene == 'skipped') {
        await tester.ensureVisible(find.text('Undo'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      if (scene == 'quick' && brightness == ThemeMode.light) {
        expect(find.text('22:30'), findsOneWidget);
      }
      Future<void> capture(String suffix) async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final rendered = await boundary.toImage();
          final bytes = (await rendered.toByteData(
            format: ui.ImageByteFormat.png,
          ))!.buffer.asUint8List();
          File(
            '${out.path}/${palette.name}-${brightness.name}-$scene$suffix.png',
          ).writeAsBytesSync(bytes);
          rendered.dispose();
        });
      }

      await capture(refresh ? '-50ms' : '');
      if (refresh) {
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Updating preview…'), findsOneWidget);
        await capture('-300ms');
        fixture.completePreview(
          15,
          action: scene.startsWith('delay') ? 'delay' : 'start',
        );
        await tester.pumpAndSettle();
        await capture('-validated');
      }
    });
  }
}
