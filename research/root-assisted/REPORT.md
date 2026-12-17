# Phase 9 • Can root improve Go Airplane automation?

## Decision

**Keep Android-managed interruption detection. Keep 1.15.0's follow-up choices.** The strongest root candidate is a short-lived, bound lock observer for users whose ordinary observer cannot start. It deserves a gated hardware experiment. No measured result warrants privileged observation throughout a session, a daemon, removal of the 90-minute limit, or a new default.

The clearest advantage was hearing Android report a swipe lock after the display changed, without running the app's foreground service. The disadvantage was getting there reliably. The helper needed a second app process, a privileged launch and more memory. Some starts missed the test window. After 91 minutes Android 16 delivered on a repeat run and Android 15 missed because the binding was already gone. No consumer root manager or physical energy meter was available. The existing app is the safer shipping choice.

[Code and reproduction](README.md) · [Platform and manager sources](PLATFORM.md) · [Evidence](evidence/) · [Branch](https://github.com/zariouh/airplane_mode_scheduler/tree/research/root-assisted-automation)

## Baseline and unresolved problems

The research starts at [8bab59f](https://github.com/zariouh/airplane_mode_scheduler/commit/8bab59ffd05c567c7f01778ebf4dfb6e360348c7), verified on pre-release/retire-standard-detection, version 1.15.0+37. Production Android and Flutter sources match e39ecc8. All new experiments are separate from the product.

1. [SessionContentJob](../../android/app/src/main/kotlin/com/airplane/scheduler/SessionContentJob.kt) and [SessionMonitor](../../android/app/src/main/kotlin/com/airplane/scheduler/SessionMonitor.kt) register job 710 on the global setting with 1 s update and 5 s maximum batching parameters. Those are scheduling inputs. Android can defer work further. A visible app also observes changes. A healthy uninterrupted session needs no lock observer or detection timer. A missing verified registration can trigger [one inexact repair per episode, three per session](../../docs/detection-1.15.md). Silent loss while nothing runs and brief coalesced state changes remain blind spots.
2. On confirmed OFF, the native scheduler identifies the interruption. Manual stays paused. Timed and Smart get an independent inexact allow-while-idle alarm for the user's 5, 10, 15, 30 or 60 minute minimum from detection. A late report moves the start of the wait. A late alarm matters when the phone is already locked. A lock observer cannot repair an interruption never detected.
3. [Scheduled checks](../../android/app/src/main/kotlin/com/airplane/scheduler/AutomaticResume.kt) add checks 15 then 30 minutes after the preceding evaluation. They survive app PID loss and can miss the first lock by design. Android-managed follow-up uses a deferred idle job plus a process-local live path after initial evaluation. Idle can come much later than lock. The [separate observer](../../android/app/src/main/kotlin/com/airplane/scheduler/SmartResumeObserver.kt) listens earlier, up to 90 minutes from the pause, subject to remaining time, access, service admission and continued availability. Minimum delays of 5 and 60 minutes leave at most 85 and 30 minutes of eligible live coverage. Unavailable or expired observation returns to Android-managed opportunities.
4. [SchedulerRuntime](../../android/app/src/main/kotlin/com/airplane/scheduler/SchedulerRuntime.kt) serializes decisions and repeats suitability checks. Smart requires noninteractive plus keyguard showing. Swipe qualifies. Three live opportunities per pause, 3 s event validity and a conditional 1 s settle are distinct from the durable three automatic switching attempts per effective session and one per pause. Five minutes must remain with independent OFF protection. [AirplaneModeManager](../../android/app/src/main/kotlin/com/airplane/scheduler/AirplaneModeManager.kt) reads Settings without root, uses bounded libsu core operations for switching and verifies the setting. The observation service never owns restoration.
5. The reported December 9 trace suggested process recreation. December 13's second pause hit the then single-attempt policy. December 14 had no recorded live delivery. Neither missing lock can be assigned a handset cause from the available logs. The [process study](https://github.com/zariouh/airplane_mode_scheduler/blob/7c638c79ff879d72209136038720f67c4105f451/research/smart-resume-process-lifetime/REPORT.md) separated cold alarms from cached listeners. The [lifecycle study](https://github.com/zariouh/airplane_mode_scheduler/blob/b1a3267e29d584ffa8d02dd0149c8335a917e679/research/lifecycle-cost/evidence/SHORT-PROBE.md) found cold foreground admission denied under ordinary settings on both APIs, admitted with app exemption. The [earlier detached root test](https://github.com/zariouh/airplane_mode_scheduler/blob/cade6f72c7494fdb87463fd93bdfd622706486b1/research/optimal/REPORT.md) exposed a Stop problem. This study specifically tests a death-linked client instead.

## What was actually measured

Google x86_64 userdebug AVDs, APIs 35 and 36, SELinux enforcing, swipe keyguard. The host could run UID 0. The app's run-as su attempt was denied. The lab used the real libsu 5.2.2 service in non-daemon mode with **host-supplied bootstrap**. No consumer authorization, production command or physical radio ran through the candidate. A successful receipt means a fresh read-only eligibility sample. Results use device elapsed ms from immediately before the host input command. See [timing definitions](README.md).

### 1.15.0 reference

[Existing scheduler journey](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50084644477) · [Measurements and event traces](evidence/reference/) · [Recovery](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50084643835) · [Boot and validation](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50088616087)

| 1.15.0 follow-up | API | OFF to detection | Lock to authorization | To submission | To test success | Resume alarms registered / idle jobs |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| Scheduled | 35 / 36 | 1026 / 1029 | 7110 / 7113 | 7117 / 7135 | 7289 / 7331 | 2 / 0 |
| Android-managed | 35 / 36 | 1021 / 1037 | 861 / 983 | 895 / 1046 | 1095 / 1283 | 1 / 1 |
| Separate foreground | 35 / 36 | 1017 / 1028 | 1186 / 1031 | 1195 / 1051 | 1379 / 1317 | 1 / 1 |

These debug runs shortened waits and scheduled checks and injected a fixed setting transport. Time advanced before the original OFF. The app process was available. Each method reached ON and OFF. Uninterrupted sessions restored OFF. Both multi-pause traces show three automatic ON confirmations, a fourth manual pause, manual ON, original OFF and ownership release. The repair traces found OFF about 82.1 / 85.8 s after reservation, with no immediate ON. These are **reference endpoints**. Only the following paired read-only trials control for the same handoff, process loss and hardware class. There is no lock-to-confirmed-ON figure for the helper.

### Detection

In [discovery](evidence/50101945125/) the ordinary URI job detected emulator OFF with main absent in 1087 and 1096 ms on 35, 2201 and 1629 ms on 36. The cached app observer produced no independent receipt in those trials. In [paired controls](evidence/50103605308/), a direct UID 0 ContentObserver failed on both APIs with SecurityException, “Failed to find PID”. Airplane broadcast registration returned normally, but the root context's setting read failed and no airplane edge appeared before the control job plus a short grace period. The job delivered at 2555 / 2713 ms. [Provider and receiver checks](PLATFORM.md) explain the risk. A shell command per read cannot create a missing subscription. A session-long root process adds residence without demonstrating better OFF detection.

### Eligible swipe lock after main PID termination

The [matched lab](evidence/50103605308/) used a separate foreground service and a bound privileged client. Both return the same style of immutable explicit ticket. Each trial removed the main PID alone. Four scenarios per API were first launch, quiet wait, another launch and Battery Saver enabled. The first pair ran close to boot. Ready denotes listener installation. A missing start received no lock stimulus.

| API | Control or candidate | Ready / started | Accepted / ready | All input-to-receipt ms, sorted | Median ms | Worst ms |
| --- | --- | --- | --- | --- | ---: | ---: |
| 35 | Foreground | 4/4 | 4/4 | 1514, 2325, 3303, 6792 | 2814 | 6792 |
| 35 | Bound root | 4/4 | 4/4 | 1287, 1588, 2169, 3970 | 1878.5 | 3970 |
| 36 | Foreground | 4/4 | 4/4 | 1573, 1761, 1817, 7129 | 1789 | 7129 |
| 36 | Bound root | 3/4 | 3/3 | 1170, 1244, 1285 | 1244 | 1285 |

On 36 the first client signaled bootstrap about 23.5 s after the activity marker, beyond the 20 s host gate. The lock was never issued in that trial. Across ready samples 6/7 bound and 5/8 foreground receipts arrived within 3 s **of input**. Production freshness starts at event delivery. These counts cannot be substituted for a scheduler acceptance rate. Fixed order, small samples and variable boot contention limit the comparison. Saver receipts were 2169 / 1285 ms bound versus 2325 / 1817 ms foreground.

Earlier discovery with shorter setup windows had two failed first bound launches, followed by 3/3 accepted when ready on each API. Cached display-only clients had 0/3 and 0/2 receipts in 7 s when ready. Another 36 client missed startup. Missing callbacks remain unobserved beyond those windows. [API 35 trace](evidence/50103605308/phase9-api35-long-no/bound-quiet.txt) shows display-off while unlocked, keyguard 18 ms later and one send. [API 36](evidence/50103605308/phase9-api36-long-no/bound-quiet.txt) was already locked at the display event. Both signals have value. A delayed lock callback can avoid a blind one-second sleep. Never authorize from an edge alone.

### Already locked at the minimum

The same receiver and an accelerated 15 s target gave these **receipt delays after the target**, one observation per cell. The host provisioned exact access on this package.

| Alarm | 35 ordinary | 36 ordinary | 35 forced deep idle | 36 forced deep idle |
| --- | ---: | ---: | ---: | ---: |
| Current inexact allow-while-idle | 11304 | 1119 | 11081 | 11296 |
| Exact allow-while-idle | 99 | 75 | 97 | 88 |

This smaller, root-independent experiment addresses the already-locked case. It leaves later locks unresolved. Order differed between ordinary and forced-idle trials. AVD idle is a policy state and doesn't demonstrate hardware suspend. Retain the existing alarm pending repeated production-duration tests of quota interaction, Android policy, revocation and independent OFF. Avoid adding a second alarm.

### Stop, restart and repeated pauses

* The [bound client trials](evidence/50101945125/) observed UID 0 teardown on Task Manager Stop via stop-app (32 / 107 ms to closed), force-stop (212 / 173 ms), client death and same-version reinstall. Neither client nor helper was observed at the later sample. Removing only the helper left the client. No attempt was made to wake a stopped package. Stop races with an already dispatched intent, OEM behavior, removal and live manager revocation remain unverified. An ordinary Recents swipe does not supply a dependable cancellation signal.
* The 65 s elapsed lease tests closed 63 / 52 ms after their nominal deadlines on awake emulators. The app process could still be cached. Deep sleep can delay Handler cleanup. Both sender and receiver enforce elapsed expiry.
* [Three independent bindings](evidence/50105481549/) per variant and image, no package reset between cycles. With the main PID absent the bound client delivered one accepted receipt per cycle, in 2190, 1507, 1452 ms on 35 and 1693, 1608, 1023 ms on 36. Foreground times were 9862, 3278, 2325 and 2220, 1713, 1479 ms. [The 9862 ms trial](evidence/50105481549/phase9-api35-long-cycles/service-one.txt) includes 7018 ms between send marker and receiver check. A stale production signal must be rejected. The static lab intent checks request validity and current state but carries no trusted send timestamp. Lab acceptance cannot establish production eligibility.
* Rapid sleep, wake and dismiss yielded zero accepted events across four controls. Keyguard became visible with the phone interactive in both bound traces. On both images a live binding disappeared with reboot, boot count 1 to 2. These are observation tests. The independent [101 passing release unit tests](evidence/reference/units.txt) exercise 1.15.0 policies including reboot, overlapping sessions, command reservation, minimum, delayed swipe locking, reversed events and expiry. The lab never participates in those tests.

### Work while waiting

During matched quiet intervals of about 17 s, before lock, client plus root recorded 0 + 0 CPU ticks on both images, versus 1 / 18 ticks in the foreground controls. Endpoint PSS was 3803 + 62396 KiB on 35 and 4469 + 74588 KiB on 36 versus 15887 / 20417 KiB for the service. At 100 Hz a zero delta is below counter resolution. Hosted load, ART initialization, sharing, reclaim and sample timing matter. The [older 30-minute trial](https://github.com/zariouh/airplane_mode_scheduler/blob/cade6f72c7494fdb87463fd93bdfd622706486b1/research/optimal/evidence/root-wait-cost.csv) observed 0 ticks and much lower endpoint PSS for a detached helper under different conditions.

Cold initialization is material. In the three-cycle test the bound path took 5102, 3942, 3120 ms to readiness on 35, and 6259, 2566, 2620 on 36, including the host. The service took 3521, 2532, 1899 and 3030, 696, 573 ms. Each read-only binding started one root service. Root CPU accumulated by readiness was 331 + 315 + 307 ms and 340 + 228 + 208 ms respectively. No polling commands, observation wake locks, helper switching commands or periodic timers were used. System-side work persists. BatteryStats showed a notification-post lock tag for the service. UID 0 activity couldn't be attributed cleanly to the app. Actual attributed wakeup counts, suspend time, energy per lock, physical radio-off latency and charge saved remain unknown.

Consider a nine-hour session with one pause lasting 30 minutes. A full-session helper would occupy nine hours to avoid at most one cold launch. An on-demand helper occupies about half an hour, zero if uninterrupted. Across three pauses it can pay three starts. Extending a two-hour pause beyond the current limit would add about 30 minutes of exposure and RAM pressure, even if CPU use stays below resolution. Stopping promptly may save more than retaining a helper, but a missed lock can leave the modem active much longer. Compare energy for the whole task with equivalent coverage. These durations are analytical estimates.

### Cold job, early lock and real five-minute minimum

[First run](evidence/50103977768/) · [Repeat with both images](evidence/50104873800/). Each row begins with airplane mode on, lab main PID absent, then host OFF, a real content job and a separate inexact minimum alarm. The host removes the main PID again before the early lock, wakes and dismisses the swipe keyguard, waits, then issues another lock about 3.5 s after eligibility. All six rows accepted exactly one live receipt on the later lock. None authorized a write. Foreground here uses an app-specific exemption on the test AVD. The bound variant has no exemption and requires host bootstrap.

| API / run | Path | OFF to job ms | Job to ready ms | Eligible input to receipt ms | Quiet CPU ticks | Quiet end PSS KiB |
| --- | --- | ---: | ---: | ---: | --- | --- |
| 35 first | Bound | 1454 | 713 | 1145 | 0 + 0 | 4340 + 62008 |
| 35 first | Foreground | 1093 | 376 | 1096 | 1 | 18394 |
| 35 repeat | Bound | 1636 | 864 | 1079 | 0 + 0 | 4545 + 61594 |
| 35 repeat | Foreground | 1339 | 290 | 1096 | 1 | 18619 |
| 36 repeat | Bound | 1227 | 1586 | 1186 | 0 + 0 | 4982 + 69624 |
| 36 repeat | Foreground | 1864 | 408 | 1136 | 2 | 19723 |

The first API 36 run stopped before the first independent-alarm marker appeared within 30 s. The partial artifact doesn't isolate the reason. A fresh run allowed boot stabilization and retained traces on timeout. This is an unresolved setup failure. It is excluded from the completed pairs. Roughly 296 s of quiet CPU at this counter resolution cannot distinguish electrical consumption. The three paired latencies give no compelling speed advantage once both observers are admitted.

In the accelerated 16 s controls on the repeat run, cold unexempt foreground admission failed on both images. The alarm still got a locked receipt 12098 / 12120 ms after target. With a terminated root child it did so at +12031 / +12101 ms, and in forced deep idle at +12058 / +12089 ms. Cancelling invalidated both callbacks and the child closed 37 / 8 ms after the invalidation marker. No cancellation acceptance and no root PID at the final sample. The lab's main recovery here is the minimum alarm. Losing an observer after that alarm already ran is a different case requiring 1.15.0's independent idle/job path.

Sticky app-client freeze commands were acknowledged. Bound helper delivery took 1519 / 1880 ms while a public display-only client had no receipt within 7 s. These first samples alone do not prove kernel freeze. See the independent freezer test below.

### Native cost floor

The [C probe](floor.c) used a blocking signal descriptor and a non-waking deadline. Entry to ready including host input was 15 / 18 ms, process CPU at ready 6293 / 11627 µs, endpoint PSS 585 / 636 KiB and the sampled tick delta zero over 17 s. The artificial signal reached the second marker in 24 / 39 ms. Both exited successfully. This establishes a small blocking-process floor. It excludes real framework subscriptions, secure handoff and lifecycle management. No measured native lock detector exists here.

### Frozen cancellation and a narrower revocation signal

The [first kernel-verified run](evidence/50108866241/) sampled cgroup.events with client frozen=1, helper group frozen=0 and no main PID. Lock receipts arrived in 2235 / 3584 ms. Cancellation from a fresh main process revoked the immutable ticket, but its private unbind broadcast could not promptly run in the frozen client. Both children were still present two seconds later. At the later lock both caught CanceledException and closed without a receipt. Cancellation protected the scheduler while leaving unnecessary privileged residency.

The [second run](evidence/50112498345/) added an empty per-request marker in the app's own files directory. Only the app creates and deletes it. The child observes **that one file** with [FileObserver](https://developer.android.com/reference/android/os/FileObserver), checking existence after subscription and at an event. There is no directory scan or polling. Both client groups remained frozen at the cancellation sample. No helper remained and no cancelled receipt appeared. Time from the app's post-delete marker to closed was 5 / 16 ms. The callback can precede the app log. Lock controls still reached the receiver in 1421 / 3635 ms. This addresses app-initiated revocation in this lab. It doesn't detect root-manager grant withdrawal. File watch admission, SELinux policy, watch loss, stale file cleanup after a crash, concurrent Stop and the hard expiry still require proof. Keep independent token invalidation regardless of marker delivery. This refinement was tested separately from the long trials.

### Five-minute forced-idle follow-up

The [first alarm fixture](evidence/50108866241/) incorrectly retained a 65 s ticket life. All four deliveries were rejected after five minutes. Those traces show alarm delivery only. The corrected fixture used a valid window until three minutes after the minimum. The main PID was gone. Both endpoints sampled IDLE. Alarm order was reversed between images.

| Run | API 35 exact / inexact delay | API 36 exact / inexact delay |
| --- | --- | --- |
| Expired ticket, delivery only | 90 / 72488 ms | 86 / 72011 ms |
| Valid ticket, read-only | 87 ms / pending at close | 94 / 71750 ms |

The API 35 inexact trial ended about 70 s past target. No claim of permanent loss. These are small samples from one image family. A later lock needs a separate event source even if minimum timing is perfect.

### Extended observation changed the decision

One fresh AVD per trial. After confirmed registration the host removed the UI PID, allowed 91 minutes of **real time** without host keepalives and issued the first lock. The lab alone allowed 96 minutes with no evaluation alarm in this isolation test. An awake, untouched screen doesn't reproduce active scrolling, pressure from other apps or overnight suspend.

| Image | Before the lock | Result |
| --- | --- | --- |
| [Android 15](evidence/50103605308/phase9-api35-long-yes/) | Ready at 53361 ms since boot, closed at 694286 ms, before the 5806927 ms deadline. Neither client nor helper present at 5514910 ms. | Missed. The helper lasted 640925 ms after readiness. The Actions job completed because the harness records misses. |
| Android 16 first boot | Client existed at the final setup sample, no helper or ready marker within startup windows. | Startup failure. No lock trial. |
| [Android 16 repeat](evidence/50104592812/phase9-api36-long-yes/) | After boot stabilization, the same cached client and helper PIDs survived. At 91 minutes endpoint PSS was 4350 + 56785 KiB and both added zero sampled ticks. | Lock to send 1469 ms, listener closed at +1470, new app PID accepted at +1908. |

The Android 15 service executed orderly destruction with no intervening lock marker. Loss of the bound client is consistent with this result. Its exit reason and precise death time were not collected. No conclusion about an Android-version difference is justified. In one of two ready long trials the binding was already gone. Simply extending the grant cannot fix this. A detached daemon sacrifices the client-death stop guarantee. For the next experiment capture app exit history on return, the client death reason if available and the last grant transition, without a heartbeat. Preserve the independent fallback even after an apparent successful start.

## Architecture comparison

The battery column describes work or risks. No physical energy ranking is established. Root compatibility concerns the observation path only. Switching still requires the existing authorization in every option. Complexity and maintainability are engineering judgments.

| Approach | Reliability | Response | Battery implications | Memory | Background restrictions | Ongoing observer notification | Root managers | Complexity | Security | Maintainability |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1.15.0 job + scheduled checks | Cold-capable, finite checks | May miss a whole lock | Bounded alarms, radio may stay on | No resident listener needed | Job and alarm deferral | None | Independent | Low | App only | High |
| Job + Android-managed | Idle job survives, live path can disappear | Prompt when live, variable otherwise | No dedicated service | May use cached main | Freeze, job delay | None | Independent | Medium | App only | High |
| Job + current separate service | Good when admitted, limited to 90 min | Early live edge plus settle | Start, notification and residency per pause | One app service | Background admission and service loss | Required while active | Independent | Medium | Private ticket | Existing support |
| Job + bound libsu lock observer | Works with UI PID absent, depends on client and launch | Two relevant signals, variable cold receipt | No polling, pays root startup on every pause | Cached client plus ART | Reclaim, suspend, SELinux, grant | No FGS in lab | All three unverified | High | Privileged code and stop race | Library and OS retests |
| Combined session-scoped root helper | Direct setting subscription failed | Cannot assume prompt OFF | Work even with zero pauses | Long residency | Context and client lifetime | None intrinsic | Unverified | High | Longer privilege window | Poor |
| Existing libsu shell reused for reads | No subscription on its own | Only when invoked | Polling would defeat the goal | Shell plus caller | Denial and command bounds | None | Existing switch path only | Low for a read | Avoid coupling observer to writer | Keep for switching |
| Native blocking helper | Synthetic wait only | Missing supported signal pair | Cheap blocking possible, bridge cost unknown | Small floor | Private platform interfaces vary | None intrinsic | Unverified | High for real signals | Avoid inputs and raw Binder | Poor |
| Persistent daemon | Survives too much, earlier Stop failure | Potentially prompt while alive | Longest exposure and standby uncertainty | Resident | Detached lifecycle | No FGS implied | Unverified | High | Orphan and revocation risk | Reject |
| Cached app display callback | No timely handoffs in discovery | Unreliable | Little dedicated work | Cached client | Deferral and process loss | None | Independent | Low | App only | Insufficient alone |
| Replace minimum alarm timing only | Cold already-locked opportunity | Promising at minimum only | Possible earlier wake and quota impact | No new residency | Exact access and idle limits | None | Independent | Low | Protect OFF priority | Verify separately |

A root-only lock watcher started at the minimum misses an intervening lock if alarm delivery is late. Starting at confirmed interruption admits the live path earlier. Keeping the helper from scheduled ON avoids some bootstraps only when multiple interruptions occur and leaves privilege active throughout healthy hours. Reusing libsu's **library** for a separate, narrowly defined client is preferable to sharing the existing switching shell or executor. No solution here supplies a supported cold callback for every lock after all client processes are gone.

## Proposed next step and safety gates

1. **Ship no automation change from this investigation.** Leave detection, recovery, scheduling, consent, notifications and fallback options intact. An independent timing study can compare one existing minimum alarm in its two forms. Reject any change that risks original OFF or adds a second timer.
2. Only after hardware validation, prototype a private, optional lock-event source for eligible Smart pauses. Keep the content job, independent minimum alarm, Android-managed deferred job and unprivileged path. Start at most one live observer per pause. Require a verified ready response within a bounded startup window. On rejection, timeout, lost binding, revoked access or expiry, invalidate the grant and use existing Android-managed opportunities. Never periodically restart. A killed client cannot report its own loss, so the independent alarm or next legitimate entry must reconcile.
3. Mint a random, one-use, package-private capability tied to user, boot, package revision, effective session, pause, generation and a fixed elapsed deadline. Derive the deadline from detection and the last eligible instant. Do not extend on reconnect. An immutable pending intent alone cannot attest event age. For a real integration use a typed, authenticated event with elapsed timestamp and sequence, delivered through a private endpoint with a per-request token. Reject replay, stale, mismatched, future or expired events. Verify provider identity separately. Today's separateRequest checks a specific service and grant. Never forge that evidence. Keep durable state and event acceptance in the serialized scheduler. Ensure a rejected opportunity can leave the remaining bounded opportunities available.
4. At delivery and immediately before switching, recheck effective overlap, ownership, actual setting, protected OFF, five minutes remaining, minimum, current policy, attempt limits, consent, pause and current lock plus power. Keep existing conditional settling and immediate revalidation. Reserve a switching attempt only through the existing command path. Preserve three live chances per pause, one automatic attempt per pause and three per effective session. Leave manual resume, Stay paused, settings changes, notification dismissal, failure recovery and restoration independent. No helper for Manual or Timed.
5. Cancel capability and listener on success, cancellation, manual action, replacement, update, loss of eligibility or expiry. Never resume old elapsed leases after reboot. Stop must prevent further helper activity. Binder death and FLAG_STOPPED checks alone leave races. Verify concurrent user Stop, lost permission, manager revocation, uninstall and frozen-client cancellation before any deployment. No boot daemon, arbitrary shell interface, exported caller, network, log monitoring or persistent privileges. No control relationship with unrelated app activity. Preserve an ordinary observer interface for any later non-root investigation.
6. **Settings proposal only.** Leave existing defaults and choices alone. If gates pass, test a “Root-assisted” Experimental option under When locked → Checking again. Suggested copy is “Watches for your phone to lock during a pause. Android may delay resuming.” Explain the additional privileged process and duration before opt-in. On failure show “Using Android-managed checks for this pause.” Never silently enable it or request unrestricted access solely for root. No method is ready for retirement. A future replacement for the separate foreground option needs a demonstrably safe, lower total cost across supported managers, including denial and loss.

### Smallest useful hardware work

Use a spare rooted phone with a signed **read-only** test build first. No production APK was built here. Test the actual app-originated grant path separately on Magisk, KernelSU and APatch with SELinux enforcing. Confirm no helper starts without consent, that denying or revoking the grant cannot leave an active listener, and that Stop, replacement and reboot leave no authorized child. If a manager cannot enforce revocation, exclude it. Run an ordinary swipe lock after the five-minute minimum and a lock before the minimum that remains locked. Repeat a late lock after more than 90 minutes only under a deliberately extended lab grant. Record detected OFF, readiness, keyguard edge, receipt, teardown and any fallback. Do not ask users to weaken protections.

Only after safety passes, randomize paired trials against the existing observer. Include an uninterrupted control, identical fixed-radio waiting and a complete scheduled task. Hold screen, signal, load, temperature and charge state comparable. Record external power or calibrated rails, suspend exits, wake-lock time, startup, missed first locks, tail latency and original OFF. Confirm Android setting and restored connectivity separately. A meaningful improvement in timely first locks or energy at equal success and equal restoration safety would justify reconsideration.

## Run index

Use the commit for each experiment. The lab changed over time. The records include negative results even in successful workflows. All eight runs used the research-only workflow.

| Actions | Source | Coverage and outcome |
| --- | --- | --- |
| [50101945125](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50101945125) | ce1d81f | Discovery, lifecycle and accelerated alarms, completed |
| [50103605308](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50103605308) | bc73d6c | Both paired controls completed. Android 15 long miss. [Android 16 initialization failure](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50103605308/job/154481456953) failed the matrix. |
| [50103977768](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50103977768) | 04e6282 | First Android 15 cold tests completed. [Android 16 setup timeout](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50103977768/job/154482762787) failed the matrix. |
| [50104592812](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50104592812) | be30153 | Android 16 extended repeat, completed |
| [50104873800](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50104873800) | f1dc6cf | Both cold repeats, native calibration, freeze and loss controls, completed |
| [50105481549](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50105481549) | c59969b | Three cycles, rapid reversal, reboot and BatteryStats, completed |
| [50108866241](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50108866241) | 1ef7785 | Kernel freezer and stale alarm windows, completed with expected rejection of expired tokens |
| [50112498345](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50112498345) | 2f30236 | Corrected five-minute windows and marker revocation, completed with one pending alarm |
