import 'package:flutter/services.dart';

import '../models/schedule_model.dart';

enum ScheduleStatus { active, armed, inactive, pending, failed, unsupported }

enum SwitchingMethod {
  root('Root access', 'Use root access to switch airplane mode automatically.'),
  nightzuku('Nightzuku', 'Uses the Nightzuku service.'),
  assistant('Digital assistant', 'Uses Android’s default assistant role.');

  const SwitchingMethod(this.label, this.description);
  final String label;
  final String description;
}

enum AirplaneControlAccess {
  ready,
  pending,
  required,
  denied,
  unavailable,
  unsupported,
  unverified,
}

String waitLabel(int minutes) =>
    minutes == 0 ? 'Immediately' : '$minutes minutes';

const interruptionDelays = [5, 10, 15, 30, 60];

enum InterruptionPolicy {
  manual('Manually', 'Airplane mode stays off until you resume it.'),
  timed(
    'After a delay',
    'Turns back on after the wait, even if you’re using your phone.',
  ),
  smart(
    'When locked',
    'Turns back on after the wait, once your phone is locked and the screen is off.',
  );

  const InterruptionPolicy(this.label, this.description);
  final String label;
  final String description;

  static InterruptionPolicy? read(Object? raw) =>
      values.where((policy) => policy.name == raw).firstOrNull;
}

enum ObserverReason { expired, lost, denied }

enum SmartResumeFollowUp {
  standard(
    'standard',
    'Scheduled checks',
    'Checks again after 15 minutes, then 30 minutes later. Android may delay these checks.',
  ),
  androidManaged(
    'android_managed',
    'Android-managed',
    'Checks when Android considers your phone idle or when Go Airplane detects it locking.',
  ),
  onDemand(
    'on_demand',
    'On-demand observer',
    'Watches for your phone to lock after a pause, even when the app is closed.',
  );

  const SmartResumeFollowUp(this.wire, this.label, this.description);
  final String wire;
  final String label;
  final String description;

  static SmartResumeFollowUp? read(Object? raw) =>
      values.where((mode) => mode.wire == raw).firstOrNull;
}

class SchedulerSnapshot {
  SchedulerSnapshot(Map<Object?, Object?> data)
    : schedules = (data['schedules'] as List<Object?>)
          .map((row) => Schedule.fromMap(Map<String, dynamic>.from(row as Map)))
          .toList(growable: false),
      statuses = Map<String, String>.from(data['statuses'] as Map),
      _presetScheduleIds = Map<String, String>.from(
        data['presetScheduleIds'] as Map? ?? const {},
      ),
      observed = data['observed'] as bool?,
      quickEnd = _time((data['quickSession'] as Map?)?['end']),
      maxQuickExtension =
          (data['quickSession'] as Map?)?['maxExtension'] as int?,
      upcomingOccurrences = (data['upcomingOccurrences'] as Map? ?? const {})
          .map(
            (id, occurrence) =>
                MapEntry(id as String, ScheduledOccurrence(occurrence as Map)),
          ),
      occurrenceExceptions = (data['occurrenceExceptions'] as Map? ?? const {})
          .map(
            (id, changes) => MapEntry(id as String, [
              for (final change in changes as List)
                ScheduledOccurrence(change as Map),
            ]),
          ),
      nextOn = _time(data['nextOn']),
      nextOff = _time(data['nextOff']),
      nextSessionEnd = _time(data['nextSessionEnd']),
      manualUntil = _time(data['manualUntil']),
      overrideReason = data['overrideReason'] as String?,
      scheduleWantsOn = data['scheduleWantsOn'] == true,
      restorationOwned = data['restorationOwned'] == true,
      scheduledOffAt = _time(data['scheduledOffAt']),
      keepOn = data['keepOn'] == true,
      transitionPending = data['transitionPending'] == true,
      commandPhase = data['commandPhase'] as String?,
      commandTarget = data['commandTarget'] as bool?,
      revision = data['snapshotRevision'] as int?,
      exact = data['exact'] == true,
      root = data['root'] as String,
      wifiControls = data['wifiControls'] != false,
      method = SwitchingMethod.values.byName(
        data['switchingMethod'] as String? ?? 'root',
      ),
      methodStatus = data['switchingStatus'] as String? ?? 'root',
      restorationFailed = data['restorationFailed'] == true,
      notifications = data['notifications'] == true,
      notificationsAllowed = data['notificationsAllowed'] == true,
      problemNotifications = data['problemNotifications'] == true,
      problemNotificationsAllowed =
          (data['problemNotificationsAllowed'] ??
              data['notificationsAllowed']) ==
          true,
      scheduleNotificationsAllowed =
          (data['scheduleNotificationsAllowed'] ??
              data['notificationsAllowed']) ==
          true,
      switchingCapability = data['switchingCapability'] as String? ?? 'unknown',
      sessionControls =
          (data['sessionControls'] ?? data['notifications']) == true,
      sessionNotificationsAllowed =
          (data['sessionNotificationsAllowed'] ??
              data['notificationsAllowed']) ==
          true,
      detectionUnavailable = data['detectionUnavailable'] == true,
      detectionChangeNotice = data['detectionChangeNotice'] == true,
      stayPaused = data['stayPaused'] == true,
      observerReason = ObserverReason.values
          .where((r) => r.name == data['observerReason'])
          .firstOrNull,
      interruptionPolicy =
          InterruptionPolicy.read(data['interruptionPolicy']) ??
          (throw const FormatException('Invalid automatic resume policy')),
      positiveDelay = switch (data['positiveDelay'] ??
          data['interruptionDelay']) {
        final int minutes when interruptionDelays.contains(minutes) => minutes,
        _ => 15,
      },
      smartImmediate =
          data['smartImmediate'] == true || data['interruptionDelay'] == 0,
      interruptionDelay = switch (data['interruptionDelay']) {
        0 when data['interruptionPolicy'] == 'smart' => 0,
        final int delay when interruptionDelays.contains(delay) => delay,
        _ => throw const FormatException('Invalid automatic resume wait'),
      },
      smartResumeFollowUp =
          SmartResumeFollowUp.read(data['smartResumeFollowUp']) ??
          SmartResumeFollowUp.standard,
      smartResumeFollowUpEffective = SmartResumeFollowUp.read(
        data['smartResumeFollowUpEffective'],
      ),
      smartResumeFollowUpFallback = data['smartResumeFollowUpFallback'] == true,
      observerBatteryAccess = data['observerBatteryAccess'] == true,
      observerFallback = data['observerFallback'] == true,
      observerStarting = data['observerStarting'] == true,
      autoResumeLimitReached = data['autoResumeLimitReached'] == true,
      autoResumePolicy = InterruptionPolicy.read(data['autoResumePolicy']),
      autoResumeAt = _time(data['autoResumeAt']),
      autoResumeWait = data['autoResumeWait'] as String?,
      autoResumePending = data['autoResumePending'] == true,
      pauseSession = data['pauseSession'] as String?,
      pauseToken = data['pauseToken'] as String?,
      operationReason = data['reason'] as String?;

  final List<Schedule> schedules;
  final Map<String, String> statuses;
  final Map<String, String> _presetScheduleIds;
  final bool? observed;
  final DateTime? quickEnd;
  final int? maxQuickExtension;
  final Map<String, ScheduledOccurrence> upcomingOccurrences;
  final Map<String, List<ScheduledOccurrence>> occurrenceExceptions;
  final DateTime? nextOn;
  final DateTime? nextOff;
  final DateTime? nextSessionEnd;
  final DateTime? manualUntil;
  final String? overrideReason;
  final bool scheduleWantsOn;
  final bool restorationOwned;
  final DateTime? scheduledOffAt;
  final bool keepOn;
  final bool transitionPending;
  final String? commandPhase;
  final bool? commandTarget;
  final int? revision;
  final bool exact;
  final String root;
  final bool wifiControls;
  final SwitchingMethod method;
  final String methodStatus;
  final bool restorationFailed;
  final bool notifications;
  final bool notificationsAllowed;
  final bool problemNotifications;
  final bool problemNotificationsAllowed;
  final bool scheduleNotificationsAllowed;
  final String switchingCapability;
  final bool sessionControls;
  final bool sessionNotificationsAllowed;
  final bool detectionUnavailable;
  final bool detectionChangeNotice;
  final bool stayPaused;
  final ObserverReason? observerReason;
  final InterruptionPolicy interruptionPolicy;
  final int interruptionDelay;
  final int positiveDelay;
  final bool smartImmediate;
  int waitFor(InterruptionPolicy policy) =>
      policy == InterruptionPolicy.smart && smartImmediate ? 0 : positiveDelay;
  final SmartResumeFollowUp smartResumeFollowUp;
  final SmartResumeFollowUp? smartResumeFollowUpEffective;
  final bool smartResumeFollowUpFallback;
  final bool observerBatteryAccess;
  final bool observerFallback;
  final bool observerStarting;
  final bool autoResumeLimitReached;
  final InterruptionPolicy? autoResumePolicy;

  // The request is separate from an automatic ON command already in progress.
  bool get hasAutomaticResumeRequest => autoResumePolicy != null;

  final DateTime? autoResumeAt;
  final String? autoResumeWait;
  final bool autoResumePending;
  final String? pauseSession;
  final String? pauseToken;
  final String? operationReason;

  AirplaneControlAccess get airplaneControlAccess =>
      switch ((root, switchingCapability)) {
        ('authorized', 'supported') => AirplaneControlAccess.ready,
        _ when transitionPending => AirplaneControlAccess.pending,
        ('authorized', 'unsupported') => AirplaneControlAccess.unsupported,
        ('available', _) => AirplaneControlAccess.required,
        ('denied', _) => AirplaneControlAccess.denied,
        ('unavailable', _) => AirplaneControlAccess.unavailable,
        _ => AirplaneControlAccess.unverified,
      };

  bool get essentialAccessReady =>
      exact && airplaneControlAccess == AirplaneControlAccess.ready;

  Schedule? savedPreset(SchedulePreset preset) {
    final id = _presetScheduleIds[preset.id] ?? preset.id;
    return schedules.where((schedule) => schedule.id == id).firstOrNull;
  }

  ScheduleStatus statusOf(String id) =>
      ScheduleStatus.values.byName(statuses[id] ?? 'failed');

  static DateTime? _time(Object? value) =>
      value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;
}

class ScheduledOccurrence {
  ScheduledOccurrence(Map data)
    : date = data['date'] as String,
      start = DateTime.fromMillisecondsSinceEpoch(data['start'] as int),
      end = DateTime.fromMillisecondsSinceEpoch(data['end'] as int),
      maxDelay =
          data['maxDelay'] as int? ??
          ((data['end'] as int) - (data['start'] as int) - 1) ~/ 60000,
      adjusted = SchedulerSnapshot._time(data['adjusted']),
      skipped = data['skip'] == true;

  final String date;
  final DateTime start;
  final DateTime end;
  final int maxDelay;
  final DateTime? adjusted;
  final bool skipped;
}

class SchedulerService {
  const SchedulerService();

  static const methodChannel = MethodChannel(
    'com.airplane.scheduler/scheduler',
  );
  static const _events = EventChannel('com.airplane.scheduler/updates');

  Stream<SchedulerSnapshot> get updates => _events.receiveBroadcastStream().map(
    (event) => SchedulerSnapshot(Map<Object?, Object?>.from(event as Map)),
  );

  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final channel = switch (method) {
      'readSetupStage' ||
      'saveSetupStage' => const MethodChannel('com.airplane.scheduler/setup'),
      _ => methodChannel,
    };
    final response = await channel.invokeMapMethod<Object?, Object?>(
      method,
      arguments,
    );
    if (response == null) {
      throw StateError('Android returned no scheduling result.');
    }
    if (response['error'] case final String error) throw StateError(error);
    return response;
  }

  Future<void> open(String method) => methodChannel.invokeMethod<void>(method);
}

String? validateSchedule(
  int enableMinutes,
  int disableMinutes,
  List<bool> weekdays,
) {
  if (enableMinutes < 0 ||
      enableMinutes >= 1440 ||
      disableMinutes < 0 ||
      disableMinutes >= 1440) {
    return 'Select valid start and end times.';
  }
  if (enableMinutes == disableMinutes) {
    return 'Start and end times must differ.';
  }
  if (weekdays.length != 7 || !weekdays.any((selected) => selected)) {
    return 'Select at least one start day.';
  }
  return null;
}
