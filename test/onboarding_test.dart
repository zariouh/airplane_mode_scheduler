import 'dart:async';
import 'dart:io' show Directory, File, Platform;
import 'dart:ui' as ui;

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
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

  @override
  Stream<SchedulerSnapshot> get updates => updatesController.stream;

  @override
  Future<void> open(String method) async => openings.add(method);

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
    if (method == 'configureNotifications') mutations.add(args);
    return data;
  }
}

void main() {
  final capture = Platform.environment['ONBOARDING_VISUAL_DIR'];
  if (capture != null) {
    setUpAll(() async {
      final sdk = Platform.environment['FLUTTER_ROOT']!;
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          File(
            '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ).readAsBytes().then(ByteData.sublistView),
        );
      final typography = FontLoader(AppTypography.family)
        ..addFont(rootBundle.load('assets/fonts/Manrope.ttf'));
      await Future.wait([icons.load(), typography.load()]);
    });
  }

  Future<GlobalKey> show(
    WidgetTester tester,
    SetupService service,
    SetupStage stage, {
    Appearance? appearance,
    bool welcomeOnly = false,
  }) async {
    addTearDown(service.updatesController.close);
    if (capture != null &&
        tester.view.physicalSize.width / tester.view.devicePixelRatio == 800) {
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
    if (welcomeOnly) {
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
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'first run is useful while scheduler loads and asks for no permission',
    (tester) async {
      final service = SetupService()..waitForSnapshot = Completer();
      await show(tester, service, SetupStage.welcome, welcomeOnly: true);
      expect(find.text('Welcome to Airplane Mode Scheduler'), findsOneWidget);
      expect(find.text('Schedules'), findsNothing);
      expect(service.openings, isEmpty);
      expect(service.methods, ['snapshot']);
      service.waitForSnapshot!.complete();
      await tester.pumpAndSettle();
      await tap(tester, 'Explore the app');
      expect(service.mutations.last, {'stage': 'skipped'});
      expect(find.text('Schedules'), findsWidgets);
    },
  );

  for (final stage in [SetupStage.complete, SetupStage.skipped]) {
    testWidgets('established or skipped setup launches Home for $stage', (
      tester,
    ) async {
      final service = SetupService();
      final key = await show(tester, service, stage);
      expect(find.text('Welcome to Airplane Mode Scheduler'), findsNothing);
      expect(find.text('Finish setup'), findsOneWidget);
      expect(service.openings, isEmpty);
      expect(service.methods, ['snapshot']);
      await image(tester, key, 'established-${stage.name}');
    });
  }

  testWidgets(
    'grants and verifies root, rechecks alarms, and saves only chosen optional access',
    (tester) async {
      final service = SetupService()..waitForRoot = Completer();
      final key = await show(tester, service, SetupStage.root);
      await image(tester, key, 'root-explanation');
      await tester.tap(find.widgetWithText(FilledButton, 'Allow root access'));
      await tester.pump();
      expect(find.text('Checking access…'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await image(tester, key, 'root-pending');
      service.waitForRoot!.complete();
      await tester.pumpAndSettle();
      expect(
        find.text('Root access and airplane-mode control verified.'),
        findsOneWidget,
      );
      await image(tester, key, 'root-verified');
      await tap(tester, 'Continue');
      await image(tester, key, 'alarms');
      await tap(tester, 'Allow alarms & reminders');
      expect(service.openings.last, 'exactAlarmSettings');
      expect(find.textContaining('Alarm access is still off'), findsOneWidget);
      service.data = {...service.data, 'exact': true};
      service.updatesController.add(SchedulerSnapshot(service.data));
      await tester.pumpAndSettle();
      await tap(tester, 'Continue');
      await image(tester, key, 'notifications');
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      await tap(tester, 'Enable selected notifications');
      expect(
        service.mutations
            .where((value) => value?.containsKey('session') == true)
            .single,
        {'session': true, 'results': false},
      );
      expect(service.openings, ['exactAlarmSettings', 'requestNotifications']);
      expect(find.text('You’re ready to schedule'), findsOneWidget);
      await image(tester, key, 'ready');
      await tap(tester, 'Start scheduling');
      expect(
        service.methods,
        isNot(
          contains(
            anyOf(
              'manual',
              'saveSchedule',
              'enablePreset',
              'interruptionPreferences',
            ),
          ),
        ),
      );
    },
  );

  testWidgets('denial and unavailable root offer a truthful exit', (
    tester,
  ) async {
    final service = SetupService(data: {'root': 'unavailable'})
      ..rootResult = 'denied';
    final key = await show(tester, service, SetupStage.root);
    expect(
      find.textContaining('Root access appears unavailable'),
      findsOneWidget,
    );
    await image(tester, key, 'root-unavailable');
    await tap(tester, 'Allow root access');
    expect(find.textContaining('Root access was denied'), findsOneWidget);
    await image(tester, key, 'root-denied');
    await tap(tester, 'Set up later');
    expect(find.text('Finish setup anytime'), findsOneWidget);
    await image(tester, key, 'incomplete');
    await tap(tester, 'Explore the app');
    expect(service.methods, isNot(contains('diagnostic')));
    expect(service.openings, isEmpty);
  });

  testWidgets(
    'partial setup resumes and optional notifications can be skipped',
    (tester) async {
      final service = SetupService(
        data: {
          'exact': true,
          'root': 'authorized',
          'switchingCapability': 'supported',
        },
      );
      await show(tester, service, SetupStage.notifications);
      expect(find.text('Choose your notifications'), findsOneWidget);
      await tap(tester, 'Not now');
      expect(find.text('You’re ready to schedule'), findsOneWidget);
      expect(service.openings, isEmpty);
      expect(service.methods, isNot(contains('configureNotifications')));
    },
  );

  for (final palette in Palette.values) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'welcome fits 320 dp and enlarged text in ${palette.name}/${mode.name}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 720);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.65;
          tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final service = SetupService();
          final key = await show(
            tester,
            service,
            SetupStage.welcome,
            appearance: (palette: palette, mode: mode),
          );
          expect(tester.takeException(), isNull);
          await image(tester, key, 'welcome-${palette.name}-${mode.name}');
          await tap(tester, 'Get started');
          expect(
            find.widgetWithText(FilledButton, 'Allow root access'),
            findsOneWidget,
          );
          expect(service.openings, isEmpty);
        },
      );
    }
  }
}
