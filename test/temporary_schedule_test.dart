import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scheduler_service_test.dart' show legacySchedule, snapshotData;

final fixtureDay = DateTime(2026, 12, 12, 22);
final originalEnd = fixtureDay.add(const Duration(hours: 9));
const occurrenceDate = '2026-12-12';
const fixtureId = 'legacy-id';
const night = 'Night schedule';
final occurrence = <String, Object?>{
  'date': occurrenceDate,
  'start': fixtureDay.millisecondsSinceEpoch,
  'end': originalEnd.millisecondsSinceEpoch,
};

class TemporaryFixture extends SchedulerService {
  TemporaryFixture({
    bool empty = false,
    this.overlap = false,
    bool active = false,
    String? exception,
    bool setup = false,
    bool recovery = false,
    bool paused = false,
  }) {
    data = {
      ...snapshotData,
      'root': setup ? 'available' : 'authorized',
      'exact': !setup,
      'switchingCapability': setup ? 'unknown' : 'supported',
      'observed': (active || recovery) && !paused,
      'schedules': empty
          ? []
          : [
              {
                ...legacySchedule,
                'name': night,
                'description': '',
                'daysOfWeek': '[false,false,false,false,false,true,false]',
                'isEnabled': 1,
              },
            ],
      'statuses': empty
          ? <String, String>{}
          : {fixtureId: active ? 'active' : 'armed'},
      'upcomingOccurrences': empty ? {} : {fixtureId: occurrence},
      'nextOn': empty
          ? null
          : fixtureDay
                .add(Duration(days: active ? 7 : 0))
                .millisecondsSinceEpoch,
      'nextSessionEnd': empty
          ? null
          : originalEnd
                .add(Duration(days: active ? 7 : 0))
                .millisecondsSinceEpoch,
      if (recovery) 'restorationFailed': true,
      if (active) ...{
        'scheduleWantsOn': true,
        'restorationOwned': true,
        'nextOff': occurrence['end'],
        'quickSession': {
          'end': fixtureDay
              .add(const Duration(minutes: 45))
              .millisecondsSinceEpoch,
        },
      },
      if (paused) ...{
        'manualUntil': occurrence['end'],
        'overrideReason': 'android_off',
      },
    };
    if (exception != null) _setException(exception);
  }

  late final Map<Object?, Object?> data;
  final bool overlap;
  bool requireReview = false;
  final changes = <(String, Map<String, Object?>)>[];

  @override
  Stream<SchedulerSnapshot> get updates => const Stream.empty();

  void _setException(String action, {int delay = 30}) {
    data['occurrenceExceptions'] = action == 'undo'
        ? {}
        : {
            fixtureId: [
              {
                ...occurrence,
                'skip': action == 'skip',
                if (action == 'delay')
                  'adjusted': fixtureDay
                      .add(Duration(minutes: delay))
                      .millisecondsSinceEpoch,
              },
            ],
          };
    data['nextOn'] = fixtureDay
        .add(
          Duration(
            days: action == 'skip' ? 7 : 0,
            minutes: action == 'delay' ? delay : 0,
          ),
        )
        .millisecondsSinceEpoch;
    data['nextSessionEnd'] = originalEnd
        .add(Duration(days: action == 'skip' ? 7 : 0))
        .millisecondsSinceEpoch;
  }

  Map<String, Object?> _preview(Map<String, Object?> args) {
    final action = args['action'];
    final minutes = args['minutes'] as int? ?? 30;
    final quickEnd = fixtureDay
        .add(Duration(minutes: minutes))
        .millisecondsSinceEpoch;
    return {
      'token': '$action:$minutes',
      if (action == 'start' || action == 'extend') ...{
        'quickEnd': quickEnd,
        'effectiveEnd': overlap ? occurrence['end'] : quickEnd,
      },
      if (action == 'end' && overlap) 'remaining': night,
      ...occurrence,
      if (action == 'delay')
        'adjusted': fixtureDay
            .add(Duration(minutes: minutes))
            .millisecondsSinceEpoch,
      if (overlap) 'other': true,
    };
  }

  @override
  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final args = arguments ?? {};
    if (method == 'temporaryPreview' || method == 'temporaryApply') {
      changes.add((method, args));
    }
    if (method == 'temporaryPreview') return _preview(args);
    if (method == 'temporaryApply') {
      if (requireReview) {
        requireReview = false;
        return {...data, 'temporaryPreview': _preview(args)};
      }
      final action = args['action'] as String;
      if (action == 'start' || action == 'extend') {
        final p = _preview(args);
        data.addAll({
          'quickSession': {'end': p['quickEnd']},
          'scheduleWantsOn': true,
          'restorationOwned': true,
          'observed': true,
          'nextOff': p['effectiveEnd'],
        });
      } else if (action == 'end') {
        data.remove('quickSession');
      } else {
        _setException(action, delay: args['minutes'] as int? ?? 30);
      }
    }
    return {...data};
  }
}

Future<void> mountTemporary(
  WidgetTester tester,
  TemporaryFixture service, {
  Appearance? appearance,
  Key? captureKey,
}) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: captureKey,
      child: ProviderScope(
        overrides: [
          schedulerServiceProvider.overrideWithValue(service),
          if (appearance != null)
            initialAppearance.overrideWithValue(appearance),
        ],
        child: const AirplaneModeSchedulerApp(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openTemporaryMenu(WidgetTester tester) async {
  final menu = find.byTooltip('Options for $night');
  await tester.scrollUntilVisible(menu.hitTestable(), 120);
  await tester.pumpAndSettle();
  await tester.tap(menu);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a paused standalone Quick session explains manual Resume', (
    tester,
  ) async {
    final service = TemporaryFixture(empty: true, active: true, paused: true)
      ..data['manualUntil'] = DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch
      ..data['nextOff'] = DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch;
    await mountTemporary(tester, service);
    expect(
      find.text('Resuming now turns airplane mode back on.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Resume now'));
    await tester.pumpAndSettle();
    expect(find.text('Scheduling is still paused.'), findsOneWidget);
  });

  testWidgets(
    'Quick duration selection previews overlap and requires approval',
    (tester) async {
      final service = TemporaryFixture(overlap: true)..requireReview = true;
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      expect(service.changes.last.$2['minutes'], 30);
      expect(find.textContaining('recurring schedule extends'), findsOneWidget);
      await tester.tap(find.text('Custom duration'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter 1 minute'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Start session'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.widgetWithText(TextField, 'Hours'), '1');
      await tester.enterText(find.widgetWithText(TextField, 'Minutes'), '5');
      await tester.pumpAndSettle();
      expect(service.changes.last.$2['minutes'], 65);
      expect(
        service.changes.any((call) => call.$1 == 'temporaryApply'),
        isFalse,
      );
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Review the updated times'), findsOneWidget);
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      expect(find.text('Quick session active'), findsOneWidget);
      expect(find.text('Extend session'), findsOneWidget);
      expect(find.text('End session'), findsOneWidget);
    },
  );

  testWidgets('schedule menu replaces a skip with a delay and exposes Undo', (
    tester,
  ) async {
    final service = TemporaryFixture();
    await mountTemporary(tester, service);
    await openTemporaryMenu(tester);
    await tester.tap(find.text('Skip next session'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('recurring schedule stays enabled'),
      findsOneWidget,
    );
    await tester.tap(find.text('Skip session'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Next session skipped'), findsOneWidget);
    await openTemporaryMenu(tester);
    await tester.tap(find.text('Delay next start'));
    await tester.pumpAndSettle();
    expect(find.text('Original session'), findsOneWidget);
    expect(find.text('Adjusted session'), findsOneWidget);
    await tester.tap(find.text('Delay start'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Next session ·'), findsOneWidget);
    final undo = find.text('Undo');
    await tester.ensureVisible(undo);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(find.text('Undo temporary change?'), findsOneWidget);
    await tester.tap(find.text('Undo change'));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    expect(service.changes.last.$2['date'], occurrenceDate);
  });
}
