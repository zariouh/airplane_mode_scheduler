import 'dart:ui' show SemanticsAction, Tristate;

import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/widgets/preset_row.dart';
import 'package:airplane_mode_scheduler/widgets/product_layout.dart';
import 'package:airplane_mode_scheduler/widgets/schedule_card.dart';
import 'package:airplane_mode_scheduler/widgets/system_airplane_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'appearance_test.dart' show contrast;
import 'scheduler_service_test.dart' show legacySchedule, snapshotData;
import 'scheduler_ui_test.dart' show FakeService, openApp, reveal;

void main() {
  testWidgets('Advanced is one quiet, focusable disclosure', (tester) async {
    await openApp(tester, FakeService({...snapshotData, 'root': 'authorized'}));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final title = find.text('Advanced');
    final option = find.text(systemAirplaneSettingsLabel);
    await reveal(tester, title);

    final target = find
        .ancestor(of: title, matching: find.byType(InkWell))
        .first;
    final header = tester.widget<InkWell>(target);
    expect(header.splashFactory, NoSplash.splashFactory);
    expect(header.highlightColor, Colors.transparent);
    final node = find.bySemanticsLabel(RegExp(r'^Advanced\b'));
    final collapsed = tester.getSemantics(node);
    expect(collapsed.flagsCollection.isExpanded, Tristate.isFalse);
    expect(collapsed.flagsCollection.isButton, isTrue);
    expect(collapsed.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    final arrow = find.byIcon(Icons.expand_more);
    final cancelled = await tester.startGesture(tester.getCenter(arrow));
    await tester.pump(const Duration(milliseconds: 500));
    expect(option, findsNothing);
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(option, findsNothing);
    await tester.dragFrom(tester.getCenter(arrow), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(option, findsNothing);
    await reveal(tester, title);

    final tap = await tester.startGesture(tester.getCenter(arrow));
    await tester.pump(const Duration(milliseconds: 500));
    expect(option, findsNothing);
    await tap.up();
    await tester.pumpAndSettle();
    expect(option, findsOneWidget);
    expect(find.byIcon(Icons.expand_less), findsOneWidget);
    expect(
      tester.getSemantics(node).flagsCollection.isExpanded,
      Tristate.isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    Focus.of(tester.element(title)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(option, findsNothing);
  });

  testWidgets('full Settings rows and preset chevrons align at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.65;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final service = FakeService({
      ...snapshotData,
      'root': 'authorized',
      'exact': false,
      'statuses': {'legacy-id': 'armed', 'evening': 'armed'},
      'schedules': [
        {...legacySchedule, 'isEnabled': 1},
        {
          ...legacySchedule,
          'id': 'evening',
          'name': 'Custom evening',
          'description': '',
          'enableTime': '{"hour":19,"minute":30}',
          'disableTime': '{"hour":21,"minute":30}',
          'isEnabled': 1,
        },
      ],
      'presetScheduleIds': {
        'quick-sleep': 'legacy-id',
        'evening-wind-down': 'evening',
      },
    });
    await openApp(tester, service);

    Finder inkFor(Finder label) =>
        find.ancestor(of: label, matching: find.byType(InkWell)).first;
    void checkArrow(Finder target, IconData icon) {
      final arrow = find.descendant(of: target, matching: find.byIcon(icon));
      expect(
        tester.getCenter(arrow).dy,
        closeTo(tester.getCenter(target).dy, .01),
      );
    }

    final description = find.text('Stored on v1');
    await reveal(tester, description);
    final card = find.ancestor(
      of: description,
      matching: find.byType(ScheduleCard),
    );
    final times = find.descendant(of: card, matching: find.byType(Wrap));
    final menu = find.descendant(
      of: card,
      matching: find.byType(PopupMenuButton<String>),
    );
    final status = find.descendant(of: card, matching: find.text('Upcoming'));
    expect(find.text('Ends next day'), findsNothing);
    expect(
      tester.getTopLeft(description).dy - tester.getBottomLeft(times).dy,
      Space.sm,
    );
    expect(tester.getRect(card).bottom - tester.getRect(menu).bottom, Space.sm);
    expect(
      tester.getSize(menu).shortestSide,
      greaterThanOrEqualTo(Space.touch),
    );
    expect(tester.getCenter(status).dy, tester.getCenter(menu).dy);
    expect(tester.widget<Text>(description).style!.fontWeight, FontWeight.w400);

    for (final (name, timeRange) in [
      ('Quick Sleep', '10:00 PM – 7:00 AM'),
      ('Evening Wind Down', '7:30 PM – 9:30 PM'),
    ]) {
      final label = find.text(name);
      await reveal(tester, label);
      final target = inkFor(label);
      final times = find.descendant(of: target, matching: find.text(timeRange));
      checkArrow(target, Icons.chevron_right);
      expect(
        find.ancestor(of: target, matching: find.byType(PresetRow)),
        findsOneWidget,
      );
      expect(
        tester.getRect(times).top - tester.getRect(label).bottom,
        Space.xs,
      );
      expect(
        tester.getRect(target).bottom - tester.getRect(times).bottom,
        Space.row,
      );
      expect(tester.getSize(target).height, greaterThanOrEqualTo(Space.touch));
      expect(find.text('Edit saved schedule'), findsNothing);
    }

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final alarms = find.text('Alarms & reminders');
    await reveal(tester, alarms);
    final target = inkFor(alarms);
    final panel = find.ancestor(of: alarms, matching: find.byType(Panel));
    checkArrow(target, Icons.chevron_right);
    expect(tester.getRect(target).left, tester.getRect(panel).left);
    expect(tester.getRect(target).right, tester.getRect(panel).right);
    expect(tester.getRect(target).bottom, tester.getRect(panel).bottom);
    final paddedEdge = tester.getTopLeft(target) + const Offset(5, 12);
    final cancelled = await tester.startGesture(paddedEdge);
    await tester.pump(const Duration(milliseconds: 500));
    expect(service.opened, isEmpty);
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(service.opened, isEmpty);
    await tester.tapAt(paddedEdge);
    await tester.pumpAndSettle();
    expect(service.opened, ['exactAlarmSettings']);

    final header = find.text('Advanced');
    await reveal(tester, header);
    final more = find.text('More settings');
    final notifications = find.ancestor(
      of: find.text('Schedule notifications').first,
      matching: find.byType(Panel),
    );
    expect(
      tester.getRect(more).top - tester.getRect(notifications).bottom,
      closeTo(Space.section, 0.001),
    );
    expect(
      tester.getRect(inkFor(header)).top - tester.getRect(more).bottom,
      closeTo(Space.row, 0.001),
    );
    checkArrow(inkFor(header), Icons.expand_more);
    await tester.tap(header);
    await tester.pumpAndSettle();
    final system = find.text(systemAirplaneSettingsLabel);
    await reveal(tester, system);
    checkArrow(inkFor(system), Icons.chevron_right);
    for (final label in [
      systemAirplaneSettingsLabel,
      'Check root access',
      'Check airplane-mode control',
      'Copy diagnostic report',
      'Open-source licenses',
    ]) {
      final action = find.text(label);
      expect(
        tester.getSize(inkFor(action)).height,
        greaterThanOrEqualTo(Space.touch),
      );
      expect(tester.getTopLeft(action).dx, tester.getTopLeft(system).dx);
    }
    expect(tester.takeException(), isNull);
  });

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
