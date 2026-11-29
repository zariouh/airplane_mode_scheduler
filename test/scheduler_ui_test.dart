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
  final quickSleep = Completer<Map<Object?, Object?>>();
  final opened = <String>[];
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
    return snapshotData;
  }
}
