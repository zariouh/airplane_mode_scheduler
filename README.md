# Airplane Mode Scheduler

Schedule airplane mode on Android. Automatic changes require a device with root access and explicit authorization for Airplane Mode Scheduler. The app stores schedules and history locally and works offline. On a stock device, you can manage schedules and open Android’s airplane-mode settings from the app.

## Setup

1. Open **Settings → Automatic scheduling → Root access**. Choose **Allow root access** and approve the request in your device’s root manager. On a phone where the app cannot detect a root provider, use **Try root access** or switch manually in Android Settings.
2. Open **Alarms & reminders** if Android requires access to exact alarms. The app reloads capability status when it returns to the foreground.
3. Add a schedule. A schedule’s switch records your preference. Its status tells you whether Android registered the alarms or needs your attention.
4. Enable **Schedule notifications** if you want to see execution results. Android can independently block notifications. The **History** tab keeps the most recent 200 entries and has a clear action.

## What a schedule does

- Selected weekdays are start days. A Monday schedule from 10 p.m. to 7 a.m. ends on Tuesday morning. Equal start and end times and empty weekday selections are invalid.
- Overlapping and adjacent windows form one continuous window. Airplane mode stays on while any enabled schedule requires it. An automatic ON requires the scheduler to register a finite restoration time. An uninterrupted weekly schedule with no safe end cannot start an automatic session.
- A manual change pauses automation until the next ON or OFF boundary of the combined schedule, if one exists. On the Schedules tab, **Resume automation** clears the pause and explains when doing so may turn airplane mode on. Turning airplane mode on independently stays under your control. To take over an already scheduled ON session, use **Keep airplane mode on** in Settings. An Android setting change can pause re-enabling while the scheduler retains responsibility for sending OFF.
- Schedules use local wall-clock times. During a DST gap, a missing time moves forward by the size of the gap. When an hour repeats, the start uses the first occurrence and the end uses the last. A gap that collapses a window omits that occurrence.
- **Quick tools → Quick Sleep** previews the bedtime schedule before adding or enabling it. If a saved Quick Sleep schedule is already enabled, the shortcut opens the editor. An enabled schedule can switch airplane mode on right away if its window is already active.
- **Settings → Advanced → Open system airplane-mode settings** opens Android’s own airplane-mode screen. It remains available during switching and recovery and when root access is missing. Android Quick Settings can also change airplane mode manually.
- **Settings → Advanced** contains **Check airplane-mode control**, which reads root access and the Android setting, and **Copy diagnostic report**, which copies the complete troubleshooting trace. See the [device checklist](UX_1_3.md).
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

When Codex cannot transfer the binary, use [Android draft delivery](.github/workflows/android-draft-delivery.yml). A push that changes the workflow on `fix/scheduler-reliability` starts it without a change to `main`. The workflow checks out the pinned APK source independently of the workflow commit. For a future build, update the source commit and expected APK version, and verify the numeric draft release ID and its existing target. Each asset records its own source commit in the draft notes, so the draft can retain older test builds for comparison.

The hosted runner runs the Flutter, Android, and SQLite checks, then sends the ARM64 APK and its checksum directly to the existing draft. The delivery step verifies both uploaded digests and sizes, records the signing certificate, and lists the draft link in the Actions job summary. Run-specific asset names preserve previous build records.

To make subsequent test builds updateable, create or select a dedicated development JKS keystore on a trusted machine and back it up securely. Use alias `development-test` and the same password for the store and its key. In GitHub **Settings → Secrets and variables → Actions**, store the base64-encoded keystore as `TEST_SIGNING_KEYSTORE_BASE64` and its password as `TEST_SIGNING_PASSWORD`. The job reconstructs the keystore in its temporary directory, writes an ignored signing configuration, and deletes both when the build step ends. Verify the certificate in the release notes against the installed APK before testing upgrades. With both secrets absent, the job creates a temporary signing key for a fresh installation. The key from the 1.1 GitHub-hosted test build was temporary and cannot be reused.

## Updates and signing

The package ID is `com.airplane.scheduler`. The app version is `1.4.1+7` (ARM64 split version code `2007`). The existing SQLite schema version 2 and schedule rows carry forward. Upgrade logic can read the previous scheduler's stored ownership and pending-ON state. Airplane mode with no stored ownership stays under the user's control.

A previously distributed APK can be upgraded in place only if Android accepts the package ID, signing certificate or signing lineage, and version code. Compare the signer of the installed or previous APK with the new APK using `apksigner verify --print-certs`. Signing compatibility with the old distribution is unverified. Uninstalling can delete your schedules, history, and preferences.

Debug builds use Android’s debug signing configuration. Release signing uses a local, ignored `android/key.properties` with `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`. Release builds without those settings are unsigned. Use the real distribution key through authorized secret handling. Keep keys and credentials out of Git.

[Quick start](QUICK_START.md) · [Architecture, verification and device checklist](PROJECT_SUMMARY.md) · [MIT license](LICENSE)
