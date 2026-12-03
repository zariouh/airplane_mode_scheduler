# Go Airplane 1.9.0 interruption consolidation and Doze investigation

The decision target is detection of sustained OFF within ten minutes. Android-managed detection has no bearing on the protected scheduled OFF deadline. The earlier study was based on the delivered 1.8.3 app. This follow-up separates the 1.9.0 scheduler change from the observation experiments. [Earlier report](https://github.com/zariouh/airplane_mode_scheduler/blob/007af1cc591f280a1f58f726715f0c23354ae575/research/automation-observation/REPORT.md) · [Earlier raw runs](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47075009254)

## Production change

`SchedulerRuntime.reconcile` loads schedules and session state and plans the active window once for a monitor tick. It passes the fresh setting reading through to the native engine. The same engine applies the unexpected-OFF decision whether it received a read-only sample or is repairing or executing a schedule. A quiet background observation publishes session state without rechecking exact-alarm access or registering schedule edges. A visible observation still refreshes readiness and the UI, and a due Resume evaluation still checks readiness. Both update monitoring once. The root-write-time Smart Resume sample and lock, deadline and expiry checks are still separate because those conditions may change before execution.

A fresh OFF in an eligible confirmed scheduler-owned session can become a resumable interruption. An OFF with evidence of a discrepancy but without that provenance becomes a conservative hold. It suppresses automatic ON, leaves protected ownership intact, and cannot create a Resume request. Expired windows and unsettled commands stay on the established completion and recovery paths. Explicit Manual Resume and Stay paused still carry intent and still use the same window and policy controls. An alarm or observer sample alone cannot authorize the root write. The release also incorporates the earlier manual-mode correction. Switching airplane mode on early preserves the scheduled OFF deadline unless the user explicitly takes ownership with Keep airplane mode on. [Production source](https://github.com/zariouh/airplane_mode_scheduler/commit/7951bfa2d08dd6b7afd9c0b5321b68405e8d40aa) · [Manual deadline correction](https://github.com/zariouh/airplane_mode_scheduler/commit/d553847)

## Evidence and method

The standalone probe registers only the exact `Settings.Global.AIRPLANE_MODE_ON` URI. Its primary evidence is a real setting change made through Android ConnectivityService or SystemUI. It uses a one-second content batching delay and a five-second batching cap. Neither setting is an execution deadline. For sustained changes the harness brackets the write and readback using Android monotonic time, then stops sending ADB commands during the observation window. A single post-window trace identifies callbacks that had occurred by then. JobService records both entry and the first fresh read. The gap between those two values is probe processing, separate from the time Android waited before starting the job.

The forced trials use stock DeviceIdleController timings and a shell command to enter deep idle, with the foreground service confirmed absent. An explicit exit and wake after the observation window is a separately recorded positive control. The screen-off trials keep the DeviceIdleController state machine and its maintenance-window scheduling, while shortening the emulator timers so natural transitions can be examined in CI. They cannot establish typical overnight timings. The real SystemUI trials launch a separate matrix so forced-idle state does not carry over to the user-interaction cases. [Extended matrix](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47079478434) · [SystemUI and phone lab matrix](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47081670550)

## Platform behavior relevant to the ten-minute target

Android 15 AOSP defaults schedule the first deep-idle interval at one hour, with successive intervals multiplied by two to a maximum of six hours. These are source defaults. They can be overridden on actual builds and are unrelated to JobScheduler's content batching window. The API 35 Google APIs emulator reported a 15-minute first deep-idle interval and a 30-minute second interval. Forced entry skips the ordinary transition into deep idle; it still uses the state machine's scheduled maintenance alarms. A finite period with no transition cannot establish that the job never runs. Light idle, deep idle, standby quota and Android's separate device-idle job constraint have different clocks. A longest interval from a compressed AVD should not be treated as a default interval or an OEM guarantee. [DeviceIdleController source](https://android.googlesource.com/platform/frameworks/base/+/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/DeviceIdleController.java) · [Android Doze and app standby guide](https://developer.android.com/training/monitoring-device-state/doze-standby)

Waking an unlocked device can cause Android to exit ordinary Doze. With AOSP's default `wait_for_unlock` behavior, showing the locked screen can leave the device idle. JobScheduler allows for a background recheck delay of about three seconds when leaving idle, while some foreground or exempt workloads get earlier opportunities. Opening the shade briefly while locked and immediately putting the phone to sleep may therefore produce a different result from waking, unlocking, and continuing to use it. A callback with `doze=false` alone does not identify a maintenance window. Correlate the controller's event log and the first setting read to distinguish maintenance from a wake or unlock. [Controller source](https://android.googlesource.com/platform/frameworks/base/+/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/DeviceIdleController.java) · [DeviceIdleJobsController source](https://android.googlesource.com/platform/frameworks/base/+/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/job/controllers/DeviceIdleJobsController.java)

The configured Resume delay starts at confirmed detection. A five-minute minimum after a seven-minute detection delay makes the first possible evaluation twelve minutes after the intervention, before any later policy or system deferral. A content callback has no trustworthy timestamp for the original gesture. The production bounded Smart Resume alarms remain in use.


## Light-idle results from screen-off entry

Both shortened-timer runs started the sustained OFF change in light `WAITING_FOR_NETWORK`, with deep state `INACTIVE` and no forced-idle flag. Logs show the radio change restored a network, Android entered light `IDLE_MAINTENANCE`, and the content job sampled OFF before the window closed. The display remained noninteractive and the swipe keyguard was engaged.

| API | Detection interval | Job entry to read | Within one minute |
|---|---:|---:|---|
| 35 | 2.412–2.502 seconds | 5 ms | Yes |
| 36 | 1.834–1.934 seconds | 1 ms | Yes |

Neither emulator entered deep idle naturally. Their dumps reported `mUseMotionSensor=true` and `mMotionSensor=null`. AOSP deliberately omits the normal deep-idle alarm under that combination unless the state machine has already advanced beyond sensing. This limits overnight realism. API 35 showed a later light-maintenance entry roughly 319 seconds after the network-triggered one. The trigger and configured linear increase differed from the timing of the initial transition, so this is a state-machine observation and not a default overnight cadence. [Raw shortened-timer results](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47079478434) · [AOSP motion-sensor and alarm logic](https://android.googlesource.com/platform/frameworks/base/+/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/DeviceIdleController.java)


## Ordinary screen-off entry with stock timers

This run left timers unchanged, waited 4½ minutes after screen-off, changed the setting, and sent no commands for 10½ minutes. Android changed its idle state naturally. API 35 was in light `IDLE` when the setting changed. Its next scheduled light maintenance window opened about three minutes later, and the job read OFF during that window while the screen and swipe keyguard stayed locked. API 36 was still in light `INACTIVE` when the setting changed, so the job ran before light idle imposed restrictions. Neither entered natural deep idle.

| API | State at change | Detection interval | Within 1 / 5 / 10 minutes |
|---|---|---:|---|
| 35 | Light idle | 187.755–187.835 seconds | No / Yes / Yes |
| 36 | Screen-off, light inactive | 0.910–1.050 seconds | Yes / Yes / Yes |

The configured minimum Resume delay comes on top of these measurements. For example, the API 35 result plus a five-minute minimum yields a first eligible evaluation roughly 8 minutes 8 seconds after the intervention, before Android's scheduling delay or Smart Resume's lock check. [Stock-timer artifacts](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47080776560)

## Forced deep-idle results with unchanged timers

Both jobs stayed pending through the sustained OFF change, and the controllers remained in deep `IDLE`. Neither job delivered at 15 or 30 seconds, or at one, two, five or ten minutes. The probe held no foreground service. The platform had scheduled its first deep maintenance window beyond each measured interval. The explicit unforce-and-wake control was the first observed delivery in both runs.

| API | Quiet duration | First scheduled deep maintenance after entry | Delivery while quiet | Fresh read after explicit exit |
|---|---:|---:|---|---:|
| 35 | 12 minutes | About 15 minutes | None | 4.701 seconds |
| 36 | 15 minutes | About 60 minutes | None | 6.067 seconds |

These finite observations establish misses of the ten-minute target. They do not establish that a pending job stays blocked after a normal maintenance window opens. [Extended Android 15 and 16 artifacts](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47079478434)

## Deep-idle maintenance with a controlled interval

On the first API 35 controlled run, Android was configured with a two-minute first interval, entered forced deep idle once, and then opened maintenance on its own alarm. The job read the sustained OFF setting 122.431–122.771 seconds after the change. The device remained locked and noninteractive, and the probe took 3 ms from callback entry to the fresh read. AOSP recorded a transition into deep `IDLE_MAINTENANCE` and back to `IDLE` 30 seconds later. The controller scheduled a longer next interval, consistent with its backoff. This confirms that delivery can occur during maintenance without requiring a screen wake.

The first API 36 controlled run applied the timer change too late for the forced-entry alarm. It still reported a one-hour initial timer at entry, and the job read OFF after 1.992–2.622 seconds with deep idle reported and no recorded maintenance transition. That run is evidence of variability around entry and a test setup discrepancy. It is excluded from the matched two-minute maintenance comparison. [First controlled maintenance run](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47081291592)

A repeat verified the configured timer and the JobScheduler idle gate before writing the setting. Both images delivered in the first scheduled deep maintenance window, with no intervening wake and with keyguard still engaged. API 35 read OFF after 114.653–114.783 seconds. API 36 read OFF after 113.812–114.012 seconds. The short timer answers whether a real system maintenance window can deliver the job. The unchanged-timer results answer whether the same near-start intervention meets ten minutes on these builds. [Idle-gated maintenance repeat](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47083000445)

## SystemUI interaction and the phone lab

The lifecycle repeat on Android 15 captured a real Quick Settings tap that changed the setting to ON, and the content job read ON in 1.607–2.127 seconds while interactive and unlocked. The earlier experiment also verified a real tap. In the follow-up emulator interaction matrix, the harness could not locate the tile reliably in every shade state. Where it found and tapped a tile during the immediate-lock or locked-screen cases, the Android setting stayed ON. These cases provide no measured Quick Settings detection latency. The separate lab itself installed, armed, received a real ConnectivityService change, displayed its fresh read, and canceled registration on both Android 15 and 16. The experimental APK has its own package so it can sit alongside the production app. [SystemUI and lab tests](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47081670550) · [Lifecycle repeat with real SystemUI tap](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47082562796) · [Earlier successful SystemUI tap](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47074235622)

A separate follow-up used the visible Airplane mode switch in Android Settings as an actual user-interface comparator. Both images were in light idle or waiting for network before the wake. Waking and dismissing the swipe keyguard returned both controllers to `ACTIVE` before the tap. The real switch changed ON to OFF in each case.

| UI path | API 35 detection interval | API 36 detection interval |
|---|---:|---:|
| Wake and unlock, then keep using the phone | 1.018–1.088 seconds | 1.030–1.070 seconds |
| Wake and unlock, tap OFF, and immediately lock again | 1.536–1.646 seconds | 1.507–1.607 seconds |

The immediate-lock callbacks ran after the screen became noninteractive and the swipe keyguard engaged. A normal wake and unlock therefore created a delivery opportunity in these trials even when the phone was immediately relocked. This verifies the real Settings UI, while the exact lock-screen Quick Settings path still needs a physical-device test. The earlier externally triggered OFF trials cover the case of no screen wake. Rapid shell-generated OFF → ON round trips coalesced to the final setting in the earlier runs. The follow-up could not obtain a verified real Quick Settings round trip. [Real Android Settings interaction artifacts](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47083275001)

## Background and process restrictions

The lifecycle repeat on both APIs verified delivery after ordinary background process death, after task removal, on entry to and exit from airplane mode with Wi-Fi disabled, and after the boot receiver explicitly rearmed. The host verified process absence before the kill-case change and task absence before the removal-case change. The Android 15 Restricted-bucket sample delivered, and the Android 16 sample stayed pending during the 12-second restricted window and delivered after the bucket returned to Active. Earlier repeats showed the reverse on individual runs, so these are variability examples. The content trigger registration cannot be persisted by JobScheduler. Android Force stop removed the registration on both images. Neither observed a subsequent setting change until explicit relaunch and re-registration. The extended trials separately record the PID before the change and confirm the probe has no foreground service. [Lifecycle repeat](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47082562796) · [Earlier process, reboot, and restriction evidence](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47075009254)

## Recommendation

Keep the production 90-minute listener, cutoff, two-hour observation cadence, and bounded Smart Resume policy. The extended runs establish that a sustained change near the start of default deep idle can wait beyond ten minutes. The light-idle results also establish a useful delivery opportunity, especially when disabling airplane mode restores connectivity. The shorter processing time in the probe points to Android execution availability as the limiting factor. The production periodic fallback itself has a known two-hour blind spot after cutoff. Retaining it preserves today's behavior while the real-phone trade-offs remain open.

The next decision depends on actual lock-screen and usual awake interactions on the user's phone, including a trial where radios remain offline. Use the separate read-only lab alongside a normal session for comparison, then outside an active session for content-only behavior. Its package has no foreground service and cannot authorize a command or change ownership. Compressed timing, forced idle and a separate lab package each answer different questions. Collect actual overnight process, memory, wake-lock and battery traces before inferring energy savings.

If physical-device tests support content-triggered observation across relevant cases, trial replacing the observation service and then remove the 90-minute cutoff, phase transition and most or all timed detection checks only after identifying any necessary bounded fallback. Keep the foreground/UI observer and independent restoration work. If maintaining the job requires a resident listener as well, only accept that hybrid if it demonstrably reduces total background activity or closes a meaningful gap. Extending the existing event-driven listener is a separate candidate if late-session responsiveness matters and device profiling supports its service lifetime, ongoing notification and resource costs. [Physical-device procedure](https://github.com/zariouh/airplane_mode_scheduler/blob/research/go-airplane-physical/research/automation-observation/DEVICE-PROCEDURE.md)

## Regression and delivery

Production source `7951bfa2d08dd6b7afd9c0b5321b68405e8d40aa` passed 67 native JUnit tests, 111 Flutter tests, Flutter analysis, the migration and delivery checks, and Android release lint. The API 35 delivery runner recorded one nine-test instrumentation run and four one-test runs covering native session controls, periodic observation, denied notifications and Smart Resume. The Smart Resume fixture was a non-rooted emulator. Actual root switching and physical radio restoration are separate device checks. [Signed delivery and emulator run](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/47079316013)

The draft APK was downloaded back independently. Its archive and SHA-256 verified, its package is `com.airplane.scheduler`, and its only native ABI is `arm64-v8a`. Android reports version 1.9.0 and version code 2018. The APK uses a valid v2 signature with the same signing certificate as the independently downloaded 1.8.3 APK.

- APK SHA-256 `3430ab643c3d9d62e79710019867c7ee9316a3ef0e0006f9bababd8c4fd438ea`
- Certificate SHA-256 `3ba2156fc1e40c41426299ee4d2c13dcf1f0e1a3ed09306b36829e5ad5062f5a`
- [Go Airplane 1.9.0 ARM64 APK](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Airplane-Mode-Scheduler-1.9.0-7951bfa-arm64-v8a-github-test-47079316013-1.apk) · [Checksum](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Airplane-Mode-Scheduler-1.9.0-7951bfa-arm64-v8a-github-test-47079316013-1.apk.sha256)
