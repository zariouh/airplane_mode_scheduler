import 'package:airplane_mode_scheduler/design/glyph.dart';
import 'dart:io';
import 'dart:math' as math;
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/widgets/weekdays.dart';
import 'package:airplane_mode_scheduler/widgets/airplane_mode_pill.dart';
import 'package:airplane_mode_scheduler/widgets/appearance_panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'scheduler_service_test.dart' show snapshotData;
import 'scheduler_ui_test.dart' show FakeService, openApp;

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  tearDown(() => SharedPreferencesAsyncPlatform.instance = null);

  testWidgets(
    '24-hour display persists independently of palette and schedules',
    (tester) async {
      final service = FakeService();
      expect(await readClockFormat(), isNull);
      await openApp(tester, service);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      final clock = find.text('24-hour time');
      await tester.ensureVisible(clock);
      await tester.tap(clock);
      await tester.pumpAndSettle();
      expect(await readClockFormat(), isTrue);
      expect(await readAppearance(), defaultAppearance);
      await tester.tap(find.bySemanticsLabel('Add schedule'));
      await tester.pumpAndSettle();
      expect(find.text('22:00'), findsOneWidget);
      expect(service.requests, isNot(contains('saveSchedule')));
    },
  );

  test('Android notification tokens match the Flutter appearance', () {
    final resources = File(
      'android/app/src/main/res/values/notification_colors.xml',
    ).readAsStringSync();
    Color token(String name) {
      final value = RegExp(
        '<color name="notice_$name">#([a-fA-F0-9]{6})</color>',
      ).firstMatch(resources)?.group(1);
      expect(value, isNotNull, reason: name);
      return Color(int.parse('ff$value', radix: 16));
    }

    for (final palette in Palette.values) {
      for (final brightness in Brightness.values) {
        final scheme = palette.scheme(brightness);
        final prefix = '${palette.name}_${brightness.name}';
        final accent = token('${prefix}_accent');
        expect(accent, scheme.primary);
        expect(token('${brightness.name}_error'), scheme.error);
        expect(
          contrast(
            accent,
            brightness == Brightness.dark
                ? const Color(0xff26282c)
                : const Color(0xffe9e8f2),
          ),
          greaterThanOrEqualTo(4.5),
          reason: prefix,
        );
      }
    }
  });

  for (final palette in Palette.values) {
    for (final b in Brightness.values) {
      testWidgets(
        '${palette.label} ${b.name} renders status contrast and the circular add action',
        (tester) async {
          const states = <WidgetState>{};
          final appearance = (
            palette: palette,
            mode: b == Brightness.light ? ThemeMode.light : ThemeMode.dark,
          );
          for (final observed in [true, false, null]) {
            await tester.pumpWidget(const SizedBox.shrink());
            await openApp(
              tester,
              FakeService({...snapshotData, 'observed': observed}),
              appearance: appearance,
            );
            final pill = find.byType(AirplaneModePill);
            final box = tester.widget<DecoratedBox>(
              find.descendant(of: pill, matching: find.byType(DecoratedBox)),
            );
            final fill = box.decoration as ShapeDecoration;
            final label = tester.widget<Text>(
              find.descendant(of: pill, matching: find.byType(Text)),
            );
            expect(fill.shape, isA<StadiumBorder>());
            expect(
              contrast(label.style!.color!, fill.color!),
              greaterThanOrEqualTo(4.5),
            );
            expect(label.data, switch (observed) {
              true => 'ON',
              false => 'OFF',
              null => 'Unknown',
            });
          }
          final add = find.widgetWithIcon(IconButton, Glyph.plus);
          final title = find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Go Airplane'),
          );
          final style = tester.widget<IconButton>(add).style!;
          final c = productTheme(palette, b).colorScheme;
          expect(style.backgroundColor!.resolve(states), c.primaryContainer);
          expect(style.foregroundColor!.resolve(states), c.primary);
          expect(tester.getSize(add).shortestSide, greaterThanOrEqualTo(48));
          expect(find.byTooltip('Refresh schedules'), findsNothing);
          expect(title, findsOneWidget);
          expect(
            tester.getCenter(add).dx,
            closeTo(tester.getCenter(find.byType(AppBar)).dx, 1),
          );
          expect(
            tester.getCenter(add).dy,
            greaterThan(tester.getBottomLeft(title).dy),
          );
        },
      );

      test('${palette.label} ${b.name} text, control and picker contrast', () {
        final theme = productTheme(palette, b), c = theme.colorScheme;
        for (final surface in [
          c.surface,
          c.surfaceContainerLow,
          c.primaryContainer,
        ]) {
          for (final ink in [c.onSurface, c.onSurfaceVariant, c.primary]) {
            expect(contrast(ink, surface), greaterThanOrEqualTo(4.5));
          }
          expect(contrast(c.outline, surface), greaterThanOrEqualTo(3));
        }
        for (final signal in Signal.values) {
          final ink = signal.ink(b);
          expect(
            contrast(ink, c.surfaceContainerLow),
            greaterThanOrEqualTo(4.5),
          );
          final tint = Color.alphaBlend(
            ink.withValues(alpha: .09),
            c.surfaceContainerLow,
          );
          expect(contrast(c.onSurfaceVariant, tint), greaterThanOrEqualTo(4.5));
        }
        expect(contrast(c.onPrimary, c.primary), greaterThanOrEqualTo(4.5));
        expect(
          contrast(c.onErrorContainer, c.errorContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrast(c.error, c.surfaceContainerLow),
          greaterThanOrEqualTo(4.5),
        );
        final picker = theme.timePickerTheme;
        for (final states in [
          <WidgetState>{},
          {WidgetState.selected},
        ]) {
          final bg = (picker.dayPeriodColor as WidgetStateColor).resolve(
            states,
          );
          final fg = (picker.dayPeriodTextColor as WidgetStateColor).resolve(
            states,
          );
          expect(contrast(fg, bg), greaterThanOrEqualTo(4.5));
          if (states.isNotEmpty) expect(bg, c.primary);
          final track = theme.switchTheme.trackColor!.resolve(states)!;
          final thumb = theme.switchTheme.thumbColor!.resolve(states)!;
          expect(contrast(track, thumb), greaterThanOrEqualTo(3));
        }
        final disabled = {WidgetState.disabled};
        expect(
          contrast(
            theme.switchTheme.trackColor!.resolve(disabled)!,
            theme.switchTheme.thumbColor!.resolve(disabled)!,
          ),
          greaterThanOrEqualTo(3),
        );
        final focus = theme.textButtonTheme.style!.side!.resolve({
          WidgetState.focused,
        })!;
        expect(
          contrast(focus.color, c.surfaceContainerLow),
          greaterThanOrEqualTo(3),
        );
        expect(theme.textTheme.titleSmall!.fontFamily, AppTypography.family);
        expect(
          AppTypography.time.fontFeatures,
          contains(const FontFeature.tabularFigures()),
        );
        expect(
          AppTypography.deadline.fontSize,
          greaterThan(AppTypography.time.fontSize!),
        );
      });
    }
  }

  testWidgets(
    'appearance selector exposes labeled touch targets and legible text in all six appearances',
    (tester) async {
      final font = FontLoader(AppTypography.family)
        ..addFont(rootBundle.load('assets/fonts/Roboto-400.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Roboto-500.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Roboto-600.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Roboto-700.ttf'));
      await font.load();
      for (final palette in Palette.values) {
        for (final brightness in Brightness.values) {
          final choice = (
            palette: palette,
            mode: brightness == Brightness.dark
                ? ThemeMode.dark
                : ThemeMode.light,
          );
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey(choice),
              overrides: [initialAppearance.overrideWithValue(choice)],
              child: MaterialApp(
                theme: productTheme(palette, brightness),
                home: const Scaffold(body: AppearancePanel()),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
        }
      }
    },
  );

  test(
    'rapid choices persist together across a new provider container',
    () async {
      final one = ProviderContainer();
      final controller = one.read(appearanceProvider.notifier);
      expect(await readAppearance(), defaultAppearance);
      await Future.wait([
        controller.select(mode: ThemeMode.dark),
        controller.select(palette: Palette.mint),
        controller.select(palette: Palette.blue),
      ]);
      one.dispose();
      final saved = await readAppearance();
      final two = ProviderContainer(
        overrides: [initialAppearance.overrideWithValue(saved)],
      );
      addTearDown(two.dispose);
      expect(two.read(appearanceProvider), (
        palette: Palette.blue,
        mode: ThemeMode.dark,
      ));
    },
  );

  testWidgets(
    'Settings changes the live theme independently of the scheduler',
    (tester) async {
      final service = FakeService();
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await openApp(tester, service);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final calls = List.of(service.requests);
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Midnight Blue').hitTestable(),
        140,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Midnight Blue'));
      await tester.pumpAndSettle();
      ColorScheme scheme() =>
          Theme.of(tester.element(find.text('Settings').first)).colorScheme;
      expect(scheme().primary, Palette.blue.scheme(Brightness.light).primary);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(scheme().primary, Palette.blue.scheme(Brightness.dark).primary);
      await tester.ensureVisible(find.text('Light'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();
      expect(scheme().brightness, Brightness.light);
      expect(await readAppearance(), (
        palette: Palette.blue,
        mode: ThemeMode.light,
      ));
      expect(service.requests, calls);
      expect(service.opened, isEmpty);
    },
  );

  testWidgets('nested action labels align with their respective headings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.65;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await openApp(
      tester,
      FakeService({
        ...snapshotData,
        'root': 'denied',
        'restorationOwned': true,
        'observed': true,
      }),
    );
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Airplane mode now'));
    await tester.pumpAndSettle();
    for (final (title, action) in [
      ('Airplane mode now', 'Keep on after session ends'),
      ('Root access', 'Allow root access'),
    ]) {
      await tester.scrollUntilVisible(find.text(action).hitTestable(), 100);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text(action)).dx,
        tester.getTopLeft(find.text(title).last).dx,
      );
    }
  });

  testWidgets('Save stays above the keyboard, with space to scroll the form', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await openApp(tester, FakeService());
    await tester.tap(find.bySemanticsLabel('Add schedule'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextFormField).first);
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save schedule');
    expect(tester.getBottomLeft(save).dy, lessThanOrEqualTo(844 - 290));
    expect(save.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'weekday controls resize equally and keep selected day semantics',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final selected = List.filled(7, true);
      await tester.pumpWidget(
        MaterialApp(
          theme: productTheme(Palette.mint, Brightness.dark),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => Weekdays(
                selected: selected,
                onChanged: (i) => update(() => selected[i] = !selected[i]),
              ),
            ),
          ),
        ),
      );
      final tiles = find.descendant(
        of: find.byType(Weekdays),
        matching: find.byType(InkWell),
      );
      expect(tiles, findsNWidgets(7));
      for (final tile in tiles.evaluate()) {
        final size = (tile.renderObject as RenderBox).size;
        expect(size.width, tester.getSize(tiles.first).width);
        expect(size.shortestSide, greaterThanOrEqualTo(48));
      }
      await tester.tap(tiles.last);
      await tester.pumpAndSettle();
      expect(selected.last, isFalse);
      expect(
        tester.getTopLeft(tiles.last).dy,
        greaterThan(tester.getTopLeft(tiles.first).dy),
      );
      expect(tester.getSemantics(tiles.last).label, contains('Sunday'));
    },
  );
}
