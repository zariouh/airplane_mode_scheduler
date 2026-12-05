import 'dart:io';
import 'dart:ui' as ui;

import 'package:airplane_mode_scheduler/design/theme.dart';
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
        (palette, brightness, 'quick'),
    for (final scene in [
      'schedules',
      'empty',
      'custom',
      'custom-review',
      'overlap',
      'active',
      'extend',
      'end',
      'menu',
      'skip',
      'delay',
      'skipped',
      'delayed',
      'setup',
      'paused',
      'recovery',
    ])
      (Palette.violet, ThemeMode.dark, scene),
  ];
  for (final (palette, brightness, scene) in configurations) {
    testWidgets('render ${palette.name} ${brightness.name} $scene', (
      tester,
    ) async {
      final narrow = scene.startsWith('custom') || palette == Palette.mint;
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
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final fixture = TemporaryFixture(
        empty: scene == 'empty',
        active: ['active', 'extend', 'end', 'paused'].contains(scene),
        overlap: ['overlap', 'extend', 'end'].contains(scene),
        setup: scene == 'setup',
        recovery: scene == 'recovery',
        paused: scene == 'paused',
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
      if (['quick', 'custom', 'custom-review', 'overlap'].contains(scene)) {
        await tester.tap(find.text('Quick session'));
        await tester.pumpAndSettle();
      }
      if (scene.startsWith('custom')) {
        await tester.tap(find.text('Custom duration'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Hours'), '1');
        await tester.enterText(find.widgetWithText(TextField, 'Minutes'), '20');
        if (scene == 'custom') {
          tester.view.viewInsets = const FakeViewPadding(bottom: 215);
          addTearDown(tester.view.resetViewInsets);
        }
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.widgetWithText(TextField, 'Minutes'));
        await tester.pumpAndSettle();
      }
      if (scene == 'extend' || scene == 'end') {
        await tester.tap(
          find.text(scene == 'extend' ? 'Extend session' : 'End session'),
        );
        await tester.pumpAndSettle();
      }
      if (['menu', 'skip', 'delay'].contains(scene)) {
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
      if (scene == 'delayed' || scene == 'skipped') {
        await tester.ensureVisible(find.text('Undo'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final rendered = await boundary.toImage();
        final bytes = (await rendered.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
        File(
          '${out.path}/${palette.name}-${brightness.name}-$scene.png',
        ).writeAsBytesSync(bytes);
        rendered.dispose();
      });
    });
  }
}
