import 'package:airplane_mode_scheduler/design/glyph.dart';
import 'package:airplane_mode_scheduler/widgets/settings_group.dart';
import 'package:airplane_mode_scheduler/widgets/settings_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ScrollController controller;
  setUp(() => controller = ScrollController());
  tearDown(() => controller.dispose());

  Future<void> mount(
    WidgetTester t, {
    double height = 200,
    bool reduced = false,
    double top = 220,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Scaffold(
            body: SizedBox(
              height: 400,
              child: ListView(
                controller: controller,
                children: [
                  SizedBox(height: top),
                  SettingsGroup(
                    title: 'Group',
                    icon: Icons.settings,
                    roomyHeader: true,
                    subtitle: 'Summary',
                    children: [SizedBox(height: height)],
                  ),
                  const SizedBox(height: 600),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
  }

  Future<void> toggle(WidgetTester t) async {
    await t.tap(find.text('Group'));
    await t.pump();
    await t.pump();
  }

  testWidgets(
    'header padding stays scoped and fully visible content stays still',
    (t) async {
      await mount(t, top: 10);
      expect(settingsCardHeaderPadding.vertical, 28);
      expect(settingsRowPadding.vertical, 24);
      expect(settingsCardHeaderLayout.minimumHeight, 70);
      final h = t.getSize(find.byType(SettingsGroup)).height;
      expect(h, inInclusiveRange(70, 82));
      await toggle(t);
      await t.pumpAndSettle();
      expect(controller.offset, 0);
    },
  );
  testWidgets(
    'partial reveal decelerates to bottom margin, rebuild and collapse stay still',
    (t) async {
      await mount(t);
      await toggle(t);
      await t.pump(const Duration(milliseconds: 90));
      final first = controller.offset;
      await t.pump(const Duration(milliseconds: 90));
      expect(first, greaterThan(controller.offset - first));
      await t.pumpAndSettle();
      expect(t.getBottomLeft(find.byType(SettingsGroup)).dy, closeTo(384, 1));
      controller.jumpTo(60);
      await mount(t);
      await t.pumpAndSettle();
      expect(controller.offset, 60);
      await toggle(t);
      await t.pumpAndSettle();
      expect(controller.offset, 60);
    },
  );
  testWidgets(
    'oversized group shows heading immediately with animations disabled',
    (t) async {
      await mount(t, height: 700, reduced: true);
      await toggle(t);
      expect(t.getTopLeft(find.byType(SettingsGroup)).dy, closeTo(16, 1));
      expect(controller.position.isScrollingNotifier.value, isFalse);
    },
  );
  testWidgets('rapid toggle cancels a pending reveal', (t) async {
    await mount(t);
    await t.tap(find.text('Group'));
    await t.tap(find.text('Group'));
    await t.pumpAndSettle();
    expect(controller.offset, 0);
    expect(find.byIcon(Glyph.chevronDown), findsOneWidget);
  });
  testWidgets('user drag interrupts the reveal without snapping back', (
    t,
  ) async {
    await mount(t, height: 600);
    await toggle(t);
    await t.pump(const Duration(milliseconds: 70));
    final moving = controller.offset;
    expect(moving, greaterThan(0));
    await t.drag(find.byType(ListView), const Offset(0, 80));
    await t.pumpAndSettle();
    expect(controller.offset, lessThan(moving));
  });

  for (final (width, height, scale) in [
    (320, 660, 2.0),
    (390, 844, 1.65),
    (411, 830, 1.3),
    (800, 360, 1.0),
    (900, 980, 1.0),
  ]) {
    testWidgets(
      'picker semantics, badge and whole option at $width x $height and $scale',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width.toDouble(), height.toDouble());
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.platformDispatcher.clearAllTestValues);
        int? choice;
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  choice = await showDialog<int>(
                    context: context,
                    builder: (_) => SettingsPicker<int>(
                      title: 'Checking again',
                      options: const [1, 2],
                      selected: 1,
                      label: (i) => i == 1 ? 'Standard' : 'On-demand observer',
                      experimental: (i) => i == 2,
                      description: (i) => 'Choice $i description',
                      note: 'Information',
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await t.tap(find.text('Open'));
        await t.pumpAndSettle();
        expect(find.byType(Divider), findsNWidgets(2));
        expect(
          t.getBottomLeft(find.text('Checking again')).dy,
          lessThan(t.getTopLeft(find.byType(Divider).first).dy),
        );
        expect(
          t.getSemantics(find.text('Standard')),
          isSemantics(
            isChecked: true,
            hasCheckedState: true,
            isInMutuallyExclusiveGroup: true,
            hasTapAction: true,
            isFocusable: true,
            label: 'Standard\nChoice 1 description',
          ),
        );
        final material = t.widget<Material>(
          find
              .ancestor(
                of: find.text('Standard'),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(material.color, isNot(Colors.transparent));
        expect(
          (material.shape! as RoundedRectangleBorder).side.color,
          isNot(Colors.transparent),
        );
        final badge = find.byType(ExperimentalBadge);
        await t.ensureVisible(badge);
        await t.pumpAndSettle();
        expect(t.getTopRight(badge).dx, lessThan(width));
        if (width == 320) {
          expect(
            t.getTopLeft(badge).dx,
            t.getTopLeft(find.text('On-demand observer')).dx,
          );
        }
        await t.ensureVisible(find.text('Choice 2 description'));
        await t.pumpAndSettle();
        await t.tap(find.text('Choice 2 description'));
        await t.pumpAndSettle();
        expect(choice, 2);
        expect(t.takeException(), isNull);
      },
    );
  }
}
