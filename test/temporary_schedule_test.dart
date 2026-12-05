import 'dart:async';

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:airplane_mode_scheduler/widgets/duration_choice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scheduler_service_test.dart' show legacySchedule, snapshotData;

final fixtureDay = DateTime(2026, 12, 12, 22);
final originalEnd = fixtureDay.add(const Duration(hours: 9));
const occurrenceDate = '2026-12-12';
const fixtureId = 'legacy-id';
const night = 'Night schedule';

class TemporaryFixture extends SchedulerService {
  TemporaryFixture({
    bool empty = false,
    this.overlap = false,
    bool active = false,
    String? exception,
    bool setup = false,
    bool recovery = false,
    bool paused = false,
    DateTime? starts,
    int? length,
    this.maxExtension,
  }) {
    start = starts ?? fixtureDay;
    end = length == null ? originalEnd : start.add(Duration(minutes: length));
    dated = {
      'date': occurrenceDate,
      'start': start.millisecondsSinceEpoch,
      'end': end.millisecondsSinceEpoch,
      'maxDelay': end.difference(start).inMinutes - 1,
    };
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
                'enableTime': '{"hour":${start.hour},"minute":${start.minute}}',
                'disableTime': '{"hour":${end.hour},"minute":${end.minute}}',
                'daysOfWeek': '[false,false,false,false,false,true,false]',
                'isEnabled': 1,
              },
            ],
      'statuses': empty
          ? <String, String>{}
          : {fixtureId: active ? 'active' : 'armed'},
      'upcomingOccurrences': empty ? {} : {fixtureId: dated},
      'nextOn': empty
          ? null
          : start.add(Duration(days: active ? 7 : 0)).millisecondsSinceEpoch,
      'nextSessionEnd': empty
          ? null
          : end.add(Duration(days: active ? 7 : 0)).millisecondsSinceEpoch,
      if (recovery) 'restorationFailed': true,
      if (active) ...{
        'scheduleWantsOn': true,
        'restorationOwned': true,
        'nextOff': dated['end'],
        'quickSession': {
          'end': fixtureDay
              .add(const Duration(minutes: 45))
              .millisecondsSinceEpoch,
          if (maxExtension != null) 'maxExtension': maxExtension,
        },
      },
      if (paused) ...{
        'manualUntil': dated['end'],
        'overrideReason': 'android_off',
      },
    };
    if (exception != null) _setException(exception);
  }

  late final Map<Object?, Object?> data;
  late final DateTime start;
  late final DateTime end;
  late final Map<String, Object?> dated;
  final bool overlap;
  final int? maxExtension;
  bool requireReview = false;
  Map<String, Object?>? applyReview;
  bool deferPreviews = false;
  final pending = <int, Completer<Map<Object?, Object?>>>{};
  final changes = <(String, Map<String, Object?>)>[];

  @override
  Stream<SchedulerSnapshot> get updates => const Stream.empty();

  void _setException(String action, {int delay = 30}) {
    data['occurrenceExceptions'] = action == 'undo'
        ? {}
        : {
            fixtureId: [
              {
                ...dated,
                'skip': action == 'skip',
                if (action == 'delay')
                  'adjusted': start
                      .add(Duration(minutes: delay))
                      .millisecondsSinceEpoch,
              },
            ],
          };
    data['nextOn'] = start
        .add(
          Duration(
            days: action == 'skip' ? 7 : 0,
            minutes: action == 'delay' ? delay : 0,
          ),
        )
        .millisecondsSinceEpoch;
    data['nextSessionEnd'] = end
        .add(Duration(days: action == 'skip' ? 7 : 0))
        .millisecondsSinceEpoch;
  }

  Map<String, Object?> _preview(Map<String, Object?> args) {
    final action = args['action'];
    final minutes = args['minutes'] as int? ?? 30;
    final activeQuick = data['quickSession'] as Map?;
    final previousEnd = action == 'extend'
        ? (activeQuick?['end'] as int?)
        : null;
    final quickEnd =
        (previousEnd == null
                ? fixtureDay
                : DateTime.fromMillisecondsSinceEpoch(previousEnd))
            .add(Duration(minutes: minutes))
            .millisecondsSinceEpoch;
    return {
      'token': '$action:$minutes',
      if (action == 'start' || action == 'extend') ...{
        'quickEnd': quickEnd,
        'effectiveEnd': overlap ? dated['end'] : quickEnd,
        'durationLimit': action == 'extend' ? maxExtension ?? 1440 : 1440,
      },
      if (action == 'end' && overlap) 'remaining': night,
      ...dated,
      if (action == 'delay') ...{
        'durationLimit': dated['maxDelay'],
        'adjusted': start
            .add(Duration(minutes: minutes))
            .millisecondsSinceEpoch,
      },
      if (overlap) 'other': true,
    };
  }

  void completePreview(int minutes, {String action = 'start'}) => pending
      .remove(minutes)!
      .complete(_preview({'action': action, 'minutes': minutes}));

  @override
  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final args = arguments ?? {};
    if (method == 'temporaryPreview' || method == 'temporaryApply') {
      changes.add((method, args));
    }
    if (method == 'temporaryPreview') {
      if (args['minutes'] case final int minutes when deferPreviews) {
        return (pending[minutes] = Completer<Map<Object?, Object?>>()).future;
      }
      return _preview(args);
    }
    if (method == 'temporaryApply') {
      if (applyReview case final review?) {
        applyReview = null;
        return {'temporaryPreview': review};
      }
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

Future<void> openDelay(WidgetTester tester) async {
  await openTemporaryMenu(tester);
  await tester.tap(find.text('Delay next start'));
  await tester.pumpAndSettle();
}

Finder choice(String label) => find.widgetWithText(DurationChoice, label);
Finder confirmation(String label) => find.widgetWithText(FilledButton, label);

void main() {
  testWidgets(
    'duration choices separate selection and availability in every appearance',
    (tester) async {
      final semantics = tester.ensureSemantics();
      for (final palette in Palette.values) {
        for (final brightness in Brightness.values) {
          final theme = productTheme(palette, brightness);
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Column(
                  children: [
                    DurationChoice(
                      label: 'Selected',
                      selected: true,
                      onTap: () {},
                    ),
                    DurationChoice(
                      label: 'Available',
                      selected: false,
                      onTap: () {},
                    ),
                    const DurationChoice(
                      label: 'Disabled',
                      selected: false,
                      onTap: null,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          Material surface(String label) => tester.widget(
            find.descendant(of: choice(label), matching: find.byType(Material)),
          );
          final selected = surface('Selected');
          final available = surface('Available');
          expect(selected.color, isNot(available.color));
          expect(
            (selected.shape! as RoundedRectangleBorder).side.color,
            theme.colorScheme.primary,
          );
          expect(find.byIcon(Icons.check_rounded), findsOneWidget);
          for (final label in ['Selected', 'Available', 'Disabled']) {
            final text = tester.widget<Text>(find.text(label));
            final foreground = text.style!.color!.computeLuminance();
            final background = surface(label).color!.computeLuminance();
            final contrast = foreground > background
                ? (foreground + .05) / (background + .05)
                : (background + .05) / (foreground + .05);
            expect(
              contrast,
              greaterThanOrEqualTo(4.5),
              reason: '$palette $brightness $label',
            );
            expect(
              tester.getSize(choice(label)).height,
              greaterThanOrEqualTo(48),
            );
            expect(
              tester.getSemantics(find.bySemanticsLabel(label)),
              matchesSemantics(
                label: label,
                isButton: true,
                hasSelectedState: true,
                isSelected: label == 'Selected',
                isInMutuallyExclusiveGroup: true,
                hasEnabledState: true,
                isEnabled: label != 'Disabled',
                hasTapAction: label != 'Disabled',
              ),
            );
          }
        }
      }
      semantics.dispose();
    },
  );

  testWidgets(
    'delay opens on a valid preset and accepts only a valid Custom delay',
    (tester) async {
      final service = TemporaryFixture(length: 30);
      await mountTemporary(tester, service);
      await openDelay(tester);
      expect(
        tester.widget<DurationChoice>(choice('15 minutes')).selected,
        isTrue,
      );
      expect(tester.widget<DurationChoice>(choice('30 minutes')).onTap, isNull);
      expect(tester.widget<DurationChoice>(choice('1 hour')).onTap, isNull);
      expect(tester.widget<DurationChoice>(choice('2 hours')).onTap, isNull);
      expect(service.changes.single.$2['minutes'], 15);
      expect(find.text('15 min later'), findsOneWidget);
      await tester.tap(choice('Custom delay'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<DurationChoice>(choice('Custom delay')).selected,
        isTrue,
      );
      expect(service.changes.length, 1);
      final input = find.widgetWithText(TextField, 'Minutes');
      await tester.enterText(input, '30');
      await tester.pumpAndSettle();
      expect(find.text('Choose a delay from 1 to 29 minutes.'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(confirmation('Delay start')).onPressed,
        isNull,
      );
      await tester.enterText(input, '1.5');
      await tester.pumpAndSettle();
      expect(
        find.text('Use whole numbers, with minutes from 0 to 59.'),
        findsOneWidget,
      );
      expect(
        tester.widget<FilledButton>(confirmation('Delay start')).onPressed,
        isNull,
      );
      expect(service.changes.length, 1);
      await tester.enterText(input, '5');
      await tester.pumpAndSettle();
      expect(find.text('5 min later'), findsOneWidget);
      await tester.tap(confirmation('Delay start'));
      await tester.pumpAndSettle();
      expect(service.changes.last.$2['token'], 'delay:5');
    },
  );

  testWidgets(
    'a short occurrence selects Custom delay, and a one-minute occurrence offers an explicit Skip',
    (tester) async {
      final service = TemporaryFixture(length: 12);
      await mountTemporary(tester, service);
      await openDelay(tester);
      expect(
        tester.widget<DurationChoice>(choice('Custom delay')).selected,
        isTrue,
      );
      expect(service.changes.single.$2['minutes'], 1);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      final shortest = TemporaryFixture(length: 1);
      await mountTemporary(tester, shortest);
      await openDelay(tester);
      expect(find.text('This session is too short to delay.'), findsOneWidget);
      expect(
        tester.widget<DurationChoice>(choice('Custom delay')).onTap,
        isNull,
      );
      expect(shortest.changes, isEmpty);
      await tester.tap(find.text('Skip next session instead'));
      await tester.pumpAndSettle();
      expect(find.text('Skip next session?'), findsOneWidget);
      expect(shortest.changes.single.$1, 'temporaryPreview');
      await tester.tap(confirmation('Skip session'));
      await tester.pumpAndSettle();
      expect(shortest.changes.last.$2['action'], 'skip');
    },
  );

  testWidgets('extension uses the remaining Quick session limit', (
    tester,
  ) async {
    final service = TemporaryFixture(active: true, maxExtension: 20);
    await mountTemporary(tester, service);
    await tester.tap(find.text('Extend session'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<DurationChoice>(choice('Add 15 minutes')).selected,
      isTrue,
    );
    expect(
      tester.widget<DurationChoice>(choice('Add 30 minutes')).onTap,
      isNull,
    );
    expect(service.changes.single.$2['minutes'], 15);
    expect(find.text('11:00 PM'), findsOneWidget);
  });

  testWidgets(
    'rapid selection preserves dialog and action bounds and rejects obsolete replies',
    (tester) async {
      final service = TemporaryFixture()..deferPreviews = true;
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      service.completePreview(30);
      await tester.pumpAndSettle();
      final dialog = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );
      final button = confirmation('Start session');
      final before = (tester.getRect(dialog), tester.getRect(button));
      for (final label in ['15 minutes', '1 hour']) {
        await tester.tap(choice(label));
        await tester.pump();
        expect(tester.widget<DurationChoice>(choice(label)).selected, isTrue);
        expect(tester.widget<FilledButton>(button).onPressed, isNull);
        expect((tester.getRect(dialog), tester.getRect(button)), before);
        expect(find.text('10:30 PM'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
      }
      await tester.tap(button, warnIfMissed: false);
      expect(
        service.changes.every((call) => call.$1 == 'temporaryPreview'),
        isTrue,
      );
      service.completePreview(60);
      await tester.pumpAndSettle();
      expect((tester.getRect(dialog), tester.getRect(button)), before);
      expect(find.text('11:00 PM'), findsOneWidget);
      service.completePreview(15);
      await tester.pumpAndSettle();
      expect(find.text('11:00 PM'), findsOneWidget);
      expect(find.text('10:15 PM'), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(service.changes.last.$2, {
        'action': 'start',
        'minutes': 60,
        'token': 'start:60',
      });
    },
  );

  testWidgets(
    'preview failures block confirmation and a dismissed preview cannot update the dialog',
    (tester) async {
      final service = TemporaryFixture()..deferPreviews = true;
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      service.completePreview(30);
      await tester.pumpAndSettle();
      await tester.tap(choice('15 minutes'));
      await tester.pump();
      service.pending
          .remove(15)!
          .completeError(StateError('Schedule unavailable.'));
      await tester.pumpAndSettle();
      expect(find.text('Schedule unavailable.'), findsOneWidget);
      expect(find.text('10:30 PM'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(confirmation('Start session')).onPressed,
        isNull,
      );
      await tester.tap(find.text('Retry preview'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      service.completePreview(15);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'native review can invalidate a delay without mutating the schedule',
    (tester) async {
      final service = TemporaryFixture()
        ..applyReview = {
          'durationLimit': 19,
          'validation': 'Choose a delay from 1 to 19 minutes.',
          'end': fixtureDay
              .add(const Duration(minutes: 20))
              .millisecondsSinceEpoch,
        };
      await mountTemporary(tester, service);
      await openDelay(tester);
      await tester.tap(confirmation('Delay start'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a delay from 1 to 19 minutes.'), findsOneWidget);
      expect(tester.widget<DurationChoice>(choice('30 minutes')).onTap, isNull);
      expect(
        tester.widget<FilledButton>(confirmation('Delay start')).onPressed,
        isNull,
      );
      expect(service.data['occurrenceExceptions'], isNull);
    },
  );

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
    expect(find.text('30 min later'), findsOneWidget);
    expect(find.text('Original session'), findsNothing);
    expect(find.text('Adjusted session'), findsNothing);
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
