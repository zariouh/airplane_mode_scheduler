import 'dart:async';

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scheduler_service_test.dart' show legacySchedule, snapshotData;

void main() {
  testWidgets(
    'Android Settings shares the controls text column at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.9;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final service = FakeService();
      await openApp(tester, service);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final mode = find.text('Airplane mode');
      final fallback = find.text('Open Android Settings');
      expect(tester.getTopLeft(fallback).dx, tester.getTopLeft(mode).dx);
      expect(tester.takeException(), isNull);
      await tester.tap(fallback);
      expect(service.opened, ['airplaneSettings']);
    },
  );

  testWidgets('stock device can enter Settings and open Android controls', (
    tester,
  ) async {
    final service = FakeService();
    await openApp(tester, service);

    expect(find.text('Finish setup'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Automatic switching requires a rooted Android phone.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Open Android Settings'));
    await tester.pumpAndSettle();
    expect(service.opened, ['airplaneSettings']);
  });

  testWidgets('repeated Quick Sleep taps wait for the in-flight operation', (
    tester,
  ) async {
    final service = FakeService();
    await openApp(tester, service);

    await tester.ensureVisible(find.text('Quick Sleep'));
    await tester.tap(find.text('Quick Sleep'));
    await tester.tap(find.text('Quick Sleep'));
    expect(service.quickSleepCalls, 1);
    service.quickSleep.complete({
      ...snapshotData,
      'savedId': 'quick-sleep',
      'statuses': {'quick-sleep': 'unsupported'},
    });
    await tester.pumpAndSettle();
    expect(
      find.text('Schedule saved. Finish setup to switch automatically.'),
      findsOneWidget,
    );
  });

  testWidgets('History navigation displays a persisted outcome', (
    tester,
  ) async {
    final service = FakeService();
    await openApp(tester, service);
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t confirm airplane mode off'), findsOneWidget);
    expect(find.textContaining('root revoked'), findsNothing);
    await tester.tap(find.text('Couldn’t confirm airplane mode off'));
    await tester.pumpAndSettle();
    expect(find.textContaining('root revoked'), findsOneWidget);
  });

  testWidgets('pause explains resuming can turn on and exposes resume', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'root': 'authorized',
      'exact': true,
      'observed': false,
      'manualUntil': 1796079600000,
      'nextOff': 1796079600000,
      'overrideReason': 'android_off',
      'scheduleWantsOn': true,
      'restorationOwned': true,
    });
    await openApp(tester, service);
    expect(find.text('Scheduling paused'), findsOneWidget);
    expect(find.textContaining('may turn it back on'), findsOneWidget);
    expect(
      find.text('If it’s on at the end, the app will try to turn it off.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Resume automation'));
    await tester.pumpAndSettle();
    expect(service.requests, contains('resumeAutomation'));
    expect(find.text('Scheduling paused'), findsNothing);
  });

  testWidgets('failed restoration exposes an explicit OFF action', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'root': 'authorized',
      'exact': true,
      'restorationFailed': true,
      'restorationOwned': true,
    });
    await openApp(tester, service);
    expect(find.text('Airplane mode needs attention'), findsOneWidget);
    await tester.tap(find.text('Restore connectivity'));
    await tester.pumpAndSettle();
    expect(service.requests, contains('recoverConnectivity'));
  });

  testWidgets('pending command and overnight deadline are shown separately', (
    tester,
  ) async {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 7, 50);
    final service = FakeService({
      ...snapshotData,
      'root': 'authorized',
      'exact': true,
      'observed': true,
      'nextOff': tomorrow.millisecondsSinceEpoch,
      'scheduleWantsOn': true,
      'transitionPending': true,
      'commandPhase': 'running',
      'commandTarget': true,
    });
    await openApp(tester, service);
    expect(
      find.textContaining('Scheduled window ends Tomorrow'),
      findsOneWidget,
    );
    expect(find.text('Turning airplane mode on…'), findsOneWidget);
    expect(find.text('Scheduling paused'), findsNothing);
    expect(find.text('Airplane mode needs attention'), findsNothing);
    await tester.tap(find.text('Open Android Settings'));
    await tester.pumpAndSettle();
    expect(service.opened, ['airplaneSettings']);
  });
  testWidgets('narrow, large-text schedules keep wrapped details aligned', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.9;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final service = FakeService({
      ...snapshotData,
      'root': 'authorized',
      'exact': true,
      'schedules': [
        {
          ...legacySchedule,
          'name': 'A longer overnight schedule title',
          'description': 'A note that also needs room to wrap',
        },
      ],
      'statuses': {'legacy-id': 'inactive'},
    });
    await openApp(tester, service);
    final title = find.text('A longer overnight schedule title');
    final time = find.textContaining('next day').first;
    final disabled = find.text('Disabled');
    expect(tester.getTopLeft(time).dx, tester.getTopLeft(title).dx);
    expect(tester.getTopLeft(disabled).dx, tester.getTopLeft(title).dx);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(
      find.byTooltip('Options for A longer overnight schedule title'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip('Options for A longer overnight schedule title'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Edit schedule'), findsOneWidget);
    expect(find.text('Delete schedule'), findsOneWidget);
  });

  testWidgets('advanced settings still copy the complete diagnostic report', (
    tester,
  ) async {
    final service = FakeService();
    final clipboard = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text']);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await openApp(tester, service);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Advanced').hitTestable(), 160);
    await tester.pumpAndSettle();
    expect(find.text('Copy diagnostic report'), findsNothing);
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Copy diagnostic report'), 240);
    await tester.ensureVisible(find.text('Copy diagnostic report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy diagnostic report'));
    await tester.pumpAndSettle();
    expect(clipboard, ['Full trace\nTwo lines']);
  });

  testWidgets(
    'editing an overnight schedule preserves saved times and disabled state',
    (tester) async {
      final service = FakeService({
        ...snapshotData,
        'schedules': [legacySchedule],
        'statuses': {'legacy-id': 'inactive'},
      });
      await openApp(tester, service);
      await tester.ensureVisible(find.byTooltip('Options for Old schedule'));
      await tester.tap(find.byTooltip('Options for Old schedule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit schedule'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Next day'), findsOneWidget);
      await tester.tap(find.text('Save schedule'));
      await tester.pumpAndSettle();
      expect(service.saved?['id'], 'legacy-id');
      expect(service.saved?['enableTime'], legacySchedule['enableTime']);
      expect(service.saved?['disableTime'], legacySchedule['disableTime']);
      expect(service.saved?['isEnabled'], 0);
    },
  );

  testWidgets('date and clock follow device locale and format preferences', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final date = DateTime(2026, 12, 5, 21);
    await openApp(
      tester,
      FakeService({
        ...snapshotData,
        'root': 'authorized',
        'exact': true,
        'nextOn': date.millisecondsSinceEpoch,
        'nextSessionEnd': date
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    );
    final context = tester.element(find.text('Next scheduled session'));
    expect(Localizations.localeOf(context), const Locale('fr', 'FR'));
    expect(find.textContaining('21:00'), findsOneWidget);
    expect(find.textContaining('déc.'), findsOneWidget);
  });

  testWidgets(
    'status and warning colors maintain text contrast in both themes',
    (tester) async {
      double contrast(Color first, Color second) {
        final a = first.computeLuminance();
        final b = second.computeLuminance();
        return a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
      }

      addTearDown(tester.platformDispatcher.clearAllTestValues);
      for (final brightness in Brightness.values) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await openApp(tester, FakeService());
        final colors = Theme.of(
          tester.element(find.text('Airplane mode is off')),
        ).colorScheme;
        expect(
          contrast(colors.onPrimaryContainer, colors.primaryContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrast(colors.onErrorContainer, colors.errorContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrast(colors.onSurfaceVariant, colors.surfaceContainerLow),
          greaterThanOrEqualTo(4.5),
        );
      }
    },
  );
}

Future<void> openApp(WidgetTester tester, FakeService service) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [schedulerServiceProvider.overrideWithValue(service)],
      child: const AirplaneModeSchedulerApp(),
    ),
  );
  await tester.pumpAndSettle();
}

class FakeService extends SchedulerService {
  FakeService([Map<Object?, Object?>? initial])
    : initial = initial ?? snapshotData;

  final Map<Object?, Object?> initial;
  final quickSleep = Completer<Map<Object?, Object?>>();
  final opened = <String>[];
  final requests = <String>[];
  int quickSleepCalls = 0;
  Map<String, Object?>? saved;

  @override
  Stream<SchedulerSnapshot> get updates => const Stream.empty();

  @override
  Future<void> open(String method) async {
    opened.add(method);
  }

  @override
  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    requests.add(method);
    if (method == 'quickSleep') {
      quickSleepCalls++;
      return quickSleep.future;
    }
    if (method == 'saveSchedule') {
      saved = arguments;
      return {...initial, 'savedId': arguments?['id']};
    }
    if (method == 'diagnosticReport') {
      return {'report': 'Full trace\nTwo lines'};
    }
    if (method == 'history') {
      return {
        'entries': [
          {
            'enable': 0,
            'observed': 1,
            'outcome': 'unsupported',
            'reason': 'root revoked',
            'source': 'restoration retry',
            'executedAt': 1796079600000,
          },
        ],
      };
    }
    return method == 'snapshot' ? initial : snapshotData;
  }
}
