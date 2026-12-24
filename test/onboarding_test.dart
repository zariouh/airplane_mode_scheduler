import 'dart:async';
import 'dart:io' show Directory, File, Platform;
import 'dart:ui' as ui;

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/screens/home_screen.dart';
import 'package:airplane_mode_scheduler/screens/onboarding_screen.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:airplane_mode_scheduler/widgets/product_layout.dart';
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
  bool failSnapshot = false;

  void update(Map<Object?, Object?> values) {
    data = {...data, ...values};
    updatesController.add(SchedulerSnapshot(data));
  }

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
    if (method == 'snapshot') {
      final response = data;
      if (waitForSnapshot != null) await waitForSnapshot!.future;
      if (failSnapshot) throw StateError('unavailable');
      return response;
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
    if (method == 'selectSwitching') {
      data = {
        ...data,
        'switchingMethod': args!['method'],
        'switchingStatus': 'permission',
        'root': 'unavailable',
      };
    }
    if (method == 'configureNotifications') {
      mutations.add(args);
      data = {
        ...data,
        'sessionControls': args?['session'],
        'notifications': args?['results'],
        'problemNotifications': args?['problems'],
      };
    }
    return data;
  }
}

void main() {
  final capture = Platform.environment['ONBOARDING_VISUAL_DIR'];
  setUpAll(() async {
    final typography = FontLoader(AppTypography.family)
      ..addFont(rootBundle.load('assets/fonts/Roboto-400.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-500.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-600.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-700.ttf'));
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
    final target = find.text(text);
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, 120);
    }
    await tester.ensureVisible(target.last);
    await tester.pumpAndSettle();
    await tester.tap(target.last);
    await tester.pumpAndSettle();
  }

  final root = find.byKey(const ValueKey('root-capability'));
  final alarms = find.byKey(const ValueKey('alarms-capability'));

  Finder inside(Finder row, Finder child) =>
      find.descendant(of: row, matching: child);

  Finder option(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(AlignedRow));

  Finder navigation(String label) => find.widgetWithText(FilledButton, label);

  for (final method in [SwitchingMethod.nightzuku, SwitchingMethod.assistant]) {
    testWidgets('explicit consent and scoped setup for ${method.label}', (
      tester,
    ) async {
      final service = SetupService();
      await show(tester, service, SetupStage.pending);
      for (final decision in ['Cancel', 'Continue']) {
        await tap(tester, 'Switching method');
        await tap(tester, method.label);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining('airplane mode may stay on'),
          ),
          findsOneWidget,
        );
        await tap(tester, decision);
        if (decision == 'Cancel') {
          expect(service.methods, isNot(contains('selectSwitching')));
          expect(find.text('Root access'), findsOneWidget);
        }
      }
      expect(service.data['switchingMethod'], method.name);
      expect(find.text('Root access'), findsNothing);
      await tap(
        tester,
        method == SwitchingMethod.assistant
            ? 'Open default apps'
            : 'Allow access',
      );
      expect(service.openings, [
        method == SwitchingMethod.assistant
            ? 'assistantSettings'
            : 'nightPermission',
      ]);
    });
  }

  testWidgets('switching selection cannot abandon restoration', (tester) async {
    final service = SetupService(data: {'restorationOwned': true});
    await show(tester, service, SetupStage.pending);
    await tap(tester, 'Switching method');
    await tap(tester, 'Nightzuku');
    expect(find.textContaining('Finish the current session'), findsOneWidget);
    expect(service.methods, isNot(contains('selectSwitching')));
  });

  void expectSinglePage() {
    for (final label in [
      'Go Airplane',
      'Schedule airplane mode to turn on and off automatically.',

      'Essential access',
      'Root access',
      'Alarms & reminders',
      'Notifications',
      'Optional',
      'Session controls',
      'Start and end updates',
      'Problem alerts',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(
      find.textContaining('Nightzuku needs to keep running'),
      findsOneWidget,
    );
    expect(
      find.textContaining('replaces your current assistant'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Turn it off in Quick Settings'),
      findsOneWidget,
    );
    expect(find.byType(Switch), findsNWidgets(3));
    for (final obsolete in [
      'Set up scheduling',
      'Allow root access',
      'Allow alarms & reminders',
      'Ready to schedule',
      'Notification preferences',
      'Android notification access is off.',
      'Android notification access is available.',
    ]) {
      expect(find.text(obsolete), findsNothing);
    }
  }

  void expectAccess(Finder row, IconData leading, IconData trailing) {
    expect(inside(row, find.byIcon(leading)), findsOneWidget);
    expect(inside(row, find.byIcon(trailing)), findsOneWidget);
  }

  void expectCentered(WidgetTester tester, Finder row, Finder control) {
    final surface = tester.getRect(row);
    expect(surface.height, greaterThanOrEqualTo(48));
    expect(tester.getCenter(control).dy, closeTo(surface.center.dy, 1));
  }

  void leaveForSettings(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  }

  Future<void> returnFromSettings(WidgetTester tester) async {
    leaveForSettings(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  }

  testWidgets('fresh setup renders before the scheduler and can be skipped', (
    tester,
  ) async {
    final service = SetupService()..waitForSnapshot = Completer();
    await show(tester, service, SetupStage.pending, pendingSnapshot: true);
    expectSinglePage();
    expect(find.text('Checking access…'), findsNWidgets(2));
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));
    expect(tester.widget<Switch>(find.byType(Switch).first).onChanged, isNull);
    expect(navigation('Explore the app').hitTestable(), findsOneWidget);
    expect(service.openings, isEmpty);
    expect(service.methods, ['snapshot']);
    service.waitForSnapshot!.complete();
    await tester.pumpAndSettle();
    await tap(tester, 'Explore the app');
    expect(service.mutations.single, {'stage': 'skipped'});
    expect(find.text('Go Airplane'), findsWidgets);
    expect(service.methods, ['snapshot', 'saveSetupStage']);
  });

  for (final wire in ['complete', 'skipped']) {
    testWidgets('$wire opens Schedules and can reopen the same welcome page', (
      tester,
    ) async {
      final service = SetupService();
      tester.view.physicalSize = const Size(390, 510);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await show(tester, service, SetupStage.parse(wire));
      expect(find.text('Explore the app'), findsNothing);
      final home = find.byType(HomeScreen, skipOffstage: false);
      final homeElement = tester.element(home);
      final entry = find.text('Finish setup');
      expect(entry, findsOneWidget);
      expect(service.methods, ['snapshot']);
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
      await tester.drag(find.byType(Scrollable), const Offset(0, -72));
      await tester.pumpAndSettle();
      final scheduleOffset = scroll.position.pixels;
      expect(scheduleOffset, greaterThan(0));
      expect(entry.hitTestable(), findsOneWidget);

      // Send repeated taps before the navigator renders the new route.
      final point = tester.getCenter(entry);
      await tester.tapAt(point);
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expectSinglePage();
      expect(entry, findsNothing);
      expect(find.byType(BackButton), findsOneWidget);
      expect(inside(root, find.byType(TonalInkWell)), findsOneWidget);
      expect(
        find.byType(OnboardingScreen, skipOffstage: false),
        findsOneWidget,
      );
      expect(tester.element(home), same(homeElement));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(OnboardingScreen, skipOffstage: false), findsNothing);
      expect(entry, findsOneWidget);
      expect(tester.element(home), same(homeElement));
      expect(scroll.position.pixels, scheduleOffset);

      await tap(tester, 'Finish setup');
      expectSinglePage();
      await tap(tester, 'Explore the app');
      expect(find.byType(OnboardingScreen, skipOffstage: false), findsNothing);
      expect(entry, findsOneWidget);
      expect(tester.element(home), same(homeElement));
      expect(service.methods, ['snapshot']);
      expect(service.mutations, isEmpty);
      expect(service.openings, isEmpty);
    });
  }

  testWidgets(
    'reopening preserves partial setup and confirms the remaining access',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final service = SetupService(
        data: {
          'root': 'authorized',
          'switchingCapability': 'supported',
          'sessionControls': true,
          'notificationsAllowed': true,
        },
      );
      final key = await show(
        tester,
        service,
        SetupStage.pending,
        appearance: (palette: Palette.violet, mode: ThemeMode.dark),
      );
      expect(find.byType(BackButton), findsNothing);
      await tap(tester, 'Explore the app');
      expect(service.mutations, [
        {'stage': 'skipped'},
      ]);
      expect(
        find.text('Allow alarms to run schedules on time.'),
        findsOneWidget,
      );
      final homeElement = tester.element(find.byType(HomeScreen));
      await image(tester, key, 'schedules-finish-setup');

      await tap(tester, 'Finish setup');
      expectSinglePage();
      expectAccess(root, Icons.security_outlined, Icons.check);
      expectAccess(alarms, Icons.alarm_outlined, Icons.chevron_right);
      final session = inside(option('Session controls'), find.byType(Switch));
      final results = inside(
        option('Start and end updates'),
        find.byType(Switch),
      );
      expect(tester.widget<Switch>(session).value, isTrue);
      expect(tester.widget<Switch>(results).value, isFalse);
      expect(service.methods, ['snapshot', 'saveSetupStage']);
      expect(service.openings, isEmpty);
      await image(tester, key, 'welcome-reopened');

      await tester.tap(alarms);
      await tester.pump();
      service.data = {...service.data, 'exact': true};
      await returnFromSettings(tester);
      expect(find.text('Access granted'), findsNWidgets(2));
      expect(navigation('Open schedules'), findsOneWidget);
      expect(find.text('Go Airplane'), findsOneWidget);
      await image(tester, key, 'welcome-reopened-ready');

      await tap(tester, 'Start and end updates');
      expect(tester.widget<Switch>(session).value, isTrue);
      expect(tester.widget<Switch>(results).value, isTrue);
      await tap(tester, 'Open schedules');
      expect(tester.element(find.byType(HomeScreen)), same(homeElement));
      expect(find.text('Finish setup'), findsNothing);
      expect(find.byType(OnboardingScreen, skipOffstage: false), findsNothing);
      await image(tester, key, 'schedules-setup-complete');
      expect(service.openings, ['exactAlarmSettings']);
      expect(service.methods, [
        'snapshot',
        'saveSetupStage',
        'snapshot',
        'configureNotifications',
      ]);

      service.update({'exact': false});
      await tester.pumpAndSettle();
      await tap(tester, 'Finish setup');
      expectAccess(root, Icons.security_outlined, Icons.check);
      expectAccess(alarms, Icons.alarm_outlined, Icons.chevron_right);
      expect(tester.widget<Switch>(results).value, isTrue);
      expect(service.mutations, [
        {'stage': 'skipped'},
        {'session': true, 'results': true, 'problems': false},
      ]);
    },
  );

  testWidgets(
    'a delayed missing-access snapshot cannot bring back the warning',
    (tester) async {
      final service = SetupService(data: {'snapshotRevision': 1})
        ..waitForSnapshot = Completer();
      await show(tester, service, SetupStage.complete, pendingSnapshot: true);
      expect(find.text('Checking schedules…'), findsOneWidget);
      expect(find.text('Finish setup'), findsNothing);
      service.update({
        'snapshotRevision': 3,
        'root': 'authorized',
        'switchingCapability': 'supported',
        'exact': true,
        'sessionControls': false,
        'notifications': true,
        'notificationsAllowed': false,
      });
      await tester.pumpAndSettle();
      expect(find.text('Finish setup'), findsNothing);
      service.waitForSnapshot!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Finish setup'), findsNothing);
      expect(service.methods, ['snapshot']);
    },
  );

  testWidgets(
    'setup guidance distinguishes an unverified transport from recovery',
    (tester) async {
      final service = SetupService(data: {'root': 'authorized', 'exact': true});
      await show(tester, service, SetupStage.complete);
      expect(
        find.text('Confirm airplane-mode control to finish setup.'),
        findsOneWidget,
      );
      service.update({'transitionPending': true});
      await tester.pumpAndSettle();
      expect(find.text('Finish setup'), findsNothing);
      service.update({'transitionPending': false, 'commandPhase': 'stalled'});
      await tester.pumpAndSettle();
      expect(find.text('Open system airplane-mode settings'), findsOneWidget);
      expect(find.text('Finish setup'), findsNothing);
      service.update({
        'commandPhase': null,
        'switchingCapability': 'unsupported',
      });
      await tester.pumpAndSettle();
      expect(
        find.text('Airplane-mode control is unavailable.'),
        findsOneWidget,
      );
      service.update({'root': 'denied'});
      await tester.pumpAndSettle();
      expect(
        find.text('Restore root access to switch automatically.'),
        findsOneWidget,
      );
    },
  );

  test(
    'unfinished legacy stages use the new page and ambiguous installs skip',
    () {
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
    },
  );

  testWidgets('root can go first, and its whole surface works once', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final service = SetupService()..waitForRoot = Completer();
    final key = await show(
      tester,
      service,
      SetupStage.pending,
      appearance: (palette: Palette.violet, mode: ThemeMode.dark),
    );
    expectSinglePage();
    expect(find.byIcon(Icons.flight), findsOneWidget);
    expectAccess(root, Icons.security_outlined, Icons.chevron_right);
    expectAccess(alarms, Icons.alarm_outlined, Icons.chevron_right);
    expect(navigation('Explore the app').hitTestable(), findsOneWidget);
    expect(option('Session controls').hitTestable(), findsOneWidget);
    expect(option('Start and end updates').hitTestable(), findsOneWidget);
    expect(find.text('Open notification settings'), findsNothing);
    await image(tester, key, 'initial');
    final initialIcon = tester.getCenter(
      inside(root, find.byIcon(Icons.security_outlined)),
    );
    final initialTop = tester.getTopLeft(alarms).dy;
    final rootSurface = tester.getRect(root);
    final gesture = await tester.startGesture(
      rootSurface.topLeft + const Offset(8, 18),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pump(const Duration(milliseconds: 150));
    expect(service.methods, ['snapshot']);
    await image(tester, key, 'permission-pressed');
    await gesture.up();
    await tester.pump();
    expect(
      inside(root, find.byType(CircularProgressIndicator)),
      findsOneWidget,
    );
    expect(inside(alarms, find.byType(TonalInkWell)), findsNothing);
    await tester.tapAt(tester.getCenter(root));
    await tester.tapAt(tester.getCenter(alarms));
    await tester.pump();
    expect(service.methods, ['snapshot', 'requestRoot']);
    expect(service.openings, isEmpty);
    await image(tester, key, 'root-pending');

    service.waitForRoot!.complete();
    await tester.pumpAndSettle();
    expectAccess(root, Icons.security_outlined, Icons.check);
    expectAccess(alarms, Icons.alarm_outlined, Icons.chevron_right);
    expect(
      tester.getCenter(inside(root, find.byIcon(Icons.security_outlined))),
      initialIcon,
    );
    expect(tester.getTopLeft(alarms).dy, closeTo(initialTop, Space.section));
    await image(tester, key, 'root-granted');
    await tester.tapAt(tester.getCenter(root));
    await tester.pumpAndSettle();
    expect(
      service.methods.where((method) => method == 'requestRoot').length,
      1,
    );

    await tester.tap(inside(alarms, find.byIcon(Icons.chevron_right)));
    await tester.pump();
    expect(find.text('Waiting for Android Settings…'), findsOneWidget);
    expect(service.openings, ['exactAlarmSettings']);
    await tester.tapAt(tester.getCenter(alarms));
    await tester.pump();
    expect(service.openings, ['exactAlarmSettings']);
    service.data = {...service.data, 'exact': true};
    await returnFromSettings(tester);
    expectAccess(alarms, Icons.alarm_outlined, Icons.check);
    expect(find.text('Access granted'), findsNWidgets(2));
    expect(find.text('Go Airplane'), findsOneWidget);
    expect(navigation('Open schedules').hitTestable(), findsOneWidget);
    expect(navigation('Explore the app'), findsNothing);
    await image(tester, key, 'ready');
    await tester.tapAt(tester.getCenter(alarms));
    await tester.pumpAndSettle();
    expect(service.openings, ['exactAlarmSettings']);
    await tap(tester, 'Open schedules');
    expect(service.mutations.single, {'stage': 'complete'});
    expect(find.text('Go Airplane'), findsWidgets);
    expect(service.methods, [
      'snapshot',
      'requestRoot',
      'diagnostic',
      'snapshot',
      'snapshot',
      'saveSetupStage',
    ]);
  });

  testWidgets('alarms can go first, and denial permits a deliberate retry', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final service = SetupService();
    final key = await show(tester, service, SetupStage.pending);
    await tester.tap(
      find.text('Required to run schedules at their set times.'),
    );
    await tester.pump();
    await returnFromSettings(tester);
    expectAccess(alarms, Icons.alarm_outlined, Icons.chevron_right);
    expect(navigation('Explore the app'), findsOneWidget);
    expect(service.methods.where((method) => method == 'requestRoot'), isEmpty);
    expect(service.openings, ['exactAlarmSettings']);

    await tester.tap(inside(alarms, find.byIcon(Icons.alarm_outlined)));
    await tester.pump();
    service.data = {...service.data, 'exact': true};
    await returnFromSettings(tester);
    expectAccess(alarms, Icons.alarm_outlined, Icons.check);
    expectAccess(root, Icons.security_outlined, Icons.chevron_right);
    await image(tester, key, 'alarms-granted');

    await tap(tester, 'Root access');
    expect(navigation('Open schedules'), findsOneWidget);
    service.update({'exact': false, 'root': 'denied'});
    await tester.pumpAndSettle();
    expect(navigation('Explore the app'), findsOneWidget);
    expectAccess(alarms, Icons.alarm_outlined, Icons.chevron_right);
    expectAccess(root, Icons.security_outlined, Icons.refresh);
    expect(service.openings, ['exactAlarmSettings', 'exactAlarmSettings']);
  });

  for (final (status, capability, detail) in [
    ('denied', 'unknown', 'Access denied.'),
    ('unavailable', 'unknown', 'Root unavailable.'),
    ('authorized', 'unknown', 'Airplane-mode control could not be confirmed.'),
    ('authorized', 'unsupported', 'Airplane-mode control is unavailable.'),
  ]) {
    testWidgets(
      '$status / $capability stays actionable without false success',
      (tester) async {
        final service = SetupService(
          data: {
            'root': status,
            'switchingCapability': capability,
            'exact': true,
          },
        );
        final key = await show(tester, service, SetupStage.pending);
        expectAccess(root, Icons.security_outlined, Icons.refresh);
        expectAccess(alarms, Icons.alarm_outlined, Icons.check);
        expect(find.textContaining(detail), findsOneWidget);
        expect(navigation('Open schedules'), findsNothing);
        await image(tester, key, 'root-$status-$capability');
        await tap(tester, 'Root access');
        if (status == 'authorized') {
          expect(service.methods, ['snapshot', 'diagnostic', 'snapshot']);
        } else {
          expect(
            service.methods.where((method) => method == 'requestRoot').length,
            1,
          );
        }
      },
    );
  }

  testWidgets('inline failures allow retry or entering Schedules', (
    tester,
  ) async {
    final service = SetupService()
      ..failSnapshot = true
      ..failRoot = true
      ..failAlarms = true;
    await show(tester, service, SetupStage.pending);
    expect(
      find.text('Couldn’t check access. Tap to check again.'),
      findsNWidgets(2),
    );
    service.failSnapshot = false;
    await tap(tester, 'Alarms & reminders');
    expect(service.methods, ['snapshot', 'snapshot']);
    await tap(tester, 'Alarms & reminders');
    expect(
      find.textContaining('Couldn’t open Android Settings'),
      findsOneWidget,
    );
    await tap(tester, 'Root access');
    expect(find.textContaining('Couldn’t verify root access'), findsOneWidget);
    await tap(tester, 'Explore the app');
    expect(service.mutations.single, {'stage': 'skipped'});
    expect(find.text('Go Airplane'), findsWidgets);
  });

  testWidgets(
    'both notification switches are visible and independently operable',
    (tester) async {
      final service = SetupService(data: {'notificationsAllowed': true});
      final key = await show(tester, service, SetupStage.pending);
      expectSinglePage();
      final session = option('Session controls');
      final results = option('Start and end updates');
      final sessionSwitch = inside(session, find.byType(Switch));
      final resultsSwitch = inside(results, find.byType(Switch));
      expect(tester.widget<Switch>(sessionSwitch).value, isFalse);
      expect(tester.widget<Switch>(resultsSwitch).value, isFalse);
      await tester.tapAt(tester.getCenter(sessionSwitch));
      await tester.pumpAndSettle();
      expect(service.mutations.single, {
        'session': true,
        'results': false,
        'problems': false,
      });
      expect(tester.widget<Switch>(sessionSwitch).value, isTrue);
      await tap(tester, 'Start and end updates');
      expect(service.mutations, [
        {'session': true, 'results': false, 'problems': false},
        {'session': true, 'results': true, 'problems': false},
      ]);
      expect(tester.widget<Switch>(resultsSwitch).value, isTrue);
      expect(service.openings, isEmpty);
      expect(find.text('Open notification settings'), findsNothing);
      await image(tester, key, 'notifications-enabled');
      await tap(tester, 'Explore the app');
      expect(service.mutations.last, {'stage': 'skipped'});
      expect(service.methods, [
        'snapshot',
        'configureNotifications',
        'configureNotifications',
        'saveSetupStage',
      ]);
    },
  );

  testWidgets('denial shows guidance only for selected features', (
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
    expect(find.text('Blocked in Android settings'), findsNothing);
    expect(service.openings, isEmpty);
    await tap(tester, 'Session controls');
    expect(service.openings, ['requestSetupNotifications']);
    expect(find.text('Blocked in Android settings'), findsOneWidget);
    await tap(tester, 'Start and end updates');
    expect(service.openings, ['requestSetupNotifications']);
    await image(tester, key, 'notifications-denied');
    await tap(tester, 'Open notification settings');
    expect(service.openings, [
      'requestSetupNotifications',
      'notificationSettings',
    ]);
    await tap(tester, 'Session controls');
    await tap(tester, 'Start and end updates');
    expect(find.text('Open notification settings'), findsNothing);
    await tap(tester, 'Open schedules');
    expect(service.mutations.last, {'stage': 'complete'});
  });

  testWidgets('a recreated setup reports only its blocked selected channel', (
    tester,
  ) async {
    final service = SetupService(
      data: {
        'sessionControls': true,
        'notifications': true,
        'notificationsAllowed': true,
        'sessionNotificationsAllowed': false,
        'scheduleNotificationsAllowed': true,
      },
    );
    final key = await show(tester, service, SetupStage.parse('notifications'));
    expect(find.text('Blocked in Android settings'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, true);
    expect(
      tester
          .widget<Switch>(
            inside(option('Start and end updates'), find.byType(Switch)),
          )
          .value,
      true,
    );
    expect(
      tester
          .widget<Switch>(inside(option('Problem alerts'), find.byType(Switch)))
          .value,
      false,
    );
    expect(service.openings, isEmpty);
    await tap(tester, 'Open notification settings');
    expect(service.openings, ['notificationSessionSettings']);
    await image(tester, key, 'session-channel-blocked');
    service.update({'sessionNotificationsAllowed': true});
    await tester.pumpAndSettle();
    expect(find.text('Open notification settings'), findsNothing);
  });

  testWidgets('keyboard and semantics expose one control per notification', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final service = SetupService(
        data: {
          'root': 'authorized',
          'switchingCapability': 'supported',
          'exact': true,
        },
      );
      await show(tester, service, SetupStage.pending);
      final session = find.bySemanticsLabel(RegExp('^Session controls'));
      expect(session, findsOneWidget);
      expect(
        tester.getSemantics(session),
        matchesSemantics(
          label: 'Session controls\nResume or stay paused from a notification.',
          hasTapAction: true,
          hasFocusAction: true,
          hasToggledState: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
        ),
      );
      // The switching method picker precedes the notification controls.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(service.mutations.single, {
        'session': true,
        'results': false,
        'problems': false,
      });
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('problems are opt-in and use their own blocked channel link', (
    tester,
  ) async {
    final service = SetupService(
      data: {
        'notificationsAllowed': true,
        'problemNotificationsAllowed': false,
      },
    );
    await show(tester, service, SetupStage.pending);
    final problems = option('Problem alerts');
    expect(
      tester.widget<Switch>(inside(problems, find.byType(Switch))).value,
      isFalse,
    );
    expect(find.text('Open notification settings'), findsNothing);
    await tap(tester, 'Problem alerts');
    expect(service.mutations.single, {
      'session': false,
      'results': false,
      'problems': true,
    });
    expect(find.text('Blocked in Android settings'), findsOneWidget);
    await tap(tester, 'Open notification settings');
    expect(service.openings, ['notificationProblemSettings']);
  });

  testWidgets('reduced motion uses static progress while access is pending', (
    tester,
  ) async {
    final service = SetupService()..waitForSnapshot = Completer();
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await show(tester, service, SetupStage.pending, pendingSnapshot: true);
    expect(find.byIcon(Icons.hourglass_empty), findsNWidgets(2));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    service.waitForSnapshot!.complete();
    await tester.pumpAndSettle();
  });

  for (final palette in Palette.values) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name = '${palette.name}-${mode.name}';
      testWidgets('aligned full setup and narrow scrolling in $name', (
        tester,
      ) async {
        final service = SetupService(data: {'exact': true});
        final appearance = (palette: palette, mode: mode);
        final key = await show(
          tester,
          service,
          SetupStage.pending,
          appearance: appearance,
        );
        expectSinglePage();
        expect(navigation('Explore the app').hitTestable(), findsOneWidget);
        for (final (row, trailing) in [
          (root, find.byIcon(Icons.chevron_right)),
          (alarms, find.byIcon(Icons.check)),
          (option('Session controls'), find.byType(Switch)),
          (option('Start and end updates'), find.byType(Switch)),
        ]) {
          expectCentered(tester, row, inside(row, trailing));
        }
        final rootText = tester.getTopLeft(find.text('Root access')).dx;
        expect(
          rootText,
          Space.section + Space.panel + Space.iconLane + Space.row,
        );
        expect(tester.getTopLeft(find.text('Session controls')).dx, rootText);
        expect(
          tester
              .getTopLeft(
                find.text('Required to switch airplane mode automatically.'),
              )
              .dx,
          rootText,
        );
        expect(
          tester.getSize(navigation('Explore the app')).height,
          greaterThanOrEqualTo(48),
        );
        await image(tester, key, 'full-$name');

        tester.view.physicalSize = const Size(320, 620);
        tester.platformDispatcher.textScaleFactorTestValue = 1.65;
        tester.view.padding = FakeViewPadding(
          top: 28,
          bottom: mode == ThemeMode.light ? 48 : 24,
        );
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await tester.pumpAndSettle();
        expect(tester.getSize(find.text('Go Airplane')).height, lessThan(110));
        expectCentered(
          tester,
          root,
          inside(root, find.byIcon(Icons.chevron_right)),
        );
        await image(tester, key, 'narrow-$name');
        await tester.scrollUntilVisible(navigation('Explore the app'), 160);
        await tester.pumpAndSettle();
        expect(navigation('Explore the app').hitTestable(), findsOneWidget);
        for (final label in ['Start and end updates', 'Problem alerts']) {
          final title = tester.renderObject<RenderParagraph>(find.text(label));
          expect(title.didExceedMaxLines, isFalse);
          final lines = title.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: label.length),
          );
          expect(lines, isNotEmpty);
          expect(lines.last.bottom, lessThanOrEqualTo(title.size.height + 1));
        }
        expect(tester.takeException(), isNull);
        expect(service.methods, ['snapshot']);
        expect(service.openings, isEmpty);
        if (palette == Palette.violet) {
          await image(tester, key, 'scrolled-$name');
        }
      });
    }
  }
}
