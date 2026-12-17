# Phase 9.2 • Minimum wait precision and the independent OFF deadline

Base [1.15.0+37](https://github.com/zariouh/airplane_mode_scheduler/tree/8bab59ffd05c567c7f01778ebf4dfb6e360348c7). The [previous experiment](https://github.com/zariouh/airplane_mode_scheduler/blob/99fe0af/research/root-assisted/REPORT.md#five-minute-forced-idle-follow-up) showed +87/+94 ms exact, one late inexact and one pending. Its initial expired window measured delivery only. The new tests separate an ordinary RTC transition from Go Airplane's additional restoration alarm.

## Decision

Keep 1.15.0's production alarm strategy. Exact idle-capable delivery materially improved the first evaluation on the tested images. It also consumed the same quota as the ordinary OFF transition in a reproducible restrictive configuration. The dedicated restoration path provides important redundancy. The product should retain both lines of defense. No extra precision alarms, permissions, app behavior, root helper, version allocation, signing or release changes. The candidate remains a debug-only experiment.

## What runs

* [SessionMonitor.scheduleResume](../../android/app/src/main/kotlin/com/airplane/scheduler/SessionMonitor.kt) uses one immutable explicit AUTO_RESUME broadcast with setAndAllowWhileIdle(ELAPSED_REALTIME_WAKEUP). [ResumeRequest](../../android/app/src/main/kotlin/com/airplane/scheduler/AutomaticResume.kt) derives the minimum from actual detection using elapsed time including suspend. Timed and Smart share it. Manual has none. [The original change](https://github.com/zariouh/airplane_mode_scheduler/commit/21a6d7e) treats these checks as optional and batchable. No evidence established an optimal battery saving.
* Session and pause plus target in the URI separate requests. Unchanged registrations are deduplicated in process. Old identities are cancelled when replaced. Saved token, current session, pause, boot and elapsed due checks reject stale or early delivery. The worker rechecks the active plan, policy, ownership, command slot, authorization, exact access and protected deadline. Losing exact access blocks automatic ON even though the current evaluation alarm can be scheduled without it. Permission revocation can remove Android exact alarms and kill the process. No precision option compensates for lost restoration rights.
* Smart requires noninteractive and keyguard showing, including swipe, with a fresh pre-write check. Initial unsuitability can lead to scheduled checks 15 then 30 minutes from the preceding actual check, or an idle job and available live opportunities. Separate observation can win before the alarm after the minimum within its 90-minute grant. Three live chances and conditional one-second settling are independent of three actual attempt reservations per effective session and one per pause. Stay paused, manual action and invalidation fence old work. No extra alarms are needed for live events. Detection repair is an independent failure-only inexact wakeup.
* [AlarmScheduler](../../android/app/src/main/kotlin/com/airplane/scheduler/AlarmScheduler.kt) registers ordinary transitions using setExactAndAllowWhileIdle with RTC_WAKEUP or elapsed wakeup for elapsed OFF. Generation, occurrence and deadline identities protect against stale callbacks. RESTORE and RETRY use the existing setAlarmClock path. RETRY may fall back to inexact allow-while-idle. Mutation protection uses exact with an optional inexact fallback. [SchedulerRuntime](../../android/app/src/main/kotlin/com/airplane/scheduler/SchedulerRuntime.kt) also maintains local recovery while alive. The existing alarm-clock mechanism was never used to improve resume timing.

## Why the clocks diverged

[Android's alarm guide](https://developer.android.com/develop/background-work/services/alarms/schedule), [AlarmManager](https://developer.android.com/reference/android/app/AlarmManager) and [Doze](https://developer.android.com/training/monitoring-device-state/doze-standby) describe deferral, special access and rate limits. The Doze guide warns of a nine-minute per-app limit. The API reference also describes much longer possible spacing. Neither is a portable safe guard interval.

In AOSP [15](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/alarm/AlarmManagerService.java) and [16](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-16.0.0_r1/apex/jobscheduler/service/java/com/android/server/alarm/AlarmManagerService.java), inspect maxTriggerTime, lowerQuota, adjustDeliveryTimeBasedOnDeviceIdle, adjustDeliveryTimeBasedOnBatterySaver and the two AppWakeupHistory objects. On these modern-target, non-exempt fixtures:

* Inexact windowing can add 75% of request lead time. The dump for [API 35](evidence/50144271485/api35-inexact-restricted.txt) shows a 224970 ms window. A 300 s delay can therefore pick up almost 225 s from batching alone, plus execution overhead. Process startup can add delay. A receiver stamp is the first app callback, not the kernel dispatch timestamp.
* Ordinary exact idle PendingIntents carry the standalone and idle flags (0x5). Inexact idle requests use compatibility history (0x20). Stock dumps show 72 and 7 respectively per rolling hour. Package and user determine the history. Clock base, URI and receiver identity do not partition it. Alarm-clock wake-from-idle has a separate exemption. These implementation values can change, including on OEM images.
* With the exact quota deliberately tightened to one per hour, the exact evaluation pushed the independent ordinary RTC transition past its requested deadline on **both** APIs. [35](evidence/50144271485/api35-exact-restricted.txt) moved 662456 to 1082416 elapsed ms. [36](evidence/50144271485/api36-exact-restricted.txt) moved 682348 to 3801982. These are policy timestamps. No callback was seen by about +50 s. Related inexact controls left RTC delivery at +17/+4 ms. The first attempted quota change in run 50141242482 remained at 72 and counts as a stock replicate. Only verified dumps count as restricted. The reduced quota is a stress condition, with no claim that a retail phone uses it.
* At 07:55 exactly with an 08:00 end, a decision at 07:55:00.001 already fails the five-minute check. Even a rejected evaluation can spend a platform delivery slot. At six minutes remaining the exact path can rescue a legitimate opportunity missed by batching. A simple cutoff such as nine or fifteen minutes cannot guarantee separation given delayed delivery, earlier use, schedule edits and configurable quotas. Exact access alone doesn't disclose headroom. Suppressing a second alarm by cancelling it after dispatch cannot refund quota.

## Alternatives

| Choice | Precision and trade-off |
| --- | --- |
| Current setAndAllowWhileIdle | Cold-capable, batchable, preserves the separate exact budget on the measured builds. Large lateness is real. |
| setExact without idle allowance | Both plain trials were still pending at the ordinary OFF transition in deep idle. |
| setExactAndAllowWhileIdle for first check | Strongest timing improvement for Timed and already locked Smart. Can spend the ordinary transition budget and trigger a separate wake even if interactive. |
| Adaptive by current lock state or end distance | State at registration can change. Adding an alarm on lock duplicates paths and depends on live process availability. No reliable future quota bound. |
| Event-only, job, handler, non-wakeup or window | Keep legitimate live opportunities. No new lock edge is due when a phone stays locked. A job or process-local timer can't guarantee waking at minimum. |
| Exact follow-ups | More contention for uncertain benefit. Keep subsequent checks inexact. Never use an alarm clock, listener loophole, extra process or wake lock for optional precision. |

## Reproduction and measurements

[Probe.java](Probe.java) and [lab.sh](lab.sh) use one isolated package per Google x86_64 AVD. One independent exact RTC alarm is registered before elapsed alarms. The main PID is terminated without force-stop, swipe lock occurs about two minutes into the five-minute wait. Repeat pre-registers three distinct test stimuli 310 s apart to exercise real elapsed history. These are delivery probes without app switching or real session budgets. Saver runs request Battery Saver without forcing Doze. Check the idle and saver fields. Other profiles force idle. The gap4 negative control deliberately schedules a probe production would skip.

[All elapsed measurements](measurements.csv) are regenerated with python3 research/precision/summarize.py. ID 0 denotes the ordinary RTC control expressed in elapsed time. Other IDs are evaluations. Blank fields mean pending at capture. CPU is cumulative process CPU in ms. Each trace retains app-specific alarm evidence. The decision column is a read-only Smart snapshot. Each path registers one alarm per stimulus, zero switching attempts and zero observation wake locks. No duplicate alarm for the same request. Alarm delivery counts do not measure suspend exits. The lab does not establish electrical cost, physical wakeups or modem behavior.

### Matched stock delivery

Initial five-minute targets only from [50141242482](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50141242482), four fresh instances each per API and method, including Saver, the first repeat stimulus and the nominal restricted profile whose actual quota remained stock. Each had a cold process, screen off at two minutes and idle at receipt.

| Method | First delivery count | Median late | Worst late | Ordinary RTC count | Median / worst RTC late |
| --- | ---: | ---: | ---: | ---: | ---: |
| Inexact idle | 8/8 | 225070.5 ms | 225084 ms | 8/8 | 7 / 32 ms |
| Exact idle | 8/8 | 88 ms | 113 ms | 8/8 | 7 / 26 ms |
| Plain exact | 0/2 in window | pending | pending | 2/2 | 111 / 132 ms |

Across the two three-stimulus trials per method, Android delivered all six exact and all six inexact callbacks. Two inexact deliveries on 36 came one millisecond apart. Worst inexact lateness reached 457487 ms. Exact kept the three deliveries separate. The independent RTC probes covered 4, 5, 6, 9, 10, 15 and 30 minute target gaps. Additional samples and actual constrained trials are in [50144271485](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50144271485). They cover specific clock and quota histories, not every combination.

### Production scheduler in an isolated debug checkout

[journey.py](journey.py) edits only CI's disposable test checkout. It reuses the existing observer_e2e instrumentation with a fixed emulator UID 0 connectivity transport. It retains the full five-minute wait, real schedules and Android setting reads. The candidate substitutes the alarm call in this fixture. All exercised AUTO_RESUME registrations in these runs are initial, since the cases use Timed or the on-demand path. Never apply this experimental substitution wholesale to production. No handset root authorization, production shell execution or radio-connectivity measurement is implied.

The Smart fixture uses the observer's app-specific exemption. The first pause locks at two minutes, the second at minimum +120 s and the third at the minimum. All four completed journeys reached the three-attempt ceiling with distinct pause IDs, a manual fourth resumption and exactly one original OFF dispatch. The candidate and baseline used 24 and 30 minute sessions respectively after the original 150 s post-target baseline timeout expired on both images. The later run allowed longer batching. No device clock jumps. Absolute times below are elapsed ms except OFF, which is wall-clock lateness relative to the original end.

| First Smart pause | Requested | Receiver | Late | Worker validation | Fixture ON dispatch | Setting observed ON | OFF dispatch late |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 35 inexact | 380035 | 392277 | 12242 | 392283 | 392378 | 392556 | 161 |
| 35 exact | 382404 | 382410 | 6 | 382412 | 382443 | 382657 | 160 |
| 36 inexact | 457109 | 682074 | 224965 | 682095 | 682164 | 682396 | 130 |
| 36 exact | 410097 | 410102 | 5 | 410106 | 410262 | 410351 | 144 |

Each first decision allowed ON once. Test observation includes the fixture's 250 ms sampling granularity. See [first journeys](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50141422611) and [successful repeats](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50144350712). The selected Smart observer allowed live wins when an inexact alarm had not fired. Six exact alarm callbacks versus three inexact ones across those four completed journeys demonstrate that changing an API without adding registrations can still create extra work. No measured physical energy ranking follows.

### Independent restoration

The [initial Timed run](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50141621098) had one SDK download failure, recovered in the repeat. The [verified one-slot Timed matrix](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50147293778) used a real 11 minute session. All four showed INACTIVE rather than deep idle. [Android 15](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/DeviceIdleController.java) and [16](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-16.0.0_r1/apex/jobscheduler/service/java/com/android/server/DeviceIdleController.java) check isUpcomingAlarmClock even during forced idle, with a default 30 minute horizon. The protected alarm is consistent with that exclusion. The read-only quota probe deliberately isolates the ordinary RTC edge without this extra protection.

| API / mode | Timed decision | RESTORE receipt late ms | Ordinary OFF receipt late ms | OFF dispatch late ms |
| --- | --- | ---: | ---: | ---: |
| 35 exact | automatic | 101 | 143 | 118 |
| 36 exact | automatic | 67 | 158 | 90 |
| 35 inexact | still pending at +9 s, fixture resumed manually | 140 | 97 | 119 |
| 36 inexact | still pending at +9 s, fixture resumed manually | 113 | 52 | 76 |

All four confirmed OFF and ownership release. The short fixture establishes restoration when ON. It cannot establish permanent failure of a pending alarm. The separate [37-minute protected test](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50152808483) tested a longer interval. All four devices reported quota=1, refused forced idle at entry and still reported INACTIVE at the later sample. The cause of refusal was not isolated. An upcoming alarm is only one possible explanation. These are valid Timed runs with independent restoration, **not verified deep-idle restoration**.

| [37-minute evidence](evidence/50152808483/) | Target elapsed | Receipt elapsed | Late ms | Worker validation | Fixture dispatch | RESTORE late ms | OFF dispatch late ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 35 inexact | 402980 | 584753 | 181773 | 584755 | 584782 | 98 | 122 |
| 35 exact | 406110 | 406113 | 3 | 406114 | 406132 | 100 | 123 |
| 36 inexact | 459478 | 684458 | 224980 | 684461 | 684489 | 47 | 69 |
| 36 exact | 429998 | 430001 | 3 | 430002 | 430023 | 100 | 116 |

Each recorded one post-interruption ON dispatch and setting=1 at follow-up, one OFF dispatch, setting=0 and ownership release. No exact timestamp of the first confirmed automatic ON readback was recorded here. The unchanged minimum gives real precision benefits with exact delivery. Changing it would trade away isolation from the ordinary transition quota. Protected OFF did not fail in these app runs. Before reconsidering the change, verify both delivery paths with genuine idle at the minimum under quota pressure, including overlapping edits and recovery. Do not change the cutoff or add a parallel timer to mask that risk.

### Verification and limits

Local Flutter analysis clean, 174 Flutter tests passed, 103 release JVM tests passed, two migration and five delivery tests passed, release lint passed. [New boundary tests](../../android/app/src/test/kotlin/com/airplane/scheduler/ResumeAlarmBoundaryTest.kt) exercise the real eligibility policy with controlled clock offsets, denial after reservation and stale/policy conditions. No changes to production sources. The project instrumentation and isolated probes cover API 35 and 36. The two initial timeout results and the partial SDK run remain in the run index above.

This phase did not reproduce every cancellation, app upgrade, permission revocation, frozen-process, reboot or exact registration exception on-device. Existing tests and code inspection cover portions of those paths. A permission check races with revocation, so a future exact candidate would need a guarded single registration, fallback on definite denial and explicit handling of total failure. No assumed ability to re-create revoked OFF protection. A frozen main, delayed delivery and a busy scheduler can all add latency. Natural deep sleep, OEM policies, exact CPU wakeup counts and per-command lock durations require further instrumentation. Test on spare hardware with a known end time and record the diagnostic report after an early lock and a late lock. Check real connectivity independently at the end. Do not relax the five-minute rule.
