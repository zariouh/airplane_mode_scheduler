# Airplane Mode Scheduler

Schedule airplane mode on Android. Automatic changes require a device with root access and explicit authorization for Airplane Mode Scheduler. The app stores schedules and history locally and works offline. On a stock device, you can manage schedules and open Android’s airplane-mode settings from the app.

## Setup

1. Open **Settings** in the app. Choose **Authorize** and approve the request in your device’s root manager. The app shows whether it detected a root provider and whether access was authorized.
2. Open **Alarms & reminders** if Android requires access to exact alarms. The app reloads capability status when it returns to the foreground.
3. Add a schedule. A schedule’s switch records your preference. Its status tells you whether Android registered the alarms or needs your attention.
4. Enable **Schedule notifications** if you want to see execution results. Android can independently block notifications. The **History** tab keeps the most recent 200 entries and has a clear action.

## What a schedule does

- Selected weekdays are start days. A Monday schedule from 10 p.m. to 7 a.m. ends on Tuesday morning. Equal start and end times and empty weekday selections are invalid.
- Overlapping and adjacent windows form one continuous window. Airplane mode stays on while any enabled schedule requires it. An automatic ON requires the scheduler to register a finite restoration time. An uninterrupted weekly schedule with no safe end cannot start an automatic session.
- A manual change from the app takes priority through the next scheduled boundary. A change detected from Android Settings also gives the user control. The scheduler only turns airplane mode off automatically when it owns the current session. Airplane mode that was already on when a window started stays under the user’s control. Android reports state changes, so the app cannot distinguish another user action that leaves the same setting unchanged.
- Schedules use local wall-clock times. During a DST gap, a missing time moves forward by the size of the gap. When an hour repeats, the start uses the first occurrence and the end uses the last. A gap that collapses a window omits that occurrence.
- **Check airplane-mode control** reapplies and verifies the current setting. It preserves your starting state and tests the root command path. Use the [rooted-device checklist](PROJECT_SUMMARY.md#rooted-device-checklist) to verify actual radio changes in both directions.

### Background and recovery

The app recalculates from SQLite after reboot and unlock, an app update, a clock or timezone change, Android granting exact-alarm access, or reopening the app. A delayed alarm recalculates the current window. If an owned session cannot be restored, the app attempts up to three retries after the first attempt and shows a warning on reopening. Permission and root changes can require user action. Android can defer exact-while-idle alarms under Doze, cancel them when exact-alarm access is revoked, and prevent execution after a force-stop until the app is opened again. Device policies and root managers can also prevent switching.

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
(cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug)
```

The build writes `build/app/outputs/flutter-apk/app-debug.apk` on success. Run the following against that file before distributing it:

```sh
apk=build/app/outputs/flutter-apk/app-debug.apk
test -f "$apk"
wc -c < "$apk"
sha256sum "$apk"
"$ANDROID_HOME/build-tools/35.0.0/apksigner" verify --print-certs "$apk"
"$ANDROID_HOME/build-tools/35.0.0/aapt" dump badging "$apk"
```

If Gradle cannot resolve Android dependencies, the same Kotlin planner and state-machine tests can run through JUnit with `tool/test-native-jvm.sh /path/to/gradle-8.14/lib`. These tests do not exercise Android firmware, resource packaging, or Gradle’s Android test task.

### Deliver a build through a draft GitHub Release

If a Codex artifact download fails, reuse the verified APK and attach it to a draft GitHub Release. Record the full source commit when building. Before upload, verify the APK with the commands above and record its package ID, version, and signing certificate SHA-256. Use an authenticated GitHub CLI session with repository Contents write access. Keep credentials out of commands, release notes, and Git.

From the directory containing the APK, use a descriptive filename that includes the app version, abbreviated source commit, and build type. Prepare a release notes file that says **Development test build — real-device verification required** and records the full source commit, check results, package ID, version, signing certificate digest, and any device or upgrade checks still pending. Then run the following with the actual filenames and build commit:

```sh
repository=zariouh/airplane_mode_scheduler
commit='<full commit used to build the APK>'
tag='dev-test-<version>-<short commit>'
apk='<descriptive filename>.apk'
sha256sum "$apk" > "$apk.sha256"
sha256sum --check "$apk.sha256"
gh release create "$tag" --repo "$repository" --draft --target "$commit" \
  --title "Development test build ($tag)" --notes-file release-notes.md \
  "$apk" "$apk.sha256"
gh release view "$tag" --repo "$repository" --json isDraft,targetCommitish,url,assets
```

Use a new tag for each draft so GitHub can associate it with the exact target commit. Confirm the release is still a draft, the target matches the recorded commit, and both assets appear as uploaded. Compare GitHub’s asset SHA-256 digests with local values when available. Otherwise download the attachments into a separate directory and run `sha256sum --check` there. Share the draft release URL with authorized repository users. Keep the binary and checksum as release assets and leave the draft unpublished.

### GitHub Actions fallback for draft APK delivery

When Codex cannot transfer the binary, use [Android draft delivery](.github/workflows/android-draft-delivery.yml). A push that changes the workflow on `fix/scheduler-reliability` starts it without a change to `main`. The workflow checks out the pinned source commit independently of the workflow commit. For a future build, update the source commit, draft release ID and tag, and expected APK version checks together. The draft must target that exact commit.

The hosted runner runs the Flutter, Android, and SQLite checks, then sends the ARM64 APK and its checksum directly to the existing draft. The delivery step verifies both uploaded digests and sizes, records the signing certificate, and lists the draft link in the Actions job summary. Run-specific asset names preserve previous build records.

Each run currently generates a separate, temporary development signing key and deletes it from the runner after the build. Use the resulting APK for a fresh installation on a test device. If a future build must support upgrades, configure the existing approved signing identity through GitHub Actions secrets before building and verify its certificate against the installed APK.

## Updates and signing

The package ID is `com.airplane.scheduler`. This branch advances the version to `1.1.0+2`. SQLite schema version 2 adds a revision column and a local history table to the original `airplane_scheduler.db`. Original IDs, descriptions, times, enabled flags and timestamps remain in the same rows. Upgrade logic ignores pre-upgrade alarm payloads because those alarms had no durable schedule identity. If you upgrade while airplane mode is on, the new version cannot determine who enabled it before the upgrade.

A previously distributed APK can be upgraded in place only if Android accepts the package ID, signing certificate or signing lineage, and version code. Compare the signer of the installed or previous APK with the new APK using `apksigner verify --print-certs`. Signing compatibility with the old distribution is unverified. Uninstalling can delete your schedules, history, and preferences.

Debug builds use Android’s debug signing configuration. Release signing uses a local, ignored `android/key.properties` with `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`. Release builds without those settings are unsigned. Use the real distribution key through authorized secret handling. Keep keys and credentials out of Git.

[Quick start](QUICK_START.md) · [Architecture, verification and device checklist](PROJECT_SUMMARY.md) · [MIT license](LICENSE)
