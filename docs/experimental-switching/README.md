# Test Go Airplane 1.18.0

Install over 1.17.0 without clearing data. Root remains selected after an upgrade. Leave it selected to keep using the previous root commands. Both alternatives are experimental. Run a short, supervised test on your own device before relying on either. An alarm can start the scheduler, but it cannot grant missing switching authority. If airplane mode stays on, turn it off in Android Quick Settings. Check mobile data and calls independently.

## Setup

Open **Settings → Permissions → Switching method** outside a session. Select one method and grant **Alarms & reminders**. Problem alerts are recommended. Keep **Permissions** open until the status is **Satisfied**.

* **Nightzuku** requires the [official manager and matching compatibility stub](https://github.com/kerneldroid/Nightzuku/releases/tag/v13.7.1-r67-hotfix). The stub uses the original Shizuku package name and may conflict with an existing installation. Start the non-root server using Nightzuku’s wireless debugging or computer setup. In Go Airplane, choose **Allow access** and approve ongoing access in Nightzuku. Wireless debugging is for bootstrap. The live connection uses local Binder. Restart the server after reboot or loss of both the supervisor and server. The supported configuration is the Android primary user and a shell server, UID 2000. A root server is refused.
* **Digital assistant** replaces the current assistant. Choose **Open default apps → Digital assistant app → Go Airplane**. Android may use different labels. Invoking the assistant normally shows airplane mode state and shortcuts to system settings and schedules. It has no speech recognition, microphone permission, hotword detection or use of screen contents. Disable Android's optional assist text and screenshot sharing if offered. Select another assistant in Android first when leaving this method. Android must offer the assistant role and a compatible Settings voice action. Manufacturer implementations can reject it or show UI, especially on a locked screen. Default-role policy and store distribution eligibility require separate review.

The app never selects an alternative if the chosen method loses access. Finish the session and resolve any outstanding OFF before changing method. If you switch assistants independently or revoke the provider, reauthorize it or restore manually. Android can defer background work. User force-stop can prevent alarm delivery. After a restart, unlock once to make credential-protected schedules available.

## What the build checks

The scheduler persists the selected method in the existing private preferences. It retains shared timing, restoration, interruption, attempt and lock policies. The non-root path checks protection again at dispatch. The Nightzuku adapter checks both package signing identities, the permission owner, local grant, server identity and approval. It binds a bounded single-use service that accepts two fixed operations and checks the caller. The assistant accepts one matching in-process request, passes the airplane mode intent to Android Settings and ignores stale requests. Neither path writes the global setting. Both confirm the resulting Android state. A confirmation does not prove radio or network recovery.

OFF remains protected during service loss. Normal retries remain bounded. On a return of authority an overdue OFF can be attempted during backoff. An exhausted session has at most one final conditional OFF when access returns, with the attempt persisted before dispatch. Confirmed manual OFF still goes through a second read. A provider or role that never returns cannot be repaired by an alarm. There is no added recurring task, provider watchdog in Go Airplane, or permanent wake lock.

## Evidence and limits

The [emulator fixture](../../tool/switching) adds entry points only to disposable debug builds, calls the real Kotlin scheduler and measures telephony separately. It requires an enforcing emulator and a shell host, and never uses a host airplane-mode write. The host installs packages, starts Nightzuku as shell, simulates user interactions, injects a server failure and inspects state. Each emulator session is externally bounded to 405 seconds after compilation. The [prior provider-loss measurements](https://github.com/zariouh/airplane_mode_scheduler/blob/2cac79c/research/alternatives/RESULTS.md) concern research fixtures, including the complete provider loss and reboot cases. They are not measurements of this release.

The PNGs in this folder are Flutter renders of the application with controlled status inputs. Run `SWITCHING_QA=1 flutter test tool/settings_refinement_qa_test.dart` with FLUTTER_ROOT set. The Android permission dialogs belong to Android and Nightzuku.

| Screen | Light | Dark |
|---|---|---|
| Method | [Picker](violet-light-picker.png) | [Picker](violet-dark-picker.png) |
| Assistant | [Consent](violet-light-consent.png) | [Consent](violet-dark-consent.png) |
| Nightzuku | [Setup](violet-light-nightzuku-missing.png) | [Authorize](violet-dark-nightzuku-permission.png) |
| Assistant | [Setup](violet-light-assistant-permission.png) | [Authorized](violet-dark-assistant-ready.png) |
| 320 dp, 165% | [Picker](violet-light-320dp-picker.png) | [Authorized](violet-dark-320dp-nightzuku-ready.png) |
