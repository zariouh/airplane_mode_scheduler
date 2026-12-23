import 'dart:async';

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:airplane_mode_scheduler/utils/format_transition.dart';
import 'package:airplane_mode_scheduler/widgets/duration_choice.dart';
import 'package:airplane_mode_scheduler/widgets/temporary_schedule_dialog.dart';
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
Finder field(String label) => find.widgetWithText(TextField, label);
final dialogSurface = find.descendant(
  of: find.byType(Dialog),
  matching: find.byWidgetPredicate(
    (widget) => widget is Material && widget.type == MaterialType.card,
  ),
);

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
      expect(find.text('Delay start by'), findsOneWidget);
      expect(find.byType(DurationChoice), findsNothing);
      expect(service.changes.length, 1);
      final input = find.widgetWithText(TextField, 'Minutes');
      await tester.enterText(input, '30');
      await tester.pumpAndSettle();
      expect(find.text('Maximum delay: 29 min'), findsOneWidget);
      expect(find.text('10:15\u00a0PM'), findsNothing);
      expect(find.text('10:00\u00a0PM'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(confirmation('Delay start')).onPressed,
        isNull,
      );
      await tester.enterText(input, '1.5');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, '30');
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
      expect(find.byType(DurationChoice), findsNothing);
      expect(tester.widget<TextField>(field('Hours')).controller!.text, '0');
      expect(tester.widget<TextField>(field('Minutes')).controller!.text, '1');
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

  for (final (label, total) in [
    ('15 minutes', 15),
    ('30 minutes', 30),
    ('1 hour', 60),
    ('2 hours', 120),
  ]) {
    testWidgets('custom duration splits $label into hours and minutes', (
      tester,
    ) async {
      final service = TemporaryFixture();
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      await tester.tap(choice(label));
      await tester.pumpAndSettle();
      await tester.tap(choice('Custom duration'));
      await tester.pumpAndSettle();
      expect(find.byType(DurationChoice), findsNothing);
      expect(
        tester.widget<TextField>(field('Hours')).controller!.text,
        '${total ~/ 60}',
      );
      expect(
        tester.widget<TextField>(field('Minutes')).controller!.text,
        '${total % 60}',
      );
      expect(
        tester.widget<FilledButton>(confirmation('Start session')).onPressed,
        isNotNull,
      );
      expect(service.changes.last.$2['minutes'], total);
    });
  }

  testWidgets('custom extension and delay share preset conversion', (
    tester,
  ) async {
    final service = TemporaryFixture(active: true);
    await mountTemporary(tester, service);
    await tester.tap(find.text('Extend session'));
    await tester.pumpAndSettle();
    await tester.tap(choice('Add 2 hours'));
    await tester.pumpAndSettle();
    await tester.tap(choice('Custom duration'));
    await tester.pumpAndSettle();
    expect(find.text('Extend session by'), findsOneWidget);
    expect(tester.widget<TextField>(field('Hours')).controller!.text, '2');
    expect(tester.widget<TextField>(field('Minutes')).controller!.text, '0');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await openDelay(tester);
    await tester.tap(choice('1 hour'));
    await tester.pumpAndSettle();
    await tester.tap(choice('Custom delay'));
    await tester.pumpAndSettle();
    expect(find.text(night), findsWidgets);
    expect(find.text('1 hr later'), findsOneWidget);
    expect(tester.widget<TextField>(field('Hours')).controller!.text, '1');
    expect(tester.widget<TextField>(field('Minutes')).controller!.text, '0');
  });

  testWidgets(
    'custom back preserves the preset and draft and rejects an older custom response',
    (tester) async {
      final service = TemporaryFixture();
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      await tester.tap(choice('15 minutes'));
      await tester.pumpAndSettle();
      await tester.tap(choice('Custom duration'));
      await tester.pumpAndSettle();
      service.deferPreviews = true;
      await tester.enterText(field('Minutes'), '27');
      await tester.pump();
      await tester.tap(find.byTooltip('Back to presets'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<DurationChoice>(choice('15 minutes')).selected,
        isTrue,
      );
      service.completePreview(27);
      await tester.pumpAndSettle();
      expect(find.text('10:27 PM'), findsNothing);
      expect(
        tester.widget<FilledButton>(confirmation('Start session')).onPressed,
        isNull,
      );
      service.completePreview(15);
      await tester.pumpAndSettle();
      expect(find.text('10:15 PM'), findsOneWidget);
      await tester.tap(choice('Custom duration'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field('Minutes')).controller!.text, '27');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester.widget<DurationChoice>(choice('15 minutes')).selected,
        isTrue,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(
        service.changes.every((entry) => entry.$1 == 'temporaryPreview'),
        isTrue,
      );
    },
  );

  testWidgets(
    'incomplete and invalid custom input use neutral placeholders and concise errors',
    (tester) async {
      final service = TemporaryFixture(overlap: true);
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      await tester.tap(choice('Custom duration'));
      await tester.pumpAndSettle();
      final button = confirmation('Start session');
      final time = find.text('7:00 AM');
      expect(time, findsOneWidget);
      await tester.enterText(field('Minutes'), '');
      await tester.pumpAndSettle();
      expect(find.text('Enter duration'), findsOneWidget);
      expect(find.text('—:—'), findsOneWidget);
      expect(time, findsNothing);
      expect(find.textContaining('recurring schedule extends'), findsNothing);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.enterText(field('Hours'), '');
      await tester.pumpAndSettle();
      expect(find.text('Enter duration'), findsOneWidget);
      expect(find.text('Enter at least 1 min'), findsNothing);
      await tester.enterText(field('Hours'), '0');
      await tester.enterText(field('Minutes'), '0');
      await tester.pumpAndSettle();
      expect(find.text('Enter at least 1 min'), findsOneWidget);
      await tester.enterText(field('Minutes'), '60');
      await tester.pumpAndSettle();
      expect(find.text('0–59 minutes'), findsOneWidget);
      await tester.enterText(field('Minutes'), '0');
      await tester.enterText(field('Hours'), '24');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      expect(service.changes.last.$2['minutes'], 1440);
      await tester.enterText(field('Minutes'), '1');
      await tester.pumpAndSettle();
      expect(find.text('Maximum 24 hours'), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(service.changes.last.$2['minutes'], 1440);
    },
  );

  testWidgets(
    'Next and Done retain input focus and selection across preview updates',
    (tester) async {
      final service = TemporaryFixture();
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      await tester.tap(choice('Custom duration'));
      await tester.pumpAndSettle();
      final hours = tester.widget<TextField>(field('Hours'));
      final minutes = tester.widget<TextField>(field('Minutes'));
      await tester.tap(field('Hours'));
      await tester.pump();
      expect(hours.focusNode!.hasFocus, isTrue);
      expect(
        hours.controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      expect(hours.textInputAction, TextInputAction.next);
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(minutes.focusNode!.hasFocus, isTrue);
      expect(minutes.textInputAction, TextInputAction.done);
      service.deferPreviews = true;
      const editing = TextEditingValue(
        text: '45',
        selection: TextSelection.collapsed(offset: 1),
      );
      tester.testTextInput.updateEditingValue(editing);
      await tester.pump();
      expect(find.text('Updating preview…'), findsNothing);
      expect(find.text('10:30 PM'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(confirmation('Start session')).onPressed,
        isNull,
      );
      service.completePreview(45);
      await tester.pumpAndSettle();
      expect(minutes.focusNode!.hasFocus, isTrue);
      expect(minutes.controller!.value, editing);
      expect(find.text('10:45 PM'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(minutes.focusNode!.hasFocus, isFalse);
      expect(find.text('10:45 PM'), findsOneWidget);
      expect(
        service.changes.every((entry) => entry.$1 == 'temporaryPreview'),
        isTrue,
      );
    },
  );

  for (final (viewport, scale, keyboard) in [
    (const Size(390, 820), 1.0, 300.0),
    (const Size(320, 730), 1.65, 280.0),
    (const Size(720, 390), 1.0, 220.0),
  ]) {
    testWidgets(
      'custom form remains reachable throughout inset frames at $viewport and $scale text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = viewport;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final service = TemporaryFixture(empty: true);
        await mountTemporary(tester, service);
        await tester.tap(find.text('Quick session'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(choice('Custom duration'));
        await tester.pumpAndSettle();
        await tester.tap(choice('Custom duration'));
        await tester.pumpAndSettle();
        final original = tester.getRect(dialogSurface);
        expect(original.center.dy, closeTo(viewport.height / 2, .01));
        final titleRow = find
            .ancestor(
              of: find.byTooltip('Back to presets'),
              matching: find.byType(Row),
            )
            .first;
        expect(
          tester.getTopLeft(field('Hours')).dy -
              tester.getBottomLeft(titleRow).dy,
          inInclusiveRange(24, 32),
        );
        await tester.tap(field('Hours'));
        await tester.pump();
        for (final inset in [
          keyboard / 3,
          keyboard * 2 / 3,
          keyboard,
          keyboard * 2 / 3,
          keyboard / 3,
          0.0,
        ]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 16));
          final frame = tester.getRect(dialogSurface);
          expect(frame.center.dy, closeTo((viewport.height - inset) / 2, .01));
          expect(frame.center.dx, original.center.dx);
          expect(frame.bottom, lessThanOrEqualTo(viewport.height - inset));
          expect(
            tester.widget<TextField>(field('Hours')).focusNode!.hasFocus,
            isTrue,
          );
          expect(tester.takeException(), isNull);
        }
        expect(tester.getRect(dialogSurface), original);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        final action = confirmation('Start session');
        final date = find.text(formatDay(tester.element(action), fixtureDay));
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        expect(action.hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(action).dy,
          lessThan(viewport.height - keyboard),
        );
        await tester.ensureVisible(date);
        await tester.pumpAndSettle();
        expect(date.hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(date).dy,
          lessThan(tester.getTopLeft(action).dy),
        );
      },
    );
  }

  for (final (action, customChoice, title) in [
    ('Quick session', 'Custom duration', 'Session duration'),
    ('Extend session', 'Custom duration', 'Extend session by'),
    ('Delay next start', 'Custom delay', 'Delay start by'),
  ]) {
    testWidgets('$action changes height on one centered dialog surface', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 850);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      final service = TemporaryFixture(active: action == 'Extend session');
      await mountTemporary(tester, service);
      if (action == 'Delay next start') {
        await openDelay(tester);
      } else {
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
      }
      final surface = tester.element(dialogSurface);
      final route = ModalRoute.of(surface);
      final original = tester.getRect(dialogSurface);
      expect(original.center, const Offset(195, 429));
      await tester.tap(choice(customChoice));
      await tester.pump();
      expect(find.text(title), findsOneWidget);
      expect(find.byType(DurationChoice), findsNothing);
      expect(tester.getRect(dialogSurface), original);
      final frames = <Rect>[];
      for (var index = 0; index < 12; index++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.element(dialogSurface), same(surface));
        expect(ModalRoute.of(surface), same(route));
        expect(tester.takeException(), isNull);
        frames.add(tester.getRect(dialogSurface));
      }
      final custom = frames.last;
      expect(custom.height, lessThan(original.height));
      expect(
        frames.any(
          (bounds) =>
              bounds.height > custom.height && bounds.height < original.height,
        ),
        isTrue,
      );
      for (final frame in frames) {
        expect(frame.center.dy, closeTo(original.center.dy, .001));
        expect(frame.center.dx, original.center.dx);
        expect(frame.width, original.width);
      }
      for (var index = 1; index < frames.length; index++) {
        expect(
          frames[index].height,
          lessThanOrEqualTo(frames[index - 1].height),
        );
      }
      await tester.tap(find.byTooltip('Back to presets'));
      await tester.pump();
      expect(
        tester.getSize(dialogSurface).height,
        closeTo(custom.height, .001),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 65));
      final expanding = tester.getRect(dialogSurface);
      expect(
        expanding.height,
        inExclusiveRange(custom.height, original.height),
      );
      expect(expanding.center.dy, closeTo(original.center.dy, .001));
      expect(expanding.center.dx, original.center.dx);
      expect(tester.element(dialogSurface), same(surface));
      await tester.pumpAndSettle();
      expect(tester.getRect(dialogSurface), original);
      expect(
        service.changes.every((entry) => entry.$1 == 'temporaryPreview'),
        isTrue,
      );
    });
  }

  testWidgets(
    'rapidly reversing the mode transition starts at the currently displayed bounds',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 850);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await mountTemporary(tester, TemporaryFixture());
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      final preset = tester.getRect(dialogSurface);
      await tester.tap(choice('Custom duration'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      final intermediate = tester.getRect(dialogSurface);
      expect(intermediate.height, lessThan(preset.height));
      await tester.tap(find.byTooltip('Back to presets'));
      await tester.pump();
      expect(
        tester.getSize(dialogSurface).height,
        closeTo(intermediate.height, .001),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(dialogSurface), preset);
      expect(
        tester.widget<DurationChoice>(choice('30 minutes')).selected,
        isTrue,
      );
    },
  );

  testWidgets('reduced motion switches panes immediately', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await mountTemporary(tester, TemporaryFixture());
    await tester.tap(find.text('Quick session'));
    await tester.pumpAndSettle();
    final preset = tester.getRect(dialogSurface);
    await tester.tap(choice('Custom duration'));
    await tester.pump();
    final custom = tester.getRect(dialogSurface);
    expect(custom.height, lessThan(preset.height));
    expect(custom.center, preset.center);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getRect(dialogSurface), custom);
    await tester.tap(find.byTooltip('Back to presets'));
    await tester.pump();
    expect(tester.getRect(dialogSurface), preset);
  });

  testWidgets(
    'the custom back arrow waits for the closing inset to reach zero',
    (tester) async {
      addTearDown(tester.view.resetViewInsets);
      await mountTemporary(tester, TemporaryFixture());
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      await tester.tap(choice('Custom duration'));
      await tester.pumpAndSettle();
      await tester.tap(field('Hours'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 210);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back to presets'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.byType(DurationChoice), findsNothing);
      tester.view.viewInsets = const FakeViewPadding(bottom: 80);
      await tester.pump();
      expect(find.byType(TextField), findsNWidgets(2));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(
        tester.widget<DurationChoice>(choice('30 minutes')).selected,
        isTrue,
      );
      expect(find.byType(TextField), findsNothing);
    },
  );

  testWidgets(
    'Android animation frames control centering while Flutter reports the target inset',
    (tester) async {
      final frames = StreamController<int?>(sync: true);
      addTearDown(frames.close);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 820);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final end = fixtureDay.millisecondsSinceEpoch;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                useSafeArea: false,
                builder: (_) => TemporaryScheduleDialog(
                  action: TemporaryAction.start,
                  imeFrames: frames.stream,
                  preview: (_) async => {
                    'token': 'preview',
                    'quickEnd': end,
                    'effectiveEnd': end,
                  },
                  apply: (_) async => {},
                ),
              ),
              child: const Text('Open dialog'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();
      await tester.tap(choice('Custom duration'));
      await tester.pumpAndSettle();
      await tester.tap(field('Minutes'));
      await tester.pumpAndSettle();

      frames.add(0);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      for (final inset in [0, 75, 150, 225, 300]) {
        frames.add(inset);
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.getCenter(dialogSurface).dy,
          closeTo((820 - inset) / 2, .001),
        );
      }
      frames.add(null);
      await tester.pump();
      expect(tester.getCenter(dialogSurface).dy, 260);
      expect(field('Minutes').hitTestable(), findsOneWidget);
      expect(confirmation('Start session').hitTestable(), findsOneWidget);

      await tester.tap(find.byTooltip('Back to presets'));
      await tester.pump();
      frames.add(300);
      for (final inset in [300, 225, 150, 75, 0]) {
        frames.add(inset);
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.getCenter(dialogSurface).dy,
          closeTo((820 - inset) / 2, .001),
        );
        expect(find.byType(TextField), findsNWidgets(2));
      }
      frames.add(null);
      await tester.pumpAndSettle();
      expect(tester.getCenter(dialogSurface).dy, 410);
      expect(
        tester.widget<DurationChoice>(choice('30 minutes')).selected,
        isTrue,
      );
      tester.view.resetViewInsets();
      await tester.pump();
      expect(tester.getCenter(dialogSurface).dy, 410);
    },
  );

  testWidgets(
    'rapid selection preserves dialog and action bounds and rejects obsolete replies',
    (tester) async {
      final service = TemporaryFixture()..deferPreviews = true;
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      service.completePreview(30);
      await tester.pumpAndSettle();
      final dialog = dialogSurface;
      final button = confirmation('Start session');
      final before = (tester.getRect(dialog), tester.getRect(button));
      final fill = find.descendant(of: button, matching: find.byType(Material));
      final normalColor = tester.widget<Material>(fill).color;
      Completer<Map<Object?, Object?>>? first;
      for (final label in [
        '15 minutes',
        '1 hour',
        '30 minutes',
        '2 hours',
        '15 minutes',
      ]) {
        await tester.tap(choice(label));
        await tester.pump(const Duration(milliseconds: 65));
        first ??= service.pending[15];
        expect(tester.widget<DurationChoice>(choice(label)).selected, isTrue);
        expect(tester.widget<FilledButton>(button).onPressed, isNull);
        expect(tester.widget<Material>(fill).color, normalColor);
        expect((tester.getRect(dialog), tester.getRect(button)), before);
        expect(find.text('10:30 PM'), findsOneWidget);
        expect(find.text('—:—'), findsNothing);
        expect(find.text('Updating preview…'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
      }
      await tester.tap(button, warnIfMissed: false);
      expect(
        service.changes.every((call) => call.$1 == 'temporaryPreview'),
        isTrue,
      );
      service.completePreview(120);
      await tester.pump();
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(find.text('10:30 PM'), findsOneWidget);
      service.completePreview(15);
      await tester.pumpAndSettle();
      expect((tester.getRect(dialog), tester.getRect(button)), before);
      expect(find.text('10:15 PM'), findsOneWidget);
      first!.complete({'token': 'obsolete'});
      service.completePreview(60);
      service.completePreview(30);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('10:15 PM'), findsOneWidget);
      expect(find.text('Updating preview…'), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(service.changes.last.$2, {
        'action': 'start',
        'minutes': 15,
        'token': 'start:15',
      });
    },
  );

  for (final (milliseconds, label, minutes, result) in [
    (10, '15 minutes', 15, '15 min later'),
    (50, '1 hour', 60, '1 hr later'),
    (100, '2 hours', 120, '2 hr later'),
  ]) {
    testWidgets(
      'delay refresh keeps notes and the last range for ${milliseconds}ms',
      (tester) async {
        final service = TemporaryFixture(overlap: true);
        await mountTemporary(tester, service);
        await openDelay(tester);
        final note = find.textContaining('Another schedule can still');
        final button = confirmation('Delay start');
        final before = (tester.getRect(dialogSurface), tester.getRect(button));
        service.deferPreviews = true;
        await tester.tap(choice(label));
        Timer(
          Duration(milliseconds: milliseconds),
          () => service.completePreview(minutes, action: 'delay'),
        );
        await tester.pump();
        for (var frame = 0; frame < milliseconds; frame += 5) {
          expect(tester.widget<FilledButton>(button).onPressed, isNull);
          expect(find.text('30 min later'), findsOneWidget);
          expect(find.text('Updating preview…'), findsNothing);
          expect(find.text('—:—'), findsNothing);
          expect(note, findsOneWidget);
          expect((
            tester.getRect(dialogSurface),
            tester.getRect(button),
          ), before);
          await tester.pump(const Duration(milliseconds: 5));
        }
        expect(find.text(result), findsOneWidget);
        expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
        expect(note, findsOneWidget);
        expect((tester.getRect(dialogSurface), tester.getRect(button)), before);
      },
    );
  }

  testWidgets(
    'slow refresh marks the previous range and hides outdated notes in place',
    (tester) async {
      final service = TemporaryFixture(overlap: true);
      await mountTemporary(tester, service);
      await openDelay(tester);
      final button = confirmation('Delay start');
      final note = find.textContaining('Another schedule can still');
      bool noteVisible() => tester
          .widget<Visibility>(
            find.ancestor(of: note, matching: find.byType(Visibility)).first,
          )
          .visible;
      final before = (tester.getRect(dialogSurface), tester.getRect(button));
      final semantics = tester.ensureSemantics();
      service.deferPreviews = true;
      await tester.tap(choice('15 minutes'));
      await tester.pump(const Duration(milliseconds: 299));
      expect(find.text('Updating preview…'), findsNothing);
      expect(noteVisible(), isTrue);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Updating preview…'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Previous preview')), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Original session,')),
        findsOneWidget,
      );
      expect(noteVisible(), isFalse);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect((tester.getRect(dialogSurface), tester.getRect(button)), before);
      service.completePreview(15, action: 'delay');
      await tester.pump();
      expect(find.text('Updating preview…'), findsNothing);
      expect(find.text('15 min later'), findsOneWidget);
      expect(noteVisible(), isTrue);
      semantics.dispose();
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
      expect(find.text('10:30 PM'), findsNothing);
      expect(find.text('Preview unavailable'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(confirmation('Start session')).onPressed,
        isNull,
      );
      await tester.tap(find.text('Retry preview'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      service.completePreview(15);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets(
    'invalid custom edits discard the preview and its pending callback',
    (tester) async {
      final service = TemporaryFixture();
      await mountTemporary(tester, service);
      await tester.tap(find.text('Quick session'));
      await tester.pumpAndSettle();
      await tester.tap(choice('Custom duration'));
      await tester.pumpAndSettle();
      service.deferPreviews = true;
      final minutes = field('Minutes');
      final button = confirmation('Start session');
      await tester.enterText(minutes, '45');
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('10:30 PM'), findsOneWidget);
      await tester.enterText(minutes, '');
      await tester.pump(const Duration(milliseconds: 110));
      expect(find.text('—:—'), findsOneWidget);
      expect(find.text('10:30 PM'), findsNothing);
      expect(find.text('Updating preview…'), findsNothing);
      await tester.enterText(minutes, '60');
      await tester.pump();
      expect(find.text('0–59 minutes'), findsOneWidget);
      service.completePreview(45);
      await tester.pump();
      expect(find.text('10:45 PM'), findsNothing);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.enterText(minutes, '46');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('—:—'), findsOneWidget);
      service.completePreview(46);
      await tester.pump();
      expect(find.text('10:46 PM'), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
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
      expect(find.byType(DurationChoice), findsNothing);
      expect(find.textContaining('recurring schedule extends'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Start session'),
            )
            .onPressed,
        isNotNull,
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
    expect(find.textContaining('Delayed ·'), findsOneWidget);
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
