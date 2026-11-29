import 'dart:async';

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scheduler_service_test.dart' show snapshotData;

void main() {
  testWidgets('stock device can enter Settings and open Android controls', (
    tester,
  ) async {
    final service = FakeService();
    await openApp(tester, service);

    expect(find.text('Automatic switching needs setup'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No root provider detected'), findsOneWidget);

    await tester.tap(find.text('Open Android airplane-mode settings'));
    await tester.pumpAndSettle();
    expect(service.opened, ['airplaneSettings']);
  });

  testWidgets('repeated Quick Sleep taps wait for the in-flight operation', (
    tester,
  ) async {
    final service = FakeService();
    await openApp(tester, service);

    await tester.tap(find.text('Quick Sleep Mode'));
    await tester.tap(find.text('Quick Sleep Mode'));
    expect(service.quickSleepCalls, 1);
    service.quickSleep.complete({
      ...snapshotData,
      'savedId': 'quick-sleep',
      'statuses': {'quick-sleep': 'unsupported'},
    });
    await tester.pumpAndSettle();
    expect(
      find.text('Schedule saved. Authorize root to automate it.'),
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
    expect(find.text('Turn OFF'), findsOneWidget);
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
      'overrideReason': 'android_off',
      'scheduleWantsOn': true,
      'restorationOwned': true,
    });
    await openApp(tester, service);
    expect(find.text('Automation paused'), findsOneWidget);
    expect(find.textContaining('may turn airplane mode on'), findsOneWidget);
    expect(
      find.text('The scheduler still owes an OFF command.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Resume automation'));
    await tester.pumpAndSettle();
    expect(service.requests, contains('resumeAutomation'));
    expect(find.text('Automation paused'), findsNothing);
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
    expect(
      find.text('Connectivity restoration needs attention'),
      findsOneWidget,
    );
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
      'transitionPending': true,
      'commandPhase': 'running',
      'commandTarget': true,
    });
    await openApp(tester, service);
    expect(find.textContaining('Next OFF  Tomorrow'), findsOneWidget);
    expect(find.text('Waiting for the ON command to finish'), findsOneWidget);
    expect(find.text('Automation paused'), findsNothing);
    expect(find.text('Connectivity restoration needs attention'), findsNothing);
    await tester.tap(find.text('Android Settings'));
    await tester.pumpAndSettle();
    expect(service.opened, ['airplaneSettings']);
  });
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
