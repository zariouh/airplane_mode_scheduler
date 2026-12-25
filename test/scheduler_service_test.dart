import 'package:airplane_mode_scheduler/models/schedule_model.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only Smart accepts zero, old snapshots keep their duration', () {
    for (final policy in ['manual', 'timed']) {
      expect(
        () => SchedulerSnapshot({
          ...snapshotData,
          'interruptionPolicy': policy,
          'interruptionDelay': 0,
        }),
        throwsFormatException,
      );
    }
    final legacy = SchedulerSnapshot({
      ...snapshotData,
      'interruptionDelay': 60,
    });
    expect(legacy.waitFor(InterruptionPolicy.smart), 60);
    final smart = SchedulerSnapshot({
      ...snapshotData,
      'interruptionPolicy': 'smart',
      'interruptionDelay': 0,
      'positiveDelay': 10,
    });
    expect(smart.waitFor(InterruptionPolicy.timed), 10);
    expect(smart.waitFor(InterruptionPolicy.smart), 0);
  });
  test(
    'missing or malformed resume preferences cannot impersonate manual mode',
    () {
      for (final key in ['interruptionPolicy', 'interruptionDelay']) {
        final incomplete = {...snapshotData}..remove(key);
        expect(() => SchedulerSnapshot(incomplete), throwsFormatException);
        for (final invalid in [null, 'unknown', 7, true]) {
          expect(
            () => SchedulerSnapshot({...incomplete, key: invalid}),
            throwsFormatException,
          );
        }
      }
    },
  );

  test('rejects equal endpoints, invalid minutes and empty weekdays', () {
    const monday = [true, false, false, false, false, false, false];
    expect(validateSchedule(1320, 420, monday), isNull);
    expect(validateSchedule(420, 420, monday), isNotNull);
    expect(validateSchedule(-1, 420, monday), isNotNull);
    expect(validateSchedule(1320, 1440, monday), isNotNull);
    expect(validateSchedule(1320, 420, List.filled(7, false)), isNotNull);
    expect(validateSchedule(1320, 420, [true]), isNotNull);
  });

  test('legacy row retains identity, disabled state and timestamps', () {
    final schedule = Schedule.fromMap(legacySchedule);
    expect(schedule.id, 'legacy-id');
    expect(schedule.isEnabled, isFalse);
    expect(schedule.createdAt, DateTime.parse('2026-04-03T16:00:00'));
    expect(schedule.lastExecuted, DateTime.parse('2026-04-06T22:00:00'));
    expect(schedule.toMap(), {
      ...legacySchedule,
      'wifiStart': 'system',
      'wifiEnd': 'system',
    });
    for (final start in WifiChoice.values) {
      for (final end in WifiChoice.values) {
        final saved = schedule.copyWith(wifiStart: start, wifiEnd: end);
        expect(Schedule.fromJson(saved.toJson()).toMap(), saved.toMap());
      }
    }
    expect(
      () => Schedule.fromMap({...legacySchedule, 'wifiStart': 'on'}),
      throwsFormatException,
    );
    expect(
      () => Schedule.fromMap({
        ...legacySchedule,
        'wifiStart': 'on',
        'wifiEnd': 'invalid',
      }),
      throwsFormatException,
    );
  });

  test('desired enabled state is independent from native readiness', () {
    final snapshot = SchedulerSnapshot({
      ...snapshotData,
      'schedules': [
        {...legacySchedule, 'isEnabled': 1},
      ],
      'statuses': {'legacy-id': 'failed'},
    });
    expect(snapshot.schedules.single.isEnabled, isTrue);
    expect(snapshot.statusOf('legacy-id'), ScheduleStatus.failed);
    expect(snapshot.observed, isFalse);
    expect(snapshot.root, 'unavailable');
  });

  test('native transition instants use this device time zone', () {
    const time = 1796079600000;
    final snapshot = SchedulerSnapshot({...snapshotData, 'nextOff': time});
    expect(snapshot.nextOff!.millisecondsSinceEpoch, time);
    expect(snapshot.nextOff!.isUtc, isFalse);
  });
}

final legacySchedule = <String, dynamic>{
  'id': 'legacy-id',
  'name': 'Old schedule',
  'description': 'Stored on v1',
  'enableTime': '{"hour":22,"minute":0}',
  'disableTime': '{"hour":7,"minute":0}',
  'daysOfWeek': '[true,false,false,false,false,false,false]',
  'isEnabled': 0,
  'createdAt': '2026-04-03T16:00:00.000',
  'lastExecuted': '2026-04-06T22:00:00.000',
};

final snapshotData = <Object?, Object?>{
  'interruptionPolicy': 'manual',
  'interruptionDelay': 15,
  'schedules': <Object?>[],
  'statuses': <String, String>{},
  'observed': false,
  'exact': false,
  'root': 'unavailable',
  'restorationFailed': false,
  'notifications': false,
  'notificationsAllowed': false,
};
