# Phase 9.2.1 • Is a time-based precision decision safe?

**Retain the inexact initial alarm.** The independent restoration alarm is exempt from the ordinary exact idle quota on the AOSP versions reviewed. It still depends on exact-alarm access. A deadline-only heuristic cannot preserve the ordinary OFF path under all allowed edits, delivery delays and platform histories. The precision gain is real. The safety condition for delivery is unmet.

Continued on experimental/auto-resume-alarm-precision from [2ab7133](https://github.com/zariouh/airplane_mode_scheduler/commit/2ab7133). Production 1.15.0 remains at 8bab59f. The only changes are a research workflow, isolated lab and evidence. No new application permission, APK, release, PR or production integration.

## Why restoration is different

[AlarmScheduler](../../android/app/src/main/kotlin/com/airplane/scheduler/AlarmScheduler.kt) uses ordinary exact allow-while-idle transitions on the RTC or elapsed clock. A distinct RESTORE occurrence uses setAlarmClock. Its broadcast and the ordinary transition are independent ways to reach one serialized scheduler. They should never cause two OFF commands. An alarm-clock registration is not used for precision.

* [Android 15 AlarmManagerService](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/alarm/AlarmManagerService.java) and [Android 16](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-16.0.0_r1/apex/jobscheduler/service/java/com/android/server/alarm/AlarmManagerService.java) assign FLAG_WAKE_FROM_IDLE to alarm clocks. adjustDeliveryTimeBasedOnDeviceIdle admits this flag without ordinary idle history. isExemptFromBatterySaver explicitly includes alarm clocks. Restricted ordinary exact alarms and inexact compatibility alarms use different package/user histories on the tested modern-target configuration. Charging is conditional on idle or battery restrictions. Unrestricted apps and OEMs may differ.
* [DeviceIdleController 15](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/DeviceIdleController.java#L3843) and [16](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-16.0.0_r1/apex/jobscheduler/service/java/com/android/server/DeviceIdleController.java#L3866) test the **next system wake-from-idle time** against a configurable threshold, normally 30 minutes. An imminent alarm can return the device to active/inactive during an attempted idle transition, even during force-idle. A distant registration alone does not prohibit Doze. The earlier 11-minute refusal fits this rule. The 37-minute refusal remains unexplained without the system's actual next wake, threshold and idle history at that instant. Other alarms, setup state and device configuration matter.
* [AlarmManager documentation](https://developer.android.com/reference/android/app/AlarmManager) and [exact-alarm guidance](https://developer.android.com/develop/background-work/services/alarms/schedule) explain why process death differs from revocation. Android holds broadcast PendingIntents across ordinary death. Reboot requires reconstruction. Force-stop is outside that guarantee. Revocation can kill the app and remove **both** zero-window registrations. Registration can throw after a permission check. The existing scheduler must still require confirmed protection before automatic ON. A local callback while alive cannot rescue an absent process. No OEM survival or handset connectivity guarantee follows from these tests.

## Reused real-time evidence

[5-minute measurements](../precision/measurements.csv) and [full scheduler traces](../precision/evidence/) from [Phase 9.2](../precision/REPORT.md) avoid repeating long tests. Distinct populations are shown separately.

| Test | Inexact idle | Exact idle | Interpretation |
| --- | --- | --- | --- |
| Stock initial lateness, 8 each | median 225070.5 ms, max 225084 | median 88 ms, max 113 | Cold five-minute probes, measured receiver entry |
| Ordinary OFF, same samples | 8/8, max +32 ms | 8/8, max +26 ms | Independent RTC only |
| One exact slot per hour, 5 min to RTC | +17 / +4 ms | both pending at about +50 s | Artificial restriction on 35 / 36, no RESTORE in this probe |
| Smart, first pause 35 / 36 | +12242 / +224965 ms | +6 / +5 ms | Real scheduler, debug emulator setting transport |
| Timed 37-minute OFF, 35 / 36 | RESTORE +98 / +47, ordinary +162 / +119, dispatch +122 / +69 ms | RESTORE +100 / +100, ordinary +174 / +133, dispatch +123 / +116 ms | Both callbacks seen, one OFF per session, setting confirmed and ownership released. Idle request refused |

The four completed Smart journeys used three distinct real waits and a fourth manual-only pause. No early command. Six exact versus three inexact alarm callbacks were observed because live opportunities can cancel a pending alarm. This is additional evaluation activity with the same initial registration count. Actual CPU wakeups and battery drain remain unmeasured. No new switching, process retention or wake locks in production.

## Selection decision

| Initial evaluation | Benefit | Cost or failure mode |
| --- | --- | --- |
| A • setAndAllowWhileIdle | One elapsed wakeup registration, independent compatibility history on these images | Batching can leave connectivity enabled longer |
| B • setExactAndAllowWhileIdle | Much lower lateness in prior cold and scheduler runs | Can spend the last restricted exact slot used by ordinary OFF, even for an interactive or otherwise ineligible evaluation |
| C • choose B only beyond one quota window | Avoids spending the slot for known short gaps | Same risk as B after delayed delivery or a shortened deadline |
| D • keep A plus existing eligible lock events | A live event can win after the wait and cancel pending work without a second timer | No new event if already locked. Availability depends on follow-up and observer lifetime |

Plain setExact lacks idle admission. A non-wakeup timer cannot cover a sleeping phone. Sampling interactivity at registration says little about the state at delivery. Alarm-clock semantics are inappropriate for a resume check. Keep A with existing D opportunities. Leave both OFF paths, Smart and Timed policy, subsequent checks, independent detection recovery and the five-minute rule unchanged.

[Controlled-clock model](boundaries.py) and [outputs](boundaries.csv) deliberately give the adaptive rule a known 60-minute history window. Run `python3 research/adaptive/boundaries.py | cmp - research/adaptive/boundaries.csv` from the repository root. Original gaps of 5, 10, 15, 30 and 60 minutes choose A. At exactly five, even slight lateness can make switching ineligible. At 90 or 180 minutes C chooses B. With a fixed window and immutable deadline more than a window past **actual charged delivery**, that particular debit would age out. But a shortened overlap can leave six minutes after delivery, still enough for a legal switch. A very late delivery can do the same. Even three deliveries at minutes 0, 10 and 20 could all be in history at a revised OFF at minute 26. The fourth manual pause is no quota reset.

The model tests one free slot versus empty histories at quotas 1, 3 and 72. These are counterexamples, not estimates of normal use. Three attempts alone would not exhaust 72 slots. There is no supported app API guaranteeing a reserved ordinary OFF slot or exposing a complete future package quota, idle transitions, vendor configuration and edited deadlines. Canceling a pending timer cannot undo a charged delivery. No finite **registration-time** margin establishes the requested safety property.

## New Android 15 and 16 comparison

[Probe](Probe.java) • [runner](probe.sh) • [workflow](../../.github/workflows/adaptive.yml) • [traces](evidence/) • [completed experiment](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50167715856)

Each fresh emulator uses an actual one-slot hourly quota and Battery Saver request. A disposable package registers both RTC alarms 90 minutes beyond a **20-second accelerated** minimum. The host terminates the process and requests deep idle. The cold receiver simulates an edit at receipt by replacing both alarms for 45 seconds later. This stresses a change after delivery without waiting an hour or changing the platform clock. It uses five registration calls through the edited deadline, three initial and two replacements, with no duplicate precision timer. C takes exactly the B branch here. No app scheduler, switch, five-minute eligibility decision or physical radio test is implied. At 45 seconds a real automatic ON would be forbidden. The six-minute counterexample above covers the eligible case analytically.

In the [first run](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50167130654) all four devices entered IDLE with the distant alarm and subsequently refused forced idle at QUICK_DOZE_DELAY with the near alarm. The shell treated refusal as fatal. These [partial captures](evidence/partial/) only establish pre-deadline state. The rerun records refusal and continues. No silent reinterpretation of a refused idle request as an idle delivery.

| API and mode | Minimum requested → received, elapsed ms | Late ms | Edited OFF due | Ordinary late ms | RESTORE late ms |
| --- | --- | ---: | ---: | ---: | ---: |
| [35 A](evidence/api35-inexact.txt) | 83176 → 98296 | 15120 | 143296 | 10 | 39 |
| [35 C](evidence/api35-adaptive.txt) | 77198 → 77451 | 253 | 122451 | 22 | 37 |
| [36 A](evidence/api36-inexact.txt) | 84997 → 97424 | 12427 | 142424 | 13 | 28 |
| [36 C](evidence/api36-adaptive.txt) | 85707 → 86309 | 602 | 131309 | 7 | 10 |

One completed trial per cell. All minima reached a new PID with idle and Saver true. Both OFF callbacks arrived once in every trial with Saver true and idle **false**. All four near-deadline idle requests again failed at QUICK_DOZE_DELAY. The edit and approaching alarm clock are consistent with the AOSP guard. This is encouraging for dual protection. It does **not** reproduce an ordinary OFF failure with RESTORE present, or establish independence of ordinary OFF from quota when restrictions persist. The isolated ordinary path did fail the previous restricted timing test. A policy that relies on exiting idle or a second alarm to make the primary path punctual is insufficient.

In a separate phase each runner armed a fresh pair and changed the exact app-op to deny. Both entries remained listed at the short post-change snapshot. All four attempts to register again hit SecurityException at the first call (alarm clock). The ordinary call was therefore never reached on denial. This test establishes admission failure only. It does not establish survival through a real Settings revocation, later delivery, or reboot.

## Remaining verification

No natural Doze, vendor-specific restrictions, physical wake counts, root execution or on-device connectivity measurements in this extension. No production regression/build gate was entered because no app change met acceptance. Before revisiting, capture both alarm policy histories and both receivers on a restricted handset across a real edit with at least five minutes still eligible. Check the scheduler's single OFF submission, setting readback and independent network restoration separately. Keep normal battery policy and confirm exact access before testing. Do not revoke protection during a live session. Use a disposable test device for revocation and reboot tests. Repeating a long nominal wait alone would not resolve the open safety question.
