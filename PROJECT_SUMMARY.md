# Scheduler engineering notes

This document records the 1.1 reliability baseline. See the [1.2 regression investigation and rooted-device checklist](REGRESSION_1_2.md) for the current override, restoration and diagnostic behavior.

## Architecture

Flutter and Riverpod present snapshots from the native method and event channels. Kotlin is the sole writer of the original SQLite schedules. One process-wide worker serializes writes, alarm delivery, root state transitions, and lifecycle recovery. The Android receivers use `goAsync()` with a bounded lifetime; shell work runs on a dedicated executor. Credential-protected SQLite is opened after unlock. Root must be authorized explicitly in Settings before automation.

The planner computes windows from an injected clock and device timezone. Next start and end events use the union of enabled windows. Per-schedule PendingIntents use the full schedule ID and edge as URI path segments. A persisted generation and schedule revision reject stale, deleted, edited, disabled, early, and legacy events. A repair alarm covers the interval between a schedule edit and new registration when Android accepts the repair alarm.

Automatic ON requires a separately registered future end alarm. The app persists session ownership before attempting ON. Root success requires both command exit codes and a matching observed Android setting. Restoration attempts preserve ownership when they fail, schedule a bounded retry when possible, and write history. The actual setting is read after a process restart and when the process receives the Android airplane-mode broadcast. Same-state external actions and changes Android never delivers cannot always be identified. Device-specific ownership, root-authorization and alarm state are excluded from backup and transfer.

## Completion matrix

| Original finding | Status | Relevant code and verification |
| --- | --- | --- |
| Alarm failures were swallowed and UI showed success. | Implemented but requires device verification | `AlarmScheduler.kt`, `SchedulerRuntime.kt`, `scheduler_service.dart`. JUnit covers unsafe ON with partial registration; Flutter tests independent readiness. |
| Root error paths falsely reported success and blocked receivers. | Implemented but requires device verification | `AirplaneModeManager.kt` and `SchedulerEngine.kt`. JUnit covers exit/readback failures, partial writes, and loss of root during recovery. Android shell timeout and radio effects need device tests. |
| Dart and Kotlin generated incompatible alarm IDs. | Implemented but requires device verification | `SchedulePlanner.kt`, `AlarmScheduler.kt`. JUnit tests identity segments and stale generation/revision checks; PendingIntent delivery and cancellation need Android. |
| Native delivery used stale schedule payloads; edits could leave old alarms. | Implemented but requires device verification | `SchedulerRuntime.kt`, `DatabaseHelper.kt`, `AlarmReceiver.kt`. JUnit covers missing and changed revisions, legacy and duplicate delivery. Upgrade delivery needs Android. |
| Overnight weekdays, equal times, and empty selections were wrong. | Implemented and verified | `SchedulePlannerTest.kt`, `scheduler_service_test.dart`. JUnit covers Monday, Sunday, month/year, DST and timezone changes; Dart validation tests pass. |
| Overlapping schedules could turn airplane mode off too early. | Implemented and verified | `SchedulePlanner.kt`. JUnit covers overlap, adjacency and continuous schedules without a restoration time. |
| No clear manual ownership or restoration after fails. | Implemented but requires device verification | `SchedulerEngine.kt`, `SchedulerRuntime.kt`. JUnit covers prior user ownership, override expiry, interrupted sessions, watchdog gate and retry budget. |
| Reboot and process recovery could be lost, and root setup was tied to the Activity. | Implemented but requires device verification | `BootReceiver.kt`, `SchedulerRuntime.kt`. JUnit covers mid-window and expired-window reconciliation and process recreation with persisted ownership. Receiver delivery and direct-boot timing need Android. |
| Onboarding used obsolete ADB steps, duplicate permissions and mandatory battery exemption. | Implemented but requires device verification | `AndroidManifest.xml`, `MainActivity.kt`, `settings_screen.dart`, `README.md`. Flutter verifies Settings navigation and the stock-device shortcut; real grants and revocations need Android. |
| Edits lost flags/timestamps; Quick Sleep could be duplicated; diagnostic always forced OFF. | Implemented but requires device verification | `DatabaseHelper.kt`, `SchedulerRuntime.kt`, `add_schedule_screen.dart`. SQLite fixtures confirm additive schema changes, Flutter covers preservation on decode and repeated taps. Diagnostic uses the starting state. |
| Upcoming, History, Settings and notifications were incomplete. | Implemented but requires device verification | `home_screen.dart`, `history_screen.dart`, `settings_screen.dart`, `SchedulerRuntime.kt`. Widget tests cover navigation and failure history; notifications need Android. |
| Runtime font network access and unused dependencies. | Implemented and verified | `app.dart`, `pubspec.yaml`, `pubspec.lock`. Removed the font fetch and unused packages including WorkManager; offline resolution and Flutter tests pass. |
| Missing native/Flutter regression coverage; analyzer suppressed by old CI. | Implemented and verified | `android/app/src/test`, `test`, `tool/test_migration.py`. JUnit, Flutter tests and analyzer run directly in Codex. |
| Build setup was not reproducible, missing a lockfile and wrapper, with inconsistent version and debug release signing. | Implemented but requires device verification | `.flutter-version`, `pubspec.lock`, Gradle wrapper and build files, `README.md`. Flutter resolution and JVM tests run with pinned tooling. Previous APK signer is unavailable for comparison. |
| Debug APK, Android lint and Gradle Android test tasks. | Blocked | Direct Codex Gradle resolution receives HTTP 503 from Google Maven for the AGP 8.11.1 plugin marker. JitPack also returns 503 for the libsu 5.2.2 AAR. Repeated requests and an offline cache check did not supply the missing artifacts. |

## Rooted-device checklist

Use a test device where losing connectivity briefly is acceptable. Verify the displayed airplane-mode setting and actual radio/connectivity changes where applicable.

- [ ] Install on a stock device or deny root. Check setup labels, the Android settings shortcut, and absence of automatic switching. Grant root, revoke it, and verify the status and history after returning to the app.
- [ ] Deny exact-alarm access, save a currently active schedule, and verify the app never starts an automatic ON session. Grant exact-alarm access through Android Settings and verify that reconciliation registers alarms. Revoke access during an owned session and check what the device’s Android version permits.
- [ ] Run a Monday-only overnight schedule. Verify ON on Monday and OFF on Tuesday. Run adjacent and overlapping schedules and verify one uninterrupted active interval.
- [ ] While a window is active, edit its times, turn its switch off, or delete it. Check the result and wait past the old transition. Repeatedly tap Quick Sleep and verify a single preset.
- [ ] Turn airplane mode on before a scheduled interval. Confirm the scheduler leaves it on at the end. Make manual changes in the app and Android Settings during a window, including while the app is in the background. Check ownership and override expiry.
- [ ] Reboot before a scheduled start, during an owned window, and after missing the end. Check recovery after unlocking without opening the app. Reopen after force-stop and check reconciliation. Test a timezone change and a manual clock jump across a boundary.
- [ ] Use idle mode and battery saver with the screen off. Measure delays and verify that the restoration alarm or recovery eventually runs when the OS permits. Revoke root before the end of an owned session and check bounded retry history plus the connectivity warning.
- [ ] Toggle notification permission and the in-app preference. Confirm a notification-denied alarm still executes. Confirm history persists, remains bounded, and can be cleared. Check 12-hour and 24-hour time formats.
- [ ] For upgrade testing, compare both APKs’ package IDs, version codes, and certificate SHA-256 digests. Install the compatible APK over v1 on a test device with a disabled schedule, custom description and historical timestamps. Confirm those original fields survive, old alarms do not toggle airplane mode and the migrated schedule can be edited. Do not uninstall the only copy of schedules as an upgrade test.
