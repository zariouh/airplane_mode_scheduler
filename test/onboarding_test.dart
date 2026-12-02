import 'dart:async';
import 'dart:io' show Directory, File, Platform;
import 'dart:ui' as ui;

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/dimensions.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/screens/onboarding_screen.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scheduler_service_test.dart' show snapshotData;

class SetupService extends SchedulerService {
  SetupService({Map<Object?, Object?>? data})
    : data = {...snapshotData, 'root': 'available', 'exact': false, ...?data};

  Map<Object?, Object?> data;
  final methods = <String>[];
  final openings = <String>[];
  final mutations = <Map<String, Object?>?>[];
  final updatesController = StreamController<SchedulerSnapshot>.broadcast();
  Completer<void>? waitForRoot;
  Completer<void>? waitForSnapshot;
  String rootResult = 'authorized';
  String capability = 'supported';
  bool failAlarms = false;
  bool failRoot = false;

  @override
  Stream<SchedulerSnapshot> get updates => updatesController.stream;

  @override
  Future<void> open(String method) async {
    openings.add(method);
    if (method == 'exactAlarmSettings' && failAlarms) {
      throw StateError('unavailable');
    }
  }

  @override
  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? args,
  ]) async {
    methods.add(method);
    if (method == 'saveSetupStage') {
      mutations.add(args);
      return {};
    }
    if (method == 'snapshot' && waitForSnapshot != null) {
      await waitForSnapshot!.future;
    }
    if (method == 'requestRoot') {
      if (waitForRoot != null) await waitForRoot!.future;
      if (failRoot) throw StateError('uncertain');
      data = {...data, 'root': rootResult};
      return {
        ...data,
        'operation': {
          'outcome': rootResult == 'authorized' ? 'success' : 'unsupported',
        },
      };
    }
    if (method == 'diagnostic') {
      data = {...data, 'switchingCapability': capability};
    }
    if (method == 'configureNotifications') {
      mutations.add(args);
      data = {
        ...data,
        'sessionControls': args?['session'],
        'notifications': args?['results'],
      };
    }
    return data;
  }
}

void main() {
  final capture = Platform.environment['ONBOARDING_VISUAL_DIR'];
  setUpAll(() async {
    final typography = FontLoader(AppTypography.family)
      ..addFont(rootBundle.load('assets/fonts/Manrope.ttf'));
    await typography.load();
    if (capture != null) {
      final sdk = Platform.environment['FLUTTER_ROOT']!;
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          File(
            '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ).readAsBytes().then(ByteData.sublistView),
        );
      await icons.load();
    }
  });

  Future<GlobalKey> show(
    WidgetTester tester,
    SetupService service,
    SetupStage stage, {
    Appearance? appearance,
    bool pendingSnapshot = false,
  }) async {
    addTearDown(service.updatesController.close);
    if (tester.view.physicalSize.width / tester.view.devicePixelRatio == 800) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: ProviderScope(
          overrides: [
            schedulerServiceProvider.overrideWithValue(service),
            initialSetupStage.overrideWithValue(stage),
            if (appearance != null)
              initialAppearance.overrideWithValue(appearance),
          ],
          child: const AirplaneModeSchedulerApp(),
        ),
      ),
    );
    if (pendingSnapshot) {
      await tester.pump();
    } else {
      await tester.pumpAndSettle();
    }
    return key;
  }

  Future<void> image(WidgetTester tester, GlobalKey key, String file) async {
    if (capture == null) return;
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final frame = await boundary.toImage(pixelRatio: 1.5);
      final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
      Directory(capture).createSync(recursive: true);
      await File(
        '$capture/$file.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      frame.dispose();
    });
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, 120);
    }
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Finder primary(String label) => find.widgetWithText(FilledButton, label);

  void expectSinglePage() {
    for (final label in [
      'Set up scheduling',
      'Essential access',
      'Root access',
      'Alarms & reminders',
      'Notifications · Optional',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    for (final obsolete in ['Get started', 'Continue', 'Set up later']) {
      expect(find.text(obsolete), findsNothing);
    }
  }

  testWidgets('fresh setup appears while the scheduler loads', (tester) async {
    final service = SetupService()..waitForSnapshot = Completer();
    await show(tester, service, SetupStage.pending, pendingSnapshot: true);
    expectSinglePage();
    expect(
      tester.widget<FilledButton>(primary('Checking setup…')).onPressed,
      isNull,
    );
    expect(service.methods, ['snapshot']);
    expect(service.openings, isEmpty);
    service.waitForSnapshot!.complete();
    await tester.pumpAndSettle();
    await tap(tester, 'Explore the app');
    expect(service.mutations.single, {'stage': 'skipped'});
    expect(find.text('Schedules'), findsWidgets);
    expect(service.methods, ['snapshot', 'saveSetupStage']);
  });

  for (final wire in ['complete', 'skipped']) {
    testWidgets(
      '$wire bypasses onboarding and can return from contextual setup',
      (tester) async {
        final service = SetupService();
        await show(tester, service, SetupStage.parse(wire));
        expect(find.text('Set up scheduling'), findsNothing);
        expect(find.text('Finish setup'), findsOneWidget);
        expect(service.methods, ['snapshot']);
        await tap(tester, 'Finish setup');
        expect(find.text('Finish setup'), findsOneWidget);
        expect(find.text('Notifications · Optional'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Schedules'), findsWidgets);
        expect(service.mutations, isEmpty);
      },
    );
  }

  test('maps all unfinished legacy stages and preserves established users', () {
    for (final wire in [
      'welcome',
      'root',
      'alarms',
      'notifications',
      'review',
    ]) {
      expect(SetupStage.parse(wire), SetupStage.pending);
    }
    expect(SetupStage.parse(null), SetupStage.complete);
    expect(SetupStage.parse('unrecognized'), SetupStage.complete);
  });

  testWidgets('explicit root and alarm actions update the same checklist', (
    tester,
  ) async {
    final service = SetupService()..waitForRoot = Completer();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final key = await show(tester, service, SetupStage.pending);
    expectSinglePage();
    await image(tester, key, 'initial');
    final checklist = find.byKey(const ValueKey('alarms-capability'));
    final top = tester.getTopLeft(checklist).dy;
    await tester.tap(primary('Allow root access'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(primary('Checking root access…')).onPressed,
      isNull,
    );
    expect(service.methods, ['snapshot', 'requestRoot']);
    await tester.tap(primary('Checking root access…'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(service.methods, ['snapshot', 'requestRoot']);
    await image(tester, key, 'root-pending');
    service.waitForRoot!.complete();
    await tester.pumpAndSettle();
    expect(
      find.text('Granted. Airplane-mode control is available.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Approve access in your root manager'),
      findsNothing,
    );
    expect(tester.getTopLeft(checklist).dy, top);
    expect(service.openings, isEmpty);
    expectSinglePage();
    await image(tester, key, 'root-granted');
    await tap(tester, 'Allow alarms & reminders');
    expect(service.openings.single, 'exactAlarmSettings');
    expect(primary('Allow alarms & reminders'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(
      find.text('Not allowed. Allows scheduled changes to run on time.'),
      findsOneWidget,
    );
    await image(tester, key, 'alarms-declined');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    service.data = {...service.data, 'exact': true};
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(
      find.text('Allowed. Scheduled changes can run on time.'),
      findsOneWidget,
    );
    expect(find.text('Ready to schedule'), findsOneWidget);
    expect(primary('Open schedules'), findsOneWidget);
    expect(find.text('Explore the app'), findsNothing);
    await image(tester, key, 'ready');
    await tap(tester, 'Open schedules');
    expect(service.mutations.last, {'stage': 'complete'});
    expect(find.text('Schedules'), findsWidgets);
    expect(
      service.methods.every(
        {'snapshot', 'requestRoot', 'diagnostic', 'saveSetupStage'}.contains,
      ),
      isTrue,
    );
  });

  testWidgets('already-granted alarms skip the external request', (
    tester,
  ) async {
    final service = SetupService(data: {'exact': true});
    await show(tester, service, SetupStage.pending);
    expect(
      find.text('Allowed. Scheduled changes can run on time.'),
      findsOneWidget,
    );
    await tap(tester, 'Allow root access');
    expect(primary('Open schedules'), findsOneWidget);
    expect(service.openings, isEmpty);
  });

  for (final (status, capability, button, detail) in [
    ('denied', 'unknown', 'Retry root access', 'Denied.'),
    ('unavailable', 'unknown', 'Check for root access', 'Unavailable.'),
    (
      'authorized',
      'unknown',
      'Check airplane-mode control',
      'Could not verify.',
    ),
    (
      'authorized',
      'unsupported',
      'Check airplane-mode control',
      'Granted. Airplane-mode control is unavailable',
    ),
  ]) {
    testWidgets('shows $status and $capability without marking setup ready', (
      tester,
    ) async {
      final service = SetupService(
        data: {
          'root': status,
          'switchingCapability': capability,
          'exact': true,
        },
      );
      final key = await show(tester, service, SetupStage.pending);
      expect(primary(button), findsOneWidget);
      expect(find.textContaining(detail), findsOneWidget);
      expect(primary('Open schedules'), findsNothing);
      expect(service.openings, isEmpty);
      await image(tester, key, 'root-$status-$capability');
    });
  }

  testWidgets('unverified root and unavailable alarm settings stay inline', (
    tester,
  ) async {
    final service = SetupService()..failRoot = true;
    await show(tester, service, SetupStage.pending);
    await tap(tester, 'Allow root access');
    expect(find.textContaining('Could not verify.'), findsOneWidget);
    service.failRoot = false;
    await tap(tester, 'Retry root access');
    service.failAlarms = true;
    await tap(tester, 'Allow alarms & reminders');
    expect(
      find.textContaining('Couldn’t open Alarms & reminders'),
      findsOneWidget,
    );
    expect(primary('Allow alarms & reminders'), findsOneWidget);
  });

  testWidgets('notification denial allows independent choices and completion', (
    tester,
  ) async {
    final service = SetupService(
      data: {
        'root': 'authorized',
        'switchingCapability': 'supported',
        'exact': true,
      },
    );
    final key = await show(tester, service, SetupStage.pending);
    await tap(tester, 'Notification preferences');
    await image(tester, key, 'notification-choices');
    await tester.ensureVisible(find.byType(Switch).first);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(service.mutations.last, {'session': true, 'results': false});
    expect(service.openings, ['requestSetupNotifications']);
    expect(find.text('Android notification access is off.'), findsOneWidget);
    expect(find.text('1 selected · Android access off'), findsOneWidget);
    await tester.ensureVisible(find.byType(Switch).last);
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(service.mutations.last, {'session': true, 'results': true});
    expect(service.openings, ['requestSetupNotifications']);
    expect(find.text('Android notification settings'), findsOneWidget);
    await image(tester, key, 'notifications-denied');
    await tester.scrollUntilVisible(primary('Open schedules'), 160);
    await tap(tester, 'Open schedules');
    expect(service.mutations.last, {'stage': 'complete'});
  });

  testWidgets(
    'unfinished setup reloads choices and distinguishes blocked channels',
    (tester) async {
      final service = SetupService(
        data: {
          'sessionControls': true,
          'notifications': false,
          'notificationsAllowed': true,
          'sessionNotificationsAllowed': false,
        },
      );
      await show(tester, service, SetupStage.parse('notifications'));
      expect(find.text('1 selected · Channel blocked'), findsOneWidget);
      await tap(tester, 'Notification preferences');
      expect(tester.widget<Switch>(find.byType(Switch).first).value, true);
      expect(tester.widget<Switch>(find.byType(Switch).last).value, false);
      expect(find.textContaining('Android channel blocked'), findsOneWidget);
      expect(service.openings, isEmpty);
    },
  );

  testWidgets(
    'choosing one feature with system access opens no permission dialog',
    (tester) async {
      final service = SetupService(data: {'notificationsAllowed': true});
      await show(tester, service, SetupStage.pending);
      await tap(tester, 'Notification preferences');
      await tester.ensureVisible(find.byType(Switch).last);
      await tester.tap(find.byType(Switch).last);
      await tester.pumpAndSettle();
      expect(service.mutations.last, {'session': false, 'results': true});
      expect(service.openings, isEmpty);
      await tap(tester, 'Notification preferences');
      await tap(tester, 'Explore the app');
      expect(service.mutations.last, {'stage': 'skipped'});
      expect(service.methods, isNot(contains('manual')));
    },
  );

  for (final palette in Palette.values) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'short narrow layouts at large text in ${palette.name}/${mode.name}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 620);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.65;
          tester.view.padding = FakeViewPadding(
            top: 28,
            bottom: mode == ThemeMode.light ? 48 : 24,
          );
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final service = SetupService();
          final key = await show(
            tester,
            service,
            SetupStage.pending,
            appearance: (palette: palette, mode: mode),
          );
          final title = tester.getRect(find.text('Set up scheduling'));
          expect(title.left, Space.section);
          expect(title.height, lessThan(110));
          await image(tester, key, 'checklist-${palette.name}-${mode.name}');
          await tester.scrollUntilVisible(primary('Allow root access'), 180);
          await tester.pumpAndSettle();
          expect(
            tester.getSize(primary('Allow root access')).height,
            greaterThanOrEqualTo(48),
          );
          expect(tester.takeException(), isNull);
          expect(service.openings, isEmpty);
          expect(service.methods, ['snapshot']);
        },
      );
    }
  }
}
