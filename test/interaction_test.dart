import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/widgets/product_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'appearance_test.dart' show contrast;
import 'scheduler_service_test.dart' show legacySchedule, snapshotData;
import 'scheduler_ui_test.dart' show FakeService, openApp, reveal;

void main() {
  testWidgets(
    'a rounded row responds after release, ignores cancellation and accepts keyboard focus',
    (tester) async {
      var presses = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: productTheme(Palette.violet, Brightness.light),
          home: Scaffold(
            body: Panel(
              child: AlignedRow(
                icon: Icons.settings_outlined,
                title: 'Settings action',
                onTap: () => presses++,
              ),
            ),
          ),
        ),
      );
      final label = find.text('Settings action');
      final row = find
          .ancestor(of: label, matching: find.byType(InkWell))
          .first;
      final ink = tester.widget<InkWell>(row);
      expect(ink.splashFactory, NoSplash.splashFactory);
      final border = ink.customBorder! as RoundedRectangleBorder;
      expect(border.borderRadius, BorderRadius.circular(Corners.control));
      expect(tester.getSize(row).height, greaterThanOrEqualTo(Space.touch));
      final gesture = await tester.startGesture(tester.getCenter(label));
      await tester.pump(const Duration(milliseconds: 500));
      expect(presses, 0);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(presses, 0);
      final tap = await tester.startGesture(tester.getCenter(label));
      await tester.pump(const Duration(milliseconds: 500));
      expect(presses, 0);
      await tap.up();
      await tester.pumpAndSettle();
      expect(presses, 1);
      final focus = tester.widget<Focus>(
        find.descendant(of: row, matching: find.byType(Focus)).first,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(presses, 2);
      expect(focus.canRequestFocus, isTrue);
      final overlay = ink.overlayColor!;
      expect(
        overlay.resolve({WidgetState.focused})!.a,
        greaterThan(overlay.resolve({WidgetState.pressed})!.a),
      );
      expect(
        overlay.resolve({WidgetState.disabled, WidgetState.pressed}),
        isNull,
      );
    },
  );

  testWidgets(
    'the preset warning stays above confirmation at 320 dp and enlarged text',
    (tester) async {
      final font = FontLoader(AppTypography.family)
        ..addFont(rootBundle.load('assets/fonts/Manrope.ttf'));
      await font.load();
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.65;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await openApp(tester, FakeService());
      final evening = find.text('Evening Wind Down');
      await reveal(tester, evening);
      await tester.tap(evening);
      await tester.pumpAndSettle();
      final warning = find.textContaining(
        'Airplane mode may turn on right away',
      );
      final confirm = find.widgetWithText(FilledButton, 'Add schedule');
      expect(warning.hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(warning).dy,
        lessThan(tester.getTopLeft(confirm).dy),
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  for (final palette in Palette.values) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '${palette.label} ${brightness.name} distinguishes destructive items and clips their ink',
        (tester) async {
          final colors = productTheme(palette, brightness).colorScheme;
          await openApp(
            tester,
            FakeService({
              ...snapshotData,
              'schedules': [legacySchedule],
            }),
            appearance: (
              palette: palette,
              mode: brightness == Brightness.dark
                  ? ThemeMode.dark
                  : ThemeMode.light,
            ),
          );
          final menu = find.byTooltip('Options for Old schedule');
          await reveal(tester, menu);
          await tester.tap(menu);
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
          expect(find.byIcon(Icons.delete_outline), findsOneWidget);
          for (final (label, textColor, inkColor) in [
            ('Edit schedule', colors.onSurface, colors.primary),
            ('Delete schedule', colors.error, colors.error),
          ]) {
            final text = find.text(label);
            expect(tester.widget<Text>(text).style!.color, textColor);
            final target = find
                .ancestor(of: text, matching: find.byType(InkWell))
                .first;
            final ink = tester.widget<InkWell>(target);
            expect(
              (ink.customBorder! as RoundedRectangleBorder).borderRadius,
              BorderRadius.circular(Corners.tile),
            );
            expect(
              tester.getSize(target).height,
              greaterThanOrEqualTo(Space.touch),
            );
            final pressed = ink.overlayColor!.resolve({WidgetState.pressed})!;
            expect(pressed, inkColor.withValues(alpha: .09));
            expect(
              contrast(
                textColor,
                Color.alphaBlend(pressed, colors.surfaceContainerLow),
              ),
              greaterThanOrEqualTo(4.5),
            );
          }
          expect(
            contrast(colors.onError, colors.error),
            greaterThanOrEqualTo(4.5),
          );
          final held = await tester.startGesture(
            tester.getCenter(find.text('Delete schedule')),
          );
          await tester.pump(const Duration(milliseconds: 500));
          await held.cancel();
          await tester.pumpAndSettle();
          expect(find.text('Delete schedule?'), findsNothing);
          await tester.tap(find.text('Delete schedule'));
          await tester.pumpAndSettle();
          expect(find.text('Delete schedule?'), findsOneWidget);
        },
      );
    }
  }
}
