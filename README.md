# Airplane Mode Scheduler

Schedule airplane mode on Android. Automatic changes require a device with root access and explicit authorization for Airplane Mode Scheduler. The app stores schedules and history locally and works offline. On a stock device, you can manage schedules and open Android’s airplane-mode settings from the app.

## Setup

On a fresh install, **Go Airplane** shows both essential permissions and optional notification switches on one page. Tap either permission row to start with that requirement. **Explore the app** defers setup and keeps your choices. Existing installations open directly to Schedules. An unfinished setup reopens with your current permissions and choices.

The **Root access** row requests authorization in your root manager and uses a read-only check for airplane-mode control. The **Alarms & reminders** row opens the Android special-access screen. The two rows reflect confirmed access and the page offers **Open schedules** when both essentials are ready. **Session controls**, **Start and end updates**, and **Problem alerts** are independent and optional. Setup shows a link to Android notification settings when a selected feature is blocked. **Finish setup** on Schedules reopens the same Go Airplane page with your current access and notification preferences.

1. Open **Settings → Permissions → Root access**. Choose **Allow root access** and approve the request in your device’s root manager. On a phone where the app cannot detect a root provider, use **Try root access** or switch manually in Android Settings.
2. Open **Alarms & reminders** if Android requires access to exact alarms. The app reloads capability status when it returns to the foreground.
3. Add a schedule. A schedule’s switch records your preference. Its status tells you whether Android registered the alarms or needs your attention.
4. Enable **Start and end updates** if you want to see execution results. Android can independently block notifications. The **History** tab keeps the most recent 200 entries and has a clear action.

## What a schedule does

- Selected weekdays are start days. A Monday schedule from 10 p.m. to 7 a.m. ends on Tuesday morning. Equal start and end times and empty weekday selections are invalid.
- Overlapping and adjacent windows form one continuous window. Airplane mode stays on while any enabled schedule requires it. An automatic ON requires the scheduler to register a finite restoration time. An uninterrupted weekly schedule with no safe end cannot start an automatic session.
- A manual change can pause automatic turn-on until the next ON or OFF boundary of the combined schedule. **Resume now** clears that pause. A scheduled window still turns airplane mode off at its ending time, even if airplane mode was already on at the start. In Settings, **Keep airplane mode on** explicitly skips scheduled turn-off until you turn airplane mode off.
- Schedules use local wall-clock times. During a DST gap, a missing time moves forward by the size of the gap. When an hour repeats, the start uses the first occurrence and the end uses the last. A gap that collapses a window omits that occurrence.
- **Presets** offers Quick Sleep (10:00 PM to 7:00 AM next day) and Evening Wind Down (7:00 PM to 9:00 PM same day), both daily. A preview shows the actual times and days before adding or re-enabling a preset. An enabled preset opens its saved schedule in the editor. Confirmation can switch airplane mode on right away if the schedule is active.
- **Quick session** on Schedules turns on airplane mode for a selected duration from 1 minute to 24 hours. The preview includes overlapping or adjacent schedules that would keep it on longer. Extend adds to the Quick session’s own end, up to 24 hours from its start. Ending a Quick session leaves any overlapping recurring schedule in effect. The duration uses Android’s elapsed clock. After a reboot, the Quick session ends and the scheduler restores connectivity when no recurring window still needs airplane mode.
- A schedule’s options menu offers **Skip next session** and **Delay next start**. Both apply to the selected occurrence only. Delay keeps the original ending time, and Undo asks before restoring an occurrence that has already started. One-time changes follow the original start date in the local timezone and expire after that occurrence ends. Editing, disabling, or deleting a schedule clears its one-time changes.
- **Settings → Help & about → Open system airplane-mode settings** opens Android’s own airplane-mode screen. It remains available during switching and recovery and when root access is missing. Android Quick Settings can also change airplane mode manually.
- **Settings → Help & about** contains **Check airplane-mode control**, which reads root access and the Android setting, and **Copy diagnostic report**, which copies the complete troubleshooting trace. See the [device checklist](UX_1_3.md).
- **Settings → Appearance** lets you choose Refined Violet, Midnight Blue, or Slate Mint and follow the system brightness or select light or dark. Both choices are saved locally. See the [typography, colors and visual tests](DESIGN.md).

### Background and recovery

The app recalculates from SQLite after reboot and unlock, an app update, a clock or timezone change, Android granting exact-alarm access, or reopening the app. A delayed alarm recalculates the current window. Before scheduled ON, the app registers the matching OFF deadline as a user-visible Android alarm-clock alarm. An owned session stays protected until the OFF setting settles or you explicitly take ownership. If restoration fails, the app attempts up to three retries after the first attempt. The Schedules tab offers **Restore connectivity** and a shortcut to Android Settings. Android can delay ordinary scheduled starts under Doze, cancel exact alarms when access is revoked, and prevent app execution after force-stop. Root providers and device policies can also prevent switching.

## Build directly in Codex

Use Flutter **3.41.9** (Dart 3.11.5), **JDK 17**, Android SDK platform **36**, build-tools **35.0.0**, and NDK **28.2.13676358**. The checked-in wrapper uses Gradle **8.14** with Android Gradle Plugin **8.11.1** and Kotlin **2.2.0**. The minimum supported Android version is Android 7.0 (API 24). Obtain Flutter and Android tooling from their official distributions. Point `JAVA_HOME` at a full JDK and `ANDROID_HOME` at the installed Android SDK. Codex needs access to Google Maven, Maven Central, Gradle distributions and Plugin Portal, Flutter’s artifact server, and JitPack for `libsu`.

From the repository root in Codex:

```sh
flutter --version
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
python3 tool/test_migration.py
flutter build apk --debug --no-pub
(cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebugAndroidTest)
```

The build writes `build/app/outputs/flutter-apk/app-debug.apk` on success. Run the following against that file to inspect your local test build:

```sh
apk=build/app/outputs/flutter-apk/app-debug.apk
test -f "$apk"
wc -c < "$apk"
sha256sum "$apk"
"$ANDROID_HOME/build-tools/35.0.0/apksigner" verify --print-certs "$apk"
"$ANDROID_HOME/build-tools/35.0.0/aapt" dump badging "$apk"
```

If Gradle cannot resolve Android dependencies, the core Kotlin planner, observer, policy and state-machine tests can run through JUnit with Android SDK platform 36 installed, `ANDROID_HOME` set and `tool/test-native-jvm.sh /path/to/gradle-8.14/lib`. These tests do not exercise Android firmware, resource packaging, or Gradle’s Android test task.

### Deliver an update through the draft GitHub Release

Use [Android draft delivery](.github/workflows/android-draft-delivery.yml). A push that changes the workflow on `fix/scheduler-reliability` starts it. Pin the APK source commit and expected APK version, and verify the numeric draft release ID and existing target. Each attachment's notes record its own source commit.

Follow the [owner signing setup](SIGNING.md) before running delivery. The job requires both signing secrets and the pinned public certificate fingerprint. It verifies the signed ARM64 APK and increasing version code before uploading. Its summary links to the draft, where each APK has a matching checksum.

## Updates and signing

The package ID is `com.airplane.scheduler`. The app version is `1.8.3+17` (ARM64 split version code `2017`). The existing SQLite schema version 2 and schedule rows carry forward. Upgrade logic can read the previous scheduler's stored ownership and pending-ON state. Airplane mode with no stored ownership stays under the user's control.

A previously distributed APK can be upgraded in place only if Android accepts the package ID, signing certificate or signing lineage, and version code. Compare the signer of the installed or previous APK with the new APK using `apksigner verify --print-certs`. The 1.4.2 draft used a temporary key. See the [one-time transition instructions](SIGNING.md#transition-from-142). Uninstalling can delete your schedules, history, and preferences.

Debug builds use Android’s debug signing configuration. Release signing uses a local, ignored `android/key.properties` with `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`. Release builds without those settings are unsigned. Use the real distribution key through authorized secret handling. Keep keys and credentials out of Git.

[Quick start](QUICK_START.md) · [Architecture, verification and device checklist](PROJECT_SUMMARY.md) · [MIT license](LICENSE)

### Interruption notifications

In **Settings → Notifications**, enable **Session controls** to receive a native **Resume automation** action for an interrupted, previously confirmed scheduled session. Schedule-result announcements have their own switch. Android notification access and channel settings also apply. Dismissing a pause leaves the schedule paused. Resume from Home remains available.

In Standard mode, after successful automatic ON, an opted-in listener watches airplane-mode broadcasts for up to 90 minutes of elapsed time, including device sleep. A visible special-use foreground service supports the receiver while it is needed. An interruption stops the service early. Resuming, reopening the app and overlapping schedules share the original budget. One elapsed-time wakeup handles cutoff and service cleanup. Android may delay delivery while idle. Every callback checks the deadline before observing. A foreground activity can independently observe updates while visible.

After cutoff, a single inexact, non-wakeup alarm checks the local Android setting approximately every two hours. The first check is due two hours after cutoff. A delayed check takes one sample and advances to the next future slot. Reboot or a denied background service start falls back to periodic observation. No monitoring wake lock, network check or root read is needed. An OFF followed by ON between samples can go unseen. A pause records detection time. Scheduled OFF, its restoration alarm, completion and retries keep their own deadlines.

The native action validates the session and pause, checks device unlock, scheduling access and command state, and protects the end alarm before requesting ON. The session-control channel requests a silent acknowledgement. Android controls banner presentation. Backgrounding or removing the UI from Recents leaves eligible native work available. After process death, remaining work uses the persisted session. Android force-stop prevents background execution until the user reopens the app.

For device acceptance, schedule a short session, leave the app, turn airplane mode off in Quick Settings, then use Resume from the shade and verify the original OFF time. Repeat with dismissal, screen lock, and an overnight session crossing the cutoff. **Settings → More settings → Advanced → Copy diagnostic report** includes bounded observer, alarm, service, command and notification evidence. Use a device battery trace for energy comparisons.

**Settings → Automatic resume → Advanced options → Detecting changes** also offers **Android-managed · Experimental**. Standard is the default. Android-managed uses one native, network-free subscription to the airplane-mode setting after a confirmed scheduled ON. It rereads the current setting when Android delivers a notification of change. A short OFF → ON round trip may be coalesced. Doze and other background restrictions can delay detection beyond ten minutes. The selection applies to the current session and leaves its OFF deadline and Resume policy intact.

An armed Android subscription replaces the background listener, its persistent notification, the cutoff wakeup, and the two-hour detection checks. The visible app can still observe changes. On a confirmed registration or rearming failure, or if a registration is found missing during normal scheduler work, the current session falls back to Standard's original budget. A delayed but registered subscription does not activate fallback. The existing diagnostic report records callback and sample times, which can differ from the time the user changed the setting.

### Automatic resumption after an interruption

Open **Settings → Automatic resume**. **Manually** is the default, including after upgrade. **After a delay** can resume while the phone is in use. **When locked** requires the phone to be locked and the screen off. Either automatic option can interrupt calls and downloads. The minimum wait starts when Go Airplane notices airplane mode is off. The choices are 5, 10, 15, 30, or 60 minutes. Android may take longer. Changing a behavior or delay warns if it will cancel the current automatic resume request.

Timed Resume requests one evaluation. **Standard Smart Resume** may also check 15 minutes after its first actual evaluation and 30 minutes after its second. It then relies on existing observations. Timed and Smart Resume share a limit of three automatic ON attempts per effective session, one per interruption. Each new interruption starts its own minimum wait. After the third attempt, use **Resume now**. **Stay paused** cancels the request for the rest of the session. **Resume now** still works manually. Notification dismissal leaves the policy intact. Changing the Resume policy or delay leaves the current interruption manually resumable. Pending deadlines are discarded on reboot because elapsed time belongs to a specific boot. The session's attempt count and Stay paused choice persist.

**Checking again** appears under **Automatic resume → Advanced options** for **When locked** and is saved separately from **Detecting changes**. Standard is the default. **Android-managed · Experimental** keeps the first inexact alarm. If the device is still interactive or unlocked, one network-free, non-persisted JobScheduler job waits for Android's device-idle constraint. An already-running process can check up to three distinct screen-off cycles. If the phone is noninteractive and the keyguard has yet to engage, that cycle gets one in-process check about a second later. Screen-on or a stale callback invalidates it. The idle job can run after ordinary process death. It has no exact deadline, and each callback still checks current keyguard and interactivity. These checks have a separate limit from the session's three automatic ON attempts. There is no replacement job or additional alarm while the deferred registration is healthy.

**On-demand observer · Experimental** is available only with Android-managed detection. Standard detection keeps an existing observer choice saved and uses Android-managed checks instead. Returning to compatible detection makes the observer available for the next pause. It can listen from a separate process during an interruption when Android-managed detection is active. The listener can hand off a lock after the minimum wait even if the first alarm is late. Each lease lasts up to 90 minutes from detection and ends sooner if there is no eligible time left. Android can deny or stop the service. The initial alarm and Android-managed follow-up remain available. If a lock appears to have been missed, copy the diagnostic report under **Settings → Help & about** before several more interruptions occur.

The idle constraint can wait about 31 minutes after inactivity on the stock Android 15 and 16 configurations observed in the [earlier research](https://github.com/zariouh/airplane_mode_scheduler/blob/007af1cc591f280a1f58f726715f0c23354ae575/research/automation-observation/REPORT.md). It is separate from lock state and Doze. Device configuration, app standby and Doze can delay delivery further. A job without the idle constraint could run while the phone is still in use. Opportunistic events alone would disappear when the process dies. The experiment combines one constrained job with a bounded live opportunity. This reduces requested alarms from up to three to one on a healthy path. Actual battery impact requires a device measurement.

A rejected or missing job falls back to the remaining Standard schedule where time permits. Switching to Standard cancels a pending job and preserves the pause's delay and evaluation count. Enabling Android-managed after a Standard first check applies to the next interruption. For a quick daily check, stay on the phone through the first Smart Resume check, then lock it. Check the session notification or copy diagnostics if the decision is delayed.

Automatic ON requires at least five minutes remaining and a protected OFF alarm. The observation budget and schedule end are independent. An accepted asynchronous ON can hold a partial CPU wake lock for up to 47 seconds, released when the command finishes. Diagnostics include delivery source and timing, lock state, individual rejection reasons, JobScheduler's pending reason on API 34+, alarm registrations and the protected OFF deadline.

The field report with a 60.817-second OFF readback gap confirms the Android setting was already OFF on the first sample. The bounded broadcast lifetime can end before asynchronous readback completes, so device suspension is plausible. The two monotonic clocks now distinguish time spent suspended from awake-time delays around each sample. The report did not establish suspension or a comparable radio outage. Restoration commands, readback safeguards and wake-lock policy are unchanged pending a trace that identifies the cause.

### Startup profiling

The branch's **Android launch benchmark** workflow pins the delivered 1.8.0 baseline and instruments temporary checkouts. It compiles x86-64 Flutter AOT profile APKs and runs them on the same API 35 Pixel 6 AVD with two vCPUs and 2 GB RAM. Android's `am start -W` reports initial display, and benchmark hooks record the first Flutter raster, authoritative snapshot, and actionable frame. Fresh runs clear app data. Established runs use 24 schedules. Warm runs recreate the activity in the same process. Hot runs return to the existing activity. Root and system-permission dialogs are outside the timing samples.

The profile upgrade check replaces 1.8.0 with the candidate on the emulator with zero and 24 schedules. The test APKs use the runner's profile signing configuration. The released ARM64 APK uses the permanent signing checks documented above.
