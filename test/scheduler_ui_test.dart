import 'package:airplane_mode_scheduler/design/glyph.dart';
import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:airplane_mode_scheduler/app.dart';
import 'package:airplane_mode_scheduler/design/appearance.dart';
import 'package:airplane_mode_scheduler/design/theme.dart' show Palette;
import 'package:airplane_mode_scheduler/widgets/airplane_mode_pill.dart';
import 'package:airplane_mode_scheduler/providers/schedule_provider.dart';
import 'package:airplane_mode_scheduler/services/scheduler_service.dart';
import 'package:airplane_mode_scheduler/widgets/product_layout.dart';
import 'package:airplane_mode_scheduler/widgets/system_airplane_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scheduler_service_test.dart' show legacySchedule, snapshotData;

void main() {
  testWidgets(
    'card opens the saved note and only changed drafts ask before discard',
    (tester) async {
      final service = FakeService({
        ...snapshotData,
        'schedules': [legacySchedule],
        'statuses': {'legacy-id': 'inactive'},
      });
      await openApp(tester, service);
      expect(find.text('Stored on v1'), findsNothing);
      expect(find.text('Next session'), findsNothing);
      await reveal(tester, find.text('Old schedule'));
      await tester.tap(find.text('Old schedule'));
      await tester.pumpAndSettle();
      expect(find.text('Edit schedule'), findsOneWidget);
      expect(find.text('Stored on v1'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'New name');
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('New name'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Old schedule'), findsOneWidget);
      expect(service.saved, isNull);
    },
  );

  testWidgets(
    'schedule day selection controls validity without changing the draft name',
    (tester) async {
      await openApp(tester, FakeService());
      await tester.tap(find.bySemanticsLabel('Add schedule'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save schedule');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(find.byType(TextField).first, 'Study');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await tester.ensureVisible(find.text('Clear all'));
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('Study'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    },
  );

  testWidgets(
    'Enable commits Smart with the previous wait and updates Settings',
    (tester) async {
      final service = FakeService({...snapshotData, 'interruptionDelay': 5});
      await openAutomaticResume(tester, service);
      await tester.tap(find.text('When locked'));
      await tester.pumpAndSettle();
      expect(find.text('Enable auto-resume?'), findsOneWidget);
      await tester.tap(find.text('Enable'));
      await tester.pumpAndSettle();
      final row = tester.widget<AlignedRow>(
        find.byWidgetPredicate(
          (widget) => widget is AlignedRow && widget.title == 'When locked',
        ),
      );
      expect(row.icon, Icons.radio_button_checked);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.text('When locked · Wait at least 5 minutes'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'unconfirmed preference write keeps the selection and explains failure',
    (tester) async {
      await openAutomaticResume(
        tester,
        FakeService()..rejectPreferences = true,
      );
      await tester.tap(find.text('When locked'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Couldn’t save your automatic resume settings'),
        findsOneWidget,
      );
      expect(find.text('Wait at least'), findsNothing);
    },
  );

  for (final mode in ['manual', 'smart', 'timed']) {
    testWidgets('Settings headers and explanation for $mode', (tester) async {
      await openApp(
        tester,
        FakeService({...snapshotData, 'interruptionPolicy': mode}),
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final now = tester.widget<AlignedRow>(
        find.byWidgetPredicate(
          (w) => w is AlignedRow && w.title == 'Airplane mode now',
        ),
      );
      expect(now.layout.titleSize, 16);
      await tester.tap(find.text('Airplane mode now'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.widgetWithText(Panel, 'Airplane mode now'),
          matching: find.byType(Switch),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Automatic resume'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Automatic resume').last);
      await tester.pumpAndSettle();
      final header = find.text('How automatic resume works');
      await reveal(tester, header);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(
        find.text('3 automatic attempts per session'),
        mode == 'manual' ? findsNothing : findsOneWidget,
      );
      expect(
        find.textContaining('Android may take some time to report'),
        mode == 'manual' ? findsNothing : findsOneWidget,
      );
      expect(
        find.textContaining('until you choose Resume now'),
        mode == 'manual' ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('automatic resume is grouped and requires explicit consent', (
    tester,
  ) async {
    final service = FakeService();
    await openAutomaticResume(tester, service);
    expect(find.text('Wait at least'), findsNothing);
    expect(find.text('Manually'), findsOneWidget);
    await tester.tap(find.text('When locked'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Airplane mode can interrupt calls and downloads, even while your phone is locked.',
      ),
      findsOneWidget,
    );
    expect(service.requests, isNot(contains('interruptionPreferences')));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.requests, isNot(contains('interruptionPreferences')));
    await tester.tap(find.text('After a delay'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enable'));
    await tester.pumpAndSettle();
    expect(service.requestArguments['interruptionPreferences'], {
      'policy': 'timed',
      'minutes': 15,
    });
    expect(find.text('Wait at least'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.text('After a delay · Wait at least 15 minutes'),
      findsOneWidget,
    );
  });

  testWidgets('Immediately is first for Smart and preserves the timed wait', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'interruptionPolicy': 'smart',
      'interruptionDelay': 30,
    });
    await openAutomaticResume(tester, service);
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Wait at least');
    expect(
      tester.getTopLeft(find.text('Immediately')).dy,
      lessThan(tester.getTopLeft(find.text('5 minutes')).dy),
    );
    await tap('Immediately');
    expect(service.initial['interruptionDelay'], 0);
    expect(find.text('0 minutes'), findsNothing);
    await tap('After a delay');
    await tap('Enable');
    expect(service.initial['interruptionDelay'], 30);
    await tap('Wait at least');
    expect(find.text('Immediately'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap('When locked');
    await tap('Enable');
    expect(service.initial['interruptionDelay'], 0);
    expect(find.text('Immediately'), findsOneWidget);
  });

  testWidgets('all minimum delays persist and cancel only a waiting request', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'interruptionPolicy': 'smart',
      'autoResumePolicy': 'smart',
      'pauseSession': 'session1',
      'pauseToken': 'pause1',
    });
    await openAutomaticResume(tester, service);

    Future<void> delay(int minutes) async {
      await reveal(tester, find.text('Wait at least'));
      await tester.tap(find.text('Wait at least'));
      await tester.pumpAndSettle();
      final choice = find.descendant(
        of: find.byType(Dialog),
        matching: find.text('$minutes minutes'),
      );
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
    }

    const warning =
        'Changing this will cancel the current automatic resume. You can still resume manually.';
    await delay(15);
    expect(find.text(warning), findsNothing);
    await delay(5);
    expect(find.text(warning), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.requests, isNot(contains('interruptionPreferences')));
    await delay(5);
    await tester.tap(find.text('Save change'));
    await tester.pumpAndSettle();
    expect(service.requestArguments['interruptionPreferences'], {
      'policy': 'smart',
      'minutes': 5,
    });

    for (final minutes in [10, 15, 30, 60]) {
      await delay(minutes);
      expect(find.text(warning), findsNothing);
      expect(service.requestArguments['interruptionPreferences'], {
        'policy': 'smart',
        'minutes': minutes,
      });
    }

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('When locked · Wait at least 60 minutes'), findsOneWidget);
  });

  testWidgets('a running command is separate from a waiting automatic resume', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'interruptionPolicy': 'smart',
      'autoResumePending': true,
    });
    await openAutomaticResume(tester, service);
    await tester.tap(find.text('Manually'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.requestArguments['interruptionPreferences'], {
      'policy': 'manual',
      'minutes': 15,
    });
    expect(find.text('Wait at least'), findsNothing);
  });

  testWidgets('changing behavior warns when it will cancel a waiting request', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'interruptionPolicy': 'timed',
      'autoResumePolicy': 'timed',
    });
    await openAutomaticResume(tester, service);
    await tester.tap(find.text('Manually'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('cancel the current automatic resume'),
      findsOneWidget,
    );
    expect(service.requests, isNot(contains('interruptionPreferences')));
    await tester.tap(find.text('Save change'));
    await tester.pumpAndSettle();
    expect(
      service.requestArguments['interruptionPreferences']?['policy'],
      'manual',
    );
  });

  for (final mode in ['manual', 'timed', 'smart']) {
    testWidgets('only smart exposes a direct follow-up selector ($mode)', (
      tester,
    ) async {
      await openAutomaticResume(
        tester,
        FakeService({...snapshotData, 'interruptionPolicy': mode}),
      );
      expect(find.text('Advanced options'), findsNothing);
      expect(find.text('Detecting changes'), findsNothing);
      if (mode == 'smart') await reveal(tester, find.text('Checking again'));
      expect(
        find.text('Checking again'),
        mode == 'smart' ? findsOneWidget : findsNothing,
      );
    });
  }
  testWidgets(
    'follow-up reports the effective choice and does not cancel the resume',
    (tester) async {
      final service = FakeService({
        ...snapshotData,
        'interruptionPolicy': 'smart',
        'smartResumeFollowUp': 'android_managed',
        'smartResumeFollowUpEffective': 'standard',
        'autoResumePolicy': 'smart',
      });
      await openAutomaticResume(tester, service);
      await tester.pumpAndSettle();
      final row = find.text('Checking again');
      await reveal(tester, row);
      expect(
        find.textContaining('Using scheduled checks now.'),
        findsOneWidget,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Android may delay these checks.'),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Scheduled checks'),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.requestArguments['smartResumeFollowUp'], {
        'mode': 'standard',
      });
      expect(find.byType(AlertDialog), findsNothing);
      await reveal(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Android-managed'),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.requestArguments['smartResumeFollowUp'], {
        'mode': 'android_managed',
      });
      expect(service.requests, isNot(contains('interruptionPreferences')));
    },
  );

  for (final reason in ['expired', 'denied', 'lost']) {
    testWidgets('observer keeps saved selection during $reason', (
      tester,
    ) async {
      await openAutomaticResume(
        tester,
        FakeService({
          ...snapshotData,
          'interruptionPolicy': 'smart',
          'smartResumeFollowUp': 'on_demand',
          'observerFallback': true,
          'observerReason': reason,
          'smartResumeFollowUpEffective': 'android_managed',
          'autoResumePolicy': 'smart',
        }),
      );
      await reveal(tester, find.text('Checking again'));
      expect(find.text('On-demand observer'), findsOneWidget);
      expect(
        find.textContaining(
          reason == 'expired'
              ? 'Observation has ended'
              : 'Using Android-managed checks for this pause.',
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('on-demand follow-up shows optional Android battery access', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'interruptionPolicy': 'smart',
    });
    await openAutomaticResume(tester, service);
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Checking again'));
    await tester.tap(find.text('Checking again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('On-demand observer'));
    await tester.pumpAndSettle();
    expect(service.requestArguments['smartResumeFollowUp'], {
      'mode': 'on_demand',
    });
    final battery = find.text('Open Android battery settings');
    await reveal(tester, battery);
    await tester.tap(battery);
    await tester.pumpAndSettle();
    expect(service.requests, contains('observerBatterySettings'));
  });

  for (final palette in Palette.values) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'pause controls fit at 320 dp and large text in ${palette.name}/${mode.name}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 770);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.65;
          tester.platformDispatcher.alwaysUse24HourFormatTestValue =
              mode == ThemeMode.dark;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final now = DateTime.now();
          final service = FakeService({
            ...snapshotData,
            'observed': false,
            'manualUntil': now
                .add(const Duration(hours: 2))
                .millisecondsSinceEpoch,
            'overrideReason': 'android_off',
            'autoResumePolicy': 'smart',
            'autoResumeAt': now
                .add(const Duration(minutes: 15))
                .millisecondsSinceEpoch,
            'pauseSession': 'window',
            'pauseToken': 'off',
            'sessionNotificationsAllowed': false,
          });
          await openApp(
            tester,
            service,
            appearance: (palette: palette, mode: mode),
          );
          expect(
            find.textContaining('Automatic resume possible after'),
            findsOneWidget,
          );
          await reveal(tester, find.text('Stay paused'));
          await tester.tap(find.text('Stay paused'));
          await tester.pumpAndSettle();
          expect(service.requestArguments['stayPaused'], {
            'session': 'window',
            'pause': 'off',
          });
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'schedules refresh after Android Settings and from native events',
    (tester) async {
      final service = _UpdatingService();
      addTearDown(service.events.close);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await openApp(tester, service);
      expect(service.requests, ['snapshot']);
      expect(find.byTooltip('Refresh schedules'), findsNothing);
      expect(find.bySemanticsLabel('Add schedule'), findsOneWidget);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Alarms & reminders'));
      await tester.tap(find.text('Alarms & reminders'));
      await tester.pumpAndSettle();
      expect(service.opened, ['exactAlarmSettings']);
      service.current = {...service.current, 'exact': true};
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(service.requests.where((item) => item != 'appVersion'), [
        'snapshot',
        'snapshot',
      ]);
      expect(find.text('Granted'), findsOneWidget);

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.text('OFF'), findsOneWidget);
      service.events.add(
        SchedulerSnapshot({
          ...service.current,
          'observed': true,
          'schedules': [legacySchedule],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('ON'), findsOneWidget);
      await reveal(tester, find.text('Old schedule'));
      expect(find.text('Old schedule'), findsOneWidget);
      expect(service.requests, ['snapshot', 'appVersion', 'snapshot']);
    },
  );

  testWidgets('a failed initial snapshot still offers Try again', (
    tester,
  ) async {
    final service = _UpdatingService()..failSnapshot = true;
    addTearDown(service.events.close);
    await openApp(tester, service);
    expect(find.text('Schedules couldn’t load'), findsOneWidget);
    service.failSnapshot = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('OFF'), findsOneWidget);
    expect(service.requests, ['snapshot', 'snapshot']);
  });

  testWidgets(
    'The system shortcut under Help & about stays aligned and usable at large text',
    (tester) async {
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
        'switchingCapability': 'supported',
      });
      await openApp(tester, service);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Permissions'));
      expect(find.text('Permissions'), findsOneWidget);
      expect(find.text('Automatic scheduling'), findsNothing);
      final fallback = find.text('Android airplane mode settings');
      expect(fallback, findsNothing);
      await reveal(tester, find.text('Help & about'));
      await tester.tap(find.text('Help & about'));
      await tester.pumpAndSettle();
      await reveal(tester, fallback);
      expect(
        tester.getTopLeft(fallback).dx,
        tester.getTopLeft(find.text('Check root access')).dx,
      );
      expect(find.text('Check root access'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(fallback);
      await tester.pumpAndSettle();
      expect(service.opened, ['airplaneSettings']);
    },
  );

  testWidgets(
    'Settings has no top heading and expands verified permissions on demand',
    (tester) async {
      final service = FakeService({
        ...snapshotData,
        'root': 'authorized',
        'switchingCapability': 'supported',
        'exact': true,
      });
      await openApp(tester, service);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      expect(find.text('Satisfied'), findsOneWidget);
      expect(find.text('Root access'), findsNothing);
      await tester.tap(find.text('Permissions'));
      await tester.pumpAndSettle();
      expect(find.text('Access granted'), findsOneWidget);
      expect(find.text('Granted'), findsOneWidget);
      await reveal(tester, find.text('Help & about'));
      await tester.tap(find.text('Help & about'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Version 1.13.4'));
      expect(find.text('Version 1.13.4'), findsOneWidget);
      expect(
        service.requests.where((method) => method == 'appVersion'),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'unverified switching stays visible and uses the read-only check',
    (tester) async {
      final service = FakeService({
        ...snapshotData,
        'root': 'authorized',
        'exact': true,
      });
      await openApp(tester, service);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Satisfied'), findsNothing);
      expect(find.text('Action needed'), findsOneWidget);
      expect(find.text('Granted · Switching not verified'), findsOneWidget);
      await reveal(tester, find.text('Check airplane mode status'));
      await tester.tap(find.text('Check airplane mode status'));
      await tester.pumpAndSettle();
      expect(service.requests, contains('diagnostic'));
      expect(service.requests, isNot(contains('requestRoot')));
      expect(service.requests, isNot(contains('manual')));
    },
  );

  testWidgets('notification settings link to the blocked category', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'notificationsAllowed': true,
      'problemNotifications': true,
      'problemNotificationsAllowed': false,
    });
    await openApp(tester, service);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notifications'));
    await tester.pumpAndSettle();
    expect(
      find.text('Resume or stay paused from a notification.'),
      findsOneWidget,
    );
    final link = find.text('Open notification settings');
    await reveal(tester, link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(service.opened, ['notificationProblemSettings']);
  });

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
        'Choose another switching method or check root access.',
      ),
      findsOneWidget,
    );

    await reveal(tester, find.text(systemAirplaneSettingsLabel));
    await tester.tap(find.text(systemAirplaneSettingsLabel));
    await tester.pumpAndSettle();
    expect(service.opened, ['airplaneSettings']);

    await reveal(tester, find.text('Help & about'));
    await tester.tap(find.text('Help & about'));
    await tester.pumpAndSettle();
    final setting = find.text('Check airplane mode status');
    await reveal(tester, setting);
    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(service.requests, contains('diagnostic'));
    expect(service.requests, isNot(contains('requestRoot')));
    expect(service.requests, isNot(contains('manual')));
  });

  testWidgets(
    'Quick Sleep previews the switch, cancel does nothing and confirmation adds once',
    (tester) async {
      final service = FakeService();
      await openApp(tester, service);
      await showPresets(tester);

      final quickSleep = find.text('Quick Sleep');
      await reveal(tester, quickSleep);
      expect(
        tester.getTopLeft(quickSleep).dy,
        greaterThan(tester.getTopLeft(find.text('Use a preset').last).dy),
      );
      await tester.tap(quickSleep);
      await tester.tap(quickSleep, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Add Quick Sleep?'), findsOneWidget);
      expect(find.textContaining('Airplane mode may turn on'), findsOneWidget);
      expect(find.text('10:00 PM – 7:00 AM'), findsOneWidget);
      expect(service.presetCalls, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.presetCalls, 0);
      await showPresets(tester, editor: true);
      await tester.tap(quickSleep);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add schedule'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Use a preset'))
            .onPressed,
        isNull,
      );
      expect(service.presetCalls, 1);
      expect(service.requestArguments['enablePreset'], {
        'presetId': 'quick-sleep',
      });
      service.presetRequest.complete({
        ...snapshotData,
        'savedId': 'quick-sleep',
        'statuses': {'quick-sleep': 'unsupported'},
      });
      await tester.pumpAndSettle();
      expect(
        find.text('Schedule saved. Finish setup to switch automatically.'),
        findsOneWidget,
      );
    },
  );

  for (final enabled in [true, false]) {
    testWidgets('Quick Sleep reuses a legacy preset with enabled=$enabled', (
      tester,
    ) async {
      final service = FakeService({
        ...snapshotData,
        'root': 'authorized',
        'exact': true,
        'statuses': {'12': enabled ? 'armed' : 'inactive'},
        'presetScheduleIds': {'quick-sleep': '12'},
        'schedules': [
          {
            ...legacySchedule,
            'id': '12',
            'name': 'My evening quiet time',
            'description':
                'Automatically enable airplane mode at bedtime and disable at wake time',
            'enableTime': '{"hour":21,"minute":15}',
            'isEnabled': enabled ? 1 : 0,
          },
        ],
      });
      await openApp(tester, service);
      await showPresets(tester);
      await reveal(tester, find.text('Quick Sleep'));
      expect(
        find.text('Enable saved schedule'),
        enabled ? findsNothing : findsOneWidget,
      );
      expect(find.text('Edit saved schedule'), findsNothing);
      await tester.tap(find.text('Quick Sleep'));
      await tester.pumpAndSettle();
      if (enabled) {
        expect(find.text('Edit schedule'), findsOneWidget);
        expect(find.text('9:15 PM'), findsOneWidget);
        expect(service.requests, ['snapshot']);
      } else {
        expect(find.text('Enable Quick Sleep?'), findsOneWidget);
        expect(find.text('9:15 PM – 7:00 AM'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Mon'),
          ),
          findsOneWidget,
        );
        expect(service.requests, ['snapshot']);
        await tester.tap(find.text('Enable schedule'));
        await tester.pumpAndSettle();
        expect(service.requestArguments['setEnabled'], {
          'id': '12',
          'enabled': true,
        });
      }
      expect(service.presetCalls, 0);
    });
  }

  testWidgets(
    'Evening Wind Down previews a daily same-day interval and creates only after confirmation',
    (tester) async {
      final service = FakeService();
      await openApp(tester, service);
      await showPresets(tester);
      final evening = find.text('Evening Wind Down');
      await reveal(tester, evening);
      expect(find.text('Quick Sleep'), findsOneWidget);
      expect(find.text('7:00 PM – 9:00 PM'), findsOneWidget);
      await tester.tap(evening);
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(find.text('Add Evening Wind Down?'), findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('7:00 PM – 9:00 PM')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Every day')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Ends next day')),
        findsNothing,
      );
      expect(
        find.textContaining('Airplane mode may turn on right away'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.presetCalls, 0);
      await showPresets(tester, editor: true);
      await tester.tap(evening);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add schedule'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Use a preset'))
            .onPressed,
        isNull,
      );
      expect(service.presetCalls, 1);
      expect(service.requestArguments['enablePreset'], {
        'presetId': 'evening-wind-down',
      });
      service.presetRequest.complete({
        ...snapshotData,
        'savedId': 'evening-wind-down',
      });
      await tester.pumpAndSettle();
    },
  );

  for (final enabled in [true, false]) {
    testWidgets(
      'Customized Evening Wind Down opens its own saved schedule with enabled=$enabled',
      (tester) async {
        final service = FakeService({
          ...snapshotData,
          'schedules': [
            {
              ...legacySchedule,
              'id': 'evening-wind-down',
              'name': 'After dinner reading',
              'enableTime': '{"hour":18,"minute":15}',
              'disableTime': '{"hour":20,"minute":45}',
              'isEnabled': enabled ? 1 : 0,
            },
          ],
          'statuses': {'evening-wind-down': enabled ? 'armed' : 'inactive'},
        });
        await openApp(tester, service);
        await showPresets(tester);
        final evening = find.text('Evening Wind Down');
        await reveal(tester, evening);
        expect(find.text('6:15 PM – 8:45 PM'), findsOneWidget);
        await tester.tap(evening);
        await tester.pumpAndSettle();
        if (enabled) {
          expect(find.text('Edit schedule'), findsOneWidget);
          expect(find.text('After dinner reading'), findsOneWidget);
          expect(find.text('6:15 PM'), findsOneWidget);
          expect(service.requests, ['snapshot']);
        } else {
          expect(find.text('Enable Evening Wind Down?'), findsOneWidget);
          expect(find.text('6:15 PM – 8:45 PM'), findsOneWidget);
          await tester.tap(find.text('Enable schedule'));
          await tester.pumpAndSettle();
          expect(service.requestArguments['setEnabled'], {
            'id': 'evening-wind-down',
            'enabled': true,
          });
        }
        expect(service.presetCalls, 0);
      },
    );
  }

  testWidgets(
    'short actionable rows center their label and icons in the touch target',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: AlignedRow(
                icon: Icons.open_in_new,
                title: 'Single line',
                trailing: const Icon(Icons.chevron_right),
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      final row = find.descendant(
        of: find.byType(AlignedRow),
        matching: find.byType(InkWell),
      );
      final center = tester.getCenter(row).dy;
      expect(tester.getSize(row).height, Space.touch);
      for (final item in [
        find.text('Single line'),
        find.byIcon(Icons.open_in_new),
        find.byIcon(Icons.chevron_right),
      ]) {
        expect(tester.getCenter(item).dy, closeTo(center, 1));
      }
    },
  );

  testWidgets('Add is an action and Back preserves the originating tab', (
    tester,
  ) async {
    await openApp(tester, FakeService());
    expect(find.text('History'), findsNothing);
    expect(find.text('Create a schedule'), findsOneWidget);
    for (final title in ['Go Airplane', 'Automatic resume']) {
      if (title == 'Automatic resume') {
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
      }
      expect(find.bySemanticsLabel('Add schedule'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Add schedule'));
      await tester.pumpAndSettle();
      expect(find.text('New schedule'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    }
  });

  testWidgets('saving from Settings reveals the created schedule on Home', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 580);
    addTearDown(tester.view.reset);
    final service = FakeService();
    await openApp(tester, service);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Add schedule'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'New evening');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save schedule'));
    await tester.pumpAndSettle();
    expect(find.text('Go Airplane'), findsOneWidget);
    expect(find.text('New evening').hitTestable(), findsOneWidget);
    expect(service.requests, isNot(contains('history')));
  });

  testWidgets('exhausted automatic limit keeps manual resume available', (
    tester,
  ) async {
    final until = DateTime.now().add(const Duration(hours: 1));
    final service = FakeService({
      ...readyWindow,
      'manualUntil': until.millisecondsSinceEpoch,
      'nextOff': until.millisecondsSinceEpoch,
      'overrideReason': 'android_off',
      'restorationOwned': true,
      'autoResumeLimitReached': true,
    });
    await openApp(tester, service);
    expect(
      find.textContaining('Automatic resume limit reached'),
      findsOneWidget,
    );
    expect(find.text('Stay paused'), findsNothing);
    await reveal(tester, find.text('Resume now'));
    await tester.tap(find.text('Resume now'));
    await tester.pumpAndSettle();
    expect(service.requests, contains('resumeAutomation'));
  });

  testWidgets('pause explains resuming can turn on and exposes resume', (
    tester,
  ) async {
    final until = DateTime.now().add(const Duration(hours: 1));
    final service = FakeService({
      ...readyWindow,
      'manualUntil': until.millisecondsSinceEpoch,
      'nextOff': until.millisecondsSinceEpoch,
      'overrideReason': 'android_off',
      'restorationOwned': true,
    });
    await openApp(tester, service);
    expect(find.text('Session paused'), findsOneWidget);
    expect(find.text(resumeOnMessage), findsOneWidget);
    expect(find.textContaining('switch-off'), findsNothing);
    await reveal(tester, find.text('Paused'));
    expect(find.text('Paused'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Resume now').hitTestable(),
      -120,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume now'));
    await tester.pumpAndSettle();
    expect(service.requests, contains('resumeAutomation'));
    expect(find.text('Session paused'), findsNothing);
    expect(find.text('Automatic scheduling resumed.'), findsOneWidget);
  });

  final blockedResume = <String, Map<Object?, Object?>>{
    'outside the schedule': {'scheduleWantsOn': false},
    'Android already reports ON': {'observed': true},
    'the setting is unknown': {'observed': null},
    'root access is denied': {'root': 'denied'},
    'alarm access is unavailable': {'exact': false},
    'the window has no safe end': {'nextOff': null},
    'there is no ready active schedule': {
      'statuses': {'legacy-id': 'armed'},
    },
    'a schedule alarm failed': {
      'statuses': {'legacy-id': 'active', 'another-id': 'failed'},
    },
    'recovery is paused': {'overrideReason': 'recovery'},
    'a transition is in progress': {
      'transitionPending': true,
      'commandPhase': 'running',
      'commandTarget': true,
    },
    'restoration needs attention': {'restorationFailed': true},
  };
  for (final entry in blockedResume.entries) {
    testWidgets('Resume omits the immediate ON claim when ${entry.key}', (
      tester,
    ) async {
      final until = DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      await openApp(
        tester,
        FakeService({
          ...readyWindow,
          'manualUntil': until,
          'nextOff': until,
          ...entry.value,
        }),
      );
      expect(find.text(resumeOnMessage), findsNothing);
    });
  }

  testWidgets(
    'The setting pill is read-only, aligned and independent of the schedule',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await openApp(tester, FakeService(readyWindow));
        final title = find
            .ancestor(
              of: find.byType(AirplaneModePill),
              matching: find.byType(Text),
            )
            .first;
        final off = find.text('OFF');
        final icon = find.byIcon(Glyph.planeLanding);
        expect(off, findsOneWidget);
        expect(find.text('ON'), findsNothing);
        expect(find.text('Active now'), findsOneWidget);
        expect(
          tester.getCenter(off).dy,
          closeTo(tester.getCenter(title).dy, 1.5),
        );
        expect(
          tester.getCenter(icon).dy,
          closeTo(tester.getCenter(title).dy, 1.5),
        );
        final heading = find.ancestor(
          of: find.byType(AirplaneModePill),
          matching: find.byType(MergeSemantics),
        );
        final data = tester.getSemantics(heading.first).getSemanticsData();
        expect(data.label, contains('Airplane mode'));
        expect(data.label, contains('Off'));
        expect(data.hasAction(SemanticsAction.tap), isFalse);
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets('An unknown setting does not advertise readiness', (
    tester,
  ) async {
    await openApp(
      tester,
      FakeService({
        ...readyWindow,
        'observed': null,
        'switchingCapability': 'supported',
        'scheduleWantsOn': false,
        'nextOn': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    );
    expect(find.text('Unknown'), findsOneWidget);
    expect(find.text('Next session'), findsOneWidget);
    expect(find.text('Ready for the next session'), findsNothing);
  });

  for (final observed in [null, false, true]) {
    testWidgets(
      'A pending command displays only the observed setting ($observed)',
      (tester) async {
        final onRequest = observed != true;
        await openApp(
          tester,
          FakeService({
            ...readyWindow,
            'observed': observed,
            'transitionPending': true,
            'commandPhase': 'running',
            'commandTarget': onRequest,
          }),
        );
        final label = switch (observed) {
          true => 'ON',
          false => 'OFF',
          null => 'Unknown',
        };
        for (final choice in ['ON', 'OFF', 'Unknown']) {
          expect(
            find.text(choice),
            choice == label ? findsOneWidget : findsNothing,
          );
        }
        expect(
          find.text(
            onRequest
                ? 'Turning airplane mode on…'
                : 'Turning airplane mode off…',
          ),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'Pause deadline and controls fit at 320 dp with 2x text and a 24-hour clock',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      tester.platformDispatcher.localesTestValue = const [Locale('en', 'GB')];
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final now = DateTime.now();
      final end = DateTime(now.year, now.month, now.day + 1, 7, 5);
      await openApp(
        tester,
        FakeService({
          ...readyWindow,
          'manualUntil': end.millisecondsSinceEpoch,
          'nextOff': end.millisecondsSinceEpoch,
        }),
      );
      final title = find
          .ancestor(
            of: find.byType(AirplaneModePill),
            matching: find.byType(Text),
          )
          .first;
      final deadline = find.text('Until 07:05');
      expect(find.text('OFF'), findsOneWidget);
      expect(tester.getTopLeft(deadline).dx, tester.getTopLeft(title).dx);
      expect(
        tester.getTopLeft(find.text(resumeOnMessage)).dx,
        tester.getTopLeft(title).dx,
      );
      await reveal(tester, find.text('Resume now'));
      expect(
        tester.getSize(find.widgetWithText(TextButton, 'Resume now')).height,
        greaterThanOrEqualTo(Space.touch),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final result in ['failed', 'pending', 'paused']) {
    testWidgets('Resume reports the actual engine response for $result', (
      tester,
    ) async {
      final today = DateTime.now();
      final until = DateTime(today.year, today.month, today.day + 1, 9, 5);
      final next = DateTime(today.year, today.month, today.day + 1, 22);
      final service = FakeService({
        ...snapshotData,
        'root': 'authorized',
        'exact': true,
        'manualUntil': until.millisecondsSinceEpoch,
        'statuses': {'legacy-id': 'active'},
        'switchingCapability': 'supported',
        'nextOn': next.millisecondsSinceEpoch,
        'nextOff': until.millisecondsSinceEpoch,
        'overrideReason': 'manual_off',
        'scheduleWantsOn': true,
      });
      service.resumeResult = {
        ...service.initial,
        'manualUntil': result == 'paused' ? until.millisecondsSinceEpoch : null,
        'outcome': result == 'failed' ? 'failed' : 'success',
        'transitionPending': result == 'pending',
        if (result == 'pending') 'commandPhase': 'running',
        if (result == 'pending') 'commandTarget': true,
      };
      await openApp(tester, service);
      expect(find.text('You paused scheduling'), findsOneWidget);
      expect(find.text('Until 9:05 AM'), findsOneWidget);
      expect(find.textContaining('Tomorrow, 10:00 PM'), findsOneWidget);
      expect(find.textContaining('switch-off'), findsNothing);
      await tester.tap(find.text('Resume now'));
      await tester.pumpAndSettle();
      expect(find.text('Automatic scheduling resumed.'), findsNothing);
      expect(
        find.text(switch (result) {
          'failed' => 'Pause ended. Scheduling needs attention.',
          'pending' => 'Switching airplane mode…',
          _ => 'Scheduling is still paused.',
        }),
        findsOneWidget,
      );
    });
  }

  testWidgets(
    'a stalled recovery leaves the system shortcut active on Home and Settings',
    (tester) async {
      final service = FakeService({
        ...snapshotData,
        'root': 'authorized',
        'exact': true,
        'observed': true,
        'restorationFailed': true,
        'restorationOwned': true,
        'transitionPending': true,
        'commandPhase': 'stalled',
      });
      await openApp(tester, service);
      expect(find.text('Switching needs attention'), findsOneWidget);
      final restore = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Restore connectivity'),
      );
      expect(restore.onPressed, isNull);
      final link = find.text(systemAirplaneSettingsLabel);
      await tester.tap(link);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Airplane mode now'));
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(service.opened, ['airplaneSettings', 'airplaneSettings']);
      expect(service.requests, ['snapshot', 'appVersion']);
    },
  );

  testWidgets('a recovery request in flight leaves system settings available', (
    tester,
  ) async {
    final service = FakeService({
      ...snapshotData,
      'root': 'authorized',
      'restorationFailed': true,
      'restorationOwned': true,
    });
    final recovery = Completer<Map<Object?, Object?>>();
    service.recoveryResult = recovery.future;
    await openApp(tester, service);
    await tester.tap(find.text('Restore connectivity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(systemAirplaneSettingsLabel));
    await tester.pumpAndSettle();
    expect(service.opened, ['airplaneSettings']);
    expect(
      service.requests.where((method) => method == 'recoverConnectivity'),
      hasLength(1),
    );
    recovery.complete({
      ...snapshotData,
      'operation': {'pending': true},
    });
    await tester.pumpAndSettle();
  });

  testWidgets('a recovery pause has its own explanation', (tester) async {
    final service = FakeService({
      ...snapshotData,
      'root': 'authorized',
      'exact': true,
      'manualUntil': DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch,
      'overrideReason': 'recovery',
    });
    await openApp(tester, service);
    expect(find.text('Scheduling paused for recovery'), findsOneWidget);
    expect(find.text('Airplane mode needs attention'), findsNothing);
    expect(find.textContaining('Resuming now'), findsNothing);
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
    expect(find.text('Session paused'), findsNothing);
    expect(find.text('Airplane mode needs attention'), findsNothing);
    expect(find.text(systemAirplaneSettingsLabel), findsNothing);
  });

  testWidgets(
    'ordinary OFF confirmation keeps the troubleshooting shortcut hidden',
    (tester) async {
      await openApp(
        tester,
        FakeService({
          ...snapshotData,
          'root': 'authorized',
          'exact': true,
          'observed': false,
          'transitionPending': true,
          'commandPhase': 'settling',
          'commandTarget': false,
        }),
      );
      expect(find.text('Checking airplane mode…'), findsOneWidget);
      expect(find.text(systemAirplaneSettingsLabel), findsNothing);
    },
  );
  testWidgets(
    'a manual ON shows the scheduled OFF before and during the window',
    (tester) async {
      final start = DateTime.now().add(const Duration(hours: 1));
      final end = start.add(const Duration(hours: 9)).millisecondsSinceEpoch;
      final service = _UpdatingService()
        ..current = {
          ...snapshotData,
          'observed': true,
          'root': 'authorized',
          'exact': true,
          'switchingCapability': 'supported',
          'nextOn': start.millisecondsSinceEpoch,
          'nextSessionEnd': end,
        };
      addTearDown(service.events.close);
      await openApp(tester, service);
      expect(find.textContaining('Next scheduled turn-off'), findsOneWidget);
      expect(find.textContaining('You control when'), findsNothing);
      service.events.add(
        SchedulerSnapshot({
          ...service.current,
          'scheduleWantsOn': true,
          'nextOn': null,
          'nextOff': end,
          'scheduledOffAt': end,
          'manualUntil': end,
          'overrideReason': 'manual_on',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('Automatic turn-on paused'), findsOneWidget);
      expect(find.textContaining('Turns off ·'), findsOneWidget);
      expect(find.textContaining('You control when'), findsNothing);
    },
  );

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
      'switchingCapability': 'supported',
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
    final time = find.text('A note that also needs room to wrap');
    final disabled = find.text('Disabled');
    await reveal(tester, disabled);
    expect(time, findsNothing);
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
    await tester.scrollUntilVisible(
      find.text('Help & about').hitTestable(),
      160,
    );
    await tester.pumpAndSettle();
    expect(find.text('Copy diagnostic report'), findsNothing);
    await tester.tap(find.text('Help & about'));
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
      await reveal(tester, find.byTooltip('Options for Old schedule'));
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
    final date = DateTime(DateTime.now().year + 1, 12, 5, 21);
    await openApp(
      tester,
      FakeService({
        ...snapshotData,
        'root': 'authorized',
        'exact': true,
        'statuses': {'legacy-id': 'armed'},
        'switchingCapability': 'supported',
        'nextOn': date.millisecondsSinceEpoch,
        'nextSessionEnd': date
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    );
    final context = tester.element(find.text('Next session'));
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
          tester.element(find.byType(AirplaneModePill)),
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

const resumeOnMessage = 'Resuming now turns airplane mode back on.';
final readyWindow = <Object?, Object?>{
  ...snapshotData,
  'root': 'authorized',
  'exact': true,
  'observed': false,
  'scheduleWantsOn': true,
  'schedules': [
    {...legacySchedule, 'isEnabled': 1},
  ],
  'statuses': {'legacy-id': 'active'},
};

Future<void> openApp(
  WidgetTester tester,
  FakeService service, {
  Appearance? appearance,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        schedulerServiceProvider.overrideWithValue(service),
        if (appearance != null) initialAppearance.overrideWithValue(appearance),
      ],
      child: const AirplaneModeSchedulerApp(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openAutomaticResume(
  WidgetTester tester,
  FakeService service,
) async {
  await openApp(tester, service);
  await tester.tap(find.text('Settings'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Automatic resume'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Automatic resume').last);
  await tester.pumpAndSettle();
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  if (find.byType(AlertDialog).evaluate().isNotEmpty) {
    await tester.ensureVisible(finder);
  } else {
    await tester.scrollUntilVisible(finder.hitTestable(), 120);
  }
  await tester.pumpAndSettle();
}

class FakeService extends SchedulerService {
  FakeService([Map<Object?, Object?>? initial])
    : initial = initial ?? snapshotData;

  Map<Object?, Object?> initial;
  bool rejectPreferences = false;
  final presetRequest = Completer<Map<Object?, Object?>>();
  final opened = <String>[];
  final requestArguments = <String, Map<String, Object?>?>{};
  Map<Object?, Object?>? resumeResult;
  Future<Map<Object?, Object?>>? recoveryResult;
  final requests = <String>[];
  int presetCalls = 0;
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
    requestArguments[method] = arguments;
    if (method == 'resumeAutomation') {
      return resumeResult ?? {...snapshotData, 'outcome': 'success'};
    }
    if (method == 'recoverConnectivity' && recoveryResult != null) {
      return recoveryResult!;
    }
    if (method == 'setEnabled') return initial;
    if (method == 'interruptionPreferences') {
      if (rejectPreferences) return initial;
      return initial = {
        ...initial,
        'interruptionPolicy': arguments?['policy'],
        'interruptionDelay': arguments?['minutes'],
        if (arguments?['policy'] == 'smart')
          'smartImmediate': arguments?['minutes'] == 0,
        'positiveDelay': arguments?['minutes'] == 0
            ? initial['positiveDelay'] ?? initial['interruptionDelay']
            : arguments?['minutes'],
        'autoResumePolicy': null,
      };
    }
    if (method == 'smartResumeFollowUp') {
      return initial = {...initial, 'smartResumeFollowUp': arguments?['mode']};
    }
    if (method == 'enablePreset') {
      presetCalls++;
      return presetRequest.future;
    }
    if (method == 'saveSchedule') {
      saved = arguments;
      if (arguments?['editing'] == false) {
        return initial = {
          ...initial,
          'schedules': [
            {...arguments!, 'id': 'created'},
          ],
          'statuses': {'created': 'armed'},
          'savedId': 'created',
        };
      }
      return {...initial, 'savedId': arguments?['id']};
    }
    if (method == 'appVersion') return {'version': '1.13.4'};
    if (method == 'diagnosticReport') {
      return {'report': 'Full trace\nTwo lines'};
    }
    return method == 'snapshot' ? initial : snapshotData;
  }
}

class _UpdatingService extends FakeService {
  final events = StreamController<SchedulerSnapshot>();
  Map<Object?, Object?> current = {...snapshotData, 'root': 'authorized'};
  bool failSnapshot = false;

  @override
  Stream<SchedulerSnapshot> get updates => events.stream;

  @override
  Future<Map<Object?, Object?>> call(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (method != 'snapshot') return super.call(method, arguments);
    requests.add(method);
    if (failSnapshot) throw StateError('Snapshot unavailable');
    return current;
  }
}

Future<void> showPresets(WidgetTester tester, {bool editor = false}) async {
  if (!editor) {
    expect(find.text('Use a preset'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Add schedule'));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text('Use a preset').last);
  await tester.pumpAndSettle();
}
