import 'package:airplane_mode_scheduler/design/glyph.dart';
import 'dart:async';

import 'package:airplane_mode_scheduler/main.dart' as application;
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import 'scheduler_service_test.dart' show snapshotData;

final class SlowAppearance extends InMemorySharedPreferencesAsync {
  SlowAppearance(this.ready) : super.empty();
  final Completer<String?> ready;

  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) =>
      ready.future;
}

class _StartupService extends SchedulerService {
  final snapshots = <Completer<Map<Object?, Object?>>>[];
  final events = StreamController<SchedulerSnapshot>();
  @override
  Stream<SchedulerSnapshot> get updates => events.stream;

  @override
  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? arguments,
  ]) {
    expect(method, 'snapshot');
    final response = Completer<Map<Object?, Object?>>();
    snapshots.add(response);
    return response.future;
  }
}

void main() {
  testWidgets(
    'starts native scheduling while saved theme and route are unresolved',
    (tester) async {
      final appearance = Completer<String?>();
      final routes = Completer<Map<String, String>>();
      final authoritative = Completer<Map<Object?, Object?>>();
      var snapshotCalls = 0;
      SharedPreferencesAsyncPlatform.instance = SlowAppearance(appearance);
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = null);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.airplane.scheduler/updates'),
        (_) async => null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.airplane.scheduler/setup'),
        (_) => routes.future,
      );
      messenger.setMockMethodCallHandler(SchedulerService.methodChannel, (
        call,
      ) {
        if (call.method == 'snapshot') {
          snapshotCalls++;
          return authoritative.future;
        }
        return Future<Object?>.value();
      });

      final launched = application.main();
      await tester.pump();
      expect(snapshotCalls, 1);
      expect(find.text('Go Airplane'), findsNothing);
      expect(find.text('Go Airplane'), findsNothing);
      routes.complete({'stage': 'complete'});
      await tester.pump();
      expect(find.text('Go Airplane'), findsNothing);
      appearance.complete('blue/dark');
      await launched;
      await tester.pump();
      expect(find.text('Checking schedules…'), findsOneWidget);
      expect(
        Theme.of(
          tester.element(find.text('Checking schedules…')),
        ).colorScheme.primary,
        Palette.blue.scheme(Brightness.dark).primary,
      );
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Glyph.plus))
            .onPressed,
        isNull,
      );
      authoritative.complete(snapshotData);
      await tester.pumpAndSettle();
      expect(find.text('OFF'), findsOneWidget);
      expect(snapshotCalls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'refresh shares in-flight work and follows up once after Android Settings',
    () async {
      final service = _StartupService();
      final container = ProviderContainer(
        overrides: [schedulerServiceProvider.overrideWithValue(service)],
      );
      final notifier = container.read(scheduleProvider.notifier);
      addTearDown(() async {
        container.dispose();
        await service.events.close();
      });
      final startup = notifier.refresh();
      expect(identical(startup, notifier.refresh()), isTrue);
      notifier.refresh(afterExternalChange: true);
      notifier.refresh(afterExternalChange: true);
      expect(service.snapshots, hasLength(1));
      service.snapshots.first.complete({
        ...snapshotData,
        'snapshotRevision': 1,
      });
      await Future<void>.delayed(Duration.zero);
      expect(service.snapshots, hasLength(2));
      service.events.add(
        SchedulerSnapshot({
          ...snapshotData,
          'snapshotRevision': 3,
          'exact': true,
        }),
      );
      await Future<void>.delayed(Duration.zero);
      service.snapshots.last.complete({
        ...snapshotData,
        'snapshotRevision': 2,
        'exact': false,
      });
      await startup;
      expect(container.read(scheduleProvider).valueOrNull!.exact, isTrue);
    },
  );
}
