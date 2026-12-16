# Go Airplane 1.14.0 automation validation

## What changed

The observer choice is now offered only when Android-managed detection is effective. Choosing Standard detection preserves the saved observer preference and the current pause. Android-managed checks can still operate. Switching back can enable the observer for a new interruption, never for a second lease on the current one. Temporary detection fallback is shown for the session, observer failure for the pause, and idle job failure as scheduled checks when time permits.

The scheduler separately verifies compatibility, including when the picker is stale. It discards unknown follow-up writes, retires observer identity on conversion and checks the live event's age again immediately before switching. Losing known switching or exact-alarm access during the first wait clears obsolete automatic work at reconciliation. The scheduler preserves its independent restoration responsibilities, including existing early recovery when a protected end cannot be maintained. No added permission, root operation, observation wake lock, service, alarm or polling loop.

[Inventory, disposition and retention evidence](automation-inventory.md). No migration of saved choices. The native window still carries the same session, suppression, attempt count, legacy compatibility fields and pause generation. Unknown stored enums use the existing Manual or Standard defaults. The database schema, presets, history, notifications, appearance and switching transport did not change.

## How to interpret the baseline

* [Disposable switching lab](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/49922926872) uses an isolated checkout. The test-only transport executes fixed commands through the AVD's authorized UID 0 shell, reads the real Android setting twice and leaves the scheduler, command guards and protected end in place. This does not exercise a handset root manager or establish connectivity. No test hooks are injected in the signed release.
* The paired scenarios arm a real schedule for the next minute. A test-only minimum of 12 seconds and a first Standard retry of 8 seconds bound the wait. The harness sends the existing alarm ticket when due if needed and advances wall time near the original OFF after completion. This measures a controlled opportunity, not production alarm delivery latency. The three-interruption journey additionally drops wake hints, delays one keyguard sample and stops one service deliberately.
* [Stock integration](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/49923155371) exercises actual content observation, cold entry, startup denial, early locks, cancellation, lease expiry and handoff. In the accelerated cold fixture a dispatch rejected before a write releases its reservation. This is distinct from a successful ON.
* [Lifecycle controls](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/49923419947) use disposable debug builds, UI automation and Android shell controls. Battery conditions, process loss and user stops must be interpreted separately.
* Rendering uses the real Flutter screen, bundled fonts and synthetic scheduler snapshots. It does not exercise TalkBack on hardware. Use AUTOMATION_QA=1 and VISUAL_QA_DIR with tool/settings_refinement_qa_test.dart. All 16 main Settings screen captures were byte-identical to the corresponding 1.13.7 renders. The comparison uses the same capture harness on an archive of 2424594 and on the new interface.

## Timing and energy boundaries

On each eligible interruption the original wait alarm remains armed until consumed or cancelled. A separate observer may win after the minimum even before this alarm. Standard detection's 90 minutes begin at the original confirmed scheduled ON. The separate observer's 90 minutes begin at detection of each eligible interruption and can be cut short to leave at least five minutes at session end. The timer runs in process and can be delayed by suspension. Elapsed-time checks still reject an expired event. A service may leave a cached process behind.

The clock-controlled suite covers 5, 15, 30, 60, just before 90, exactly 90, just after 90 and 120 minutes, across all minimum choices. At 90 minutes the separate grant has expired. The original wait and idle path remain independent. After an unsuitable initial check a live process can still take an Android-managed opportunity. Android does not equate lock with idle. Inexact checks, Doze, app standby and manufacturer restrictions can delay delivery. No new long-duration experiment was needed.

Read-only probes from [earlier work](https://github.com/zariouh/airplane_mode_scheduler/blob/cade6f7/research/optimal/REPORT.md) reached eligibility on 6/6 first locks after loss of the main PID with a split observer and 0/6 with a same-process observer. These are historical controls. They are excluded from current success counts.

A dormant process can reside in memory without holding a wake lock. Registration counts cannot identify actual suspend exits. Instrumentation and shell work affect CPU and RSS. A successful early ON can shorten time with radios potentially active, but Android setting changes do not verify radio use. No electrical meter, handset power rails or matched radio-energy traces were available. Three full observer windows could total 270 minutes. Manual resumptions without automatic dispatch can allow other pauses, so this is not a hard per-session service cap.

## Daily acceptance check

1. Choose **When locked**, your usual minimum, **Android-managed** detection and **On-demand observer**. Check Android battery access if your phone restricts background starts. Swipe-only lock is sufficient.
2. During an ordinary scheduled session, turn airplane mode off. Continue using the phone. After the minimum measured from detection, press power once and leave it locked without reopening the app. If you lock earlier, expect Android's later check. Beyond 90 minutes expect best-effort fallback rather than immediate lock delivery.
3. If you interrupt again, expect a new wait. After three automatic attempts, use **Resume now**. **Stay paused** suppresses automatic resume for that session. Check the airplane-mode setting at the original end.
4. If something fails, note the time of the interruption and lock, whether the app was reopened and whether Battery Saver was active. Copy **Settings → Help & about → Copy diagnostic report** soon afterward. The local trace can distinguish admission, registration, event delivery, eligibility, command and setting result. A missing broadcast is not proof that Android killed a process.

## Future work

Keep event sourcing separate from authority. A future observer should emit a scoped request to the existing worker and support revocation, explicit user stop and expiry. The existing root authorization and exact alarm checks, transport availability, protected OFF registration and recovery are separate constraints. A non-root assessment must establish a lawful switching and restoration capability before offering automation. The present observer alone supplies neither. Retain both independent follow-up methods until comparable handset tests show cold delivery, delay, coverage and energy trade-offs.

## Matched measurements

[CSV with counters and timing](automation-baseline.csv). Each cell is **API 35 / 36** in milliseconds, one scheduled trial per configuration per image. Run `python3 tool/observer_e2e/summarize.py path/to/on-demand-setting-journey-api*` on the downloaded switching lab artifacts. The four CSV method keys follow table order.

| Detection + follow-up | OFF input to detection | Lock input to authorization | To command submission | To test transport entry | To scheduler-confirmed ON |
|---|---:|---:|---:|---:|---:|
| Standard + Standard | 173 / 239 | 7109 / 7107 | 7117 / 7123 | 7122 / 7129 | 7318 / 7307 |
| Managed + Standard | 1026 / 1020 | 7111 / 7108 | 7121 / 7118 | 7125 / 7135 | 7324 / 7324 |
| Managed + managed | 1031 / 1033 | 932 / 893 | 968 / 956 | 982 / 965 | 1176 / 1164 |
| Managed + separate | 1040 / 1033 | 1002 / 953 | 1063 / 976 | 1077 / 984 | 1273 / 1170 |

Input includes Android processing of the power key. Times use elapsed timestamps, with the local trace interval from submission to the authorization or completion record applied before any clock jump. Confirmation means scheduler consumption of a successful setting readback. The fixture can see the setting earlier. The Standard delay is controlled by the accelerated retry. Its first lock does not itself trigger evaluation.

* Both live paths caught both first locks in these matched cases. Managed registered one main screen listener. Separate registered one independent listener, no simultaneous main listener, one screen-off per trial and no fallback. Observer starts to removal took 13,906 / 13,653 ms. Screen-off receipt to removal took 145 / 116 ms. Each trial had two evaluations, one authorized automatic switch, three test writes including scheduled ON and original OFF, and no failed automatic write. Standard follow-up registered two resume alarms. Each managed method registered one and one deferred job. These are registrations, not measured wakeups.
* The main PID was held by instrumentation for at least 85.5 to 92.1 seconds. Across approximately five quiet seconds, main CPU deltas by row were 2 / 9, 3 / 2, 3 / 2 and 4 / 8 ms, including measurement activity. Main RSS ranged from 141,052 to 146,744 KiB. Separate RSS was 110,908–111,164 / 116,172–116,556 KiB with zero observed tick delta at this resolution. RSS includes shared pages. One bounded automatic command lock per trial spanned 170–196 ms in the trace. No observation lock was added.
* Warm managed delivery was similarly fast. There is no evidence here to promote separate observation to the default. Its advantage is retaining a live event source across loss of the main process. In stock cold trials the observer delivered to a new scheduler with **346 / 632 ms** from event to submission. Both returned UNSUPPORTED on the ordinary transport. The lab's successful setting changes and those cold submissions are different measurements.
* All 12 switching lab journeys finished with the Android setting at zero and ownership released. These comprise the eight comparisons, two uninterrupted controls and two multi-interruption journeys. A small number of successful trials cannot establish a handset success rate.

## Scenario coverage

| Cases | Evidence and limits |
|---|---|
| A, P | Uninterrupted controls on both images and every switching journey retained the original end. Final restoration was observed on the emulator with the test transport. Permanent loss of root, alarm access or a stopped package may prevent physical restoration. |
| B, C, E, F | Swipe keyguard, early event ignored, later eligible lock despite omitted wake hint, interactive first evaluation and lock after it. ObserverReliability also checks duplicate and reordered events. An already locked phone can be evaluated by the original minimum alarm. |
| D, G | One forced late engagement followed by conditional settling on each image. Reducer and scheduler checks for stale, expired and interactive transitions. Rapid unlock is timing-sensitive, so the final phone-state check remains necessary. |
| H, I | Each multi-interruption trial resumed three times, including a controlled service loss. The fourth required manual resume. Suppression, stale actions, request invalidation and independent session identity also have policy and notification tests. |
| J, K | Main PID absent before the observer delivered. A separate deliberate service stop in the switching lab led to ordinary live fallback and completion. Android can remove both processes. Neither registration nor a running service proves delivery. |
| L, M | Normal cold admission denied on both images. App-specific access allowed registration in these runs. An early lock did not consume an attempt. Expiry led to managed fallback. Long intervals used controlled clocks. |
| N | ContentObservationIntegrationTest covers active pause, saved observer, incompatible or unknown writes, temporary fallback and loss of capabilities via injected state. Planner, engine, alarm, UI and migration tests cover overlap, schedule changes, authorization and preference invalidation. No real superuser revocation was performed. |
| O | Reboot invalidates elapsed work. Removing a task from Recents is distinct from explicitly stopping the app. Manufacturer task management varies. Android Task Manager Stop can leave scheduled alarms and jobs in place. Force-stop can prevent all delivery until a user opens the app. No guaranteed termination callback. |

## Visual evidence

[Light comparison](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Go-Airplane-1.14.0-automation-comparison.png) · [Dark comparison](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Go-Airplane-1.14.0-automation-dark.png) · [Choices](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Go-Airplane-1.14.0-automation-choices.png) · [Pending, fallback and limit](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Go-Airplane-1.14.0-automation-states.png) · [All palettes](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Go-Airplane-1.14.0-automation-palettes.png) · [320 dp at 165%](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Go-Airplane-1.14.0-automation-320dp-165.png)

Draft assets require an account with release access.

## Reproducing the checks

| Check | Result |
|---|---|
| Flutter analysis and full suite | No analyzer issues, 158 passing tests |
| Settings and automation capture harnesses | 16 tests each. 112 automation states per revision, plus the Settings comparison. Synthetic states include saved but unavailable, startup fallback, current pause, exhausted allowance and long values. |
| Native release unit tests and standalone runner | 100 release tests and 93 in the overlapping offline subset. Android test APK assembled. |
| Release lint | 0 errors and 44 warnings including KTX suggestions, launcher resources, deprecated usage and an application-context singleton warning |
| Python database and delivery checks | 2 migration and 5 delivery checks passed |
| Stock Android 15 and 16 | Both integration gates passed, including cold admission controls, lost main PID, stale tickets, expiry, content rearming, method compatibility and first follow-up checks |
| Paired Android 15 and 16 setting experiments | 12 of 12 passed. [Trace extracts](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Go-Airplane-1.14.0-automation-baseline.txt) include the four-way baseline and the separate multi-interruption cases. |

The matched cases hold the main process alive, so they cannot establish its ordinary eviction time. The instrumented journey that forced delayed lock detection and intentional observer loss sampled success at 250 ms intervals. The lock-to-observed-setting values for pauses one through three were 2128 / 1887, 3630 / 2308 and 1577 / 1111 ms respectively. These include the harness's state checks and are separate from time to scheduler confirmation in the table.

For Recents, [prior task-removal controls](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/48620943204) removed the probe on both images and left the idle job pending. This is historical evidence for that probe, not a test of swiping away the current foreground service. A launcher gesture alone cannot be assumed to terminate or preserve an observer.

## Delivery verification

[Draft PR #4](https://github.com/zariouh/airplane_mode_scheduler/pull/4) targets `experimental/on-demand-smart-resume` at 2424594. The signed [1.14.0 ARM64 APK](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Airplane-Mode-Scheduler-1.14.0-5a60373-arm64-v8a-github-test-49923155371-1.apk) and [SHA-256 file](https://github.com/zariouh/airplane_mode_scheduler/releases/download/untagged-f14b5c75e812f105c046/Airplane-Mode-Scheduler-1.14.0-5a60373-arm64-v8a-github-test-49923155371-1.apk.sha256) are in the existing unpublished draft.

* Build source `5a60373444b9a9e8155e5179ad2a7b7a5bb29534`. Later validation, tools and documentation commits leave the shipped application unchanged.
* Internal build 35, ARM64 version code 2035, package `com.airplane.scheduler`, 19,022,067 bytes. The downloaded APK passed ZIP integrity, release flags, architecture, package, name, code and APK v2 signature checks.
* Downloaded SHA-256 `9f877781faec30bebc57ad1f6f6f4816cd1c3bb464eabbbec7a6709c74ec6f1d` matched both the downloaded checksum and GitHub's digest.
* Signing certificate SHA-256 `3ba2156fc1e40c41426299ee4d2c13dcf1f0e1a3ed09306b36829e5ad5062f5a` matched the previous signed 1.13.7 ARM64 code 2034. All 330 prior asset IDs, names and digests were retained.

## Additional lifecycle results

[Both lifecycle jobs passed](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/49923419947). Their same-run debug APKs exercise in-place installation from 2424594. The signed ARM64 update itself was verified statically. The x86_64 AVDs did not install the ARM64 pair.

| Controlled case | Observed on both API 35 and API 36 |
|---|---|
| Upgrade with a live request after admission denial | Preserved window and interruption IDs, detection time, minimum eligibility, attempt and suppression fields, selected policy, delay, detection and saved observer, restoration ownership and protected end. This particular fixture started at zero attempts. The separate import test reloads a nonzero budget and suppression. |
| Observer PID killed alone | The next foreground reconciliation recorded service unavailable and Android-managed fallback. The original resume alarm token and protected OFF survived. No permanent health check. |
| Task Manager Stop equivalent | Foreground service absent. Four active wakeup alarm rows remained, including AUTO_RESUME and transition records. This does not show that they will fire. |
| Explicit force-stop | Service absent and no active wakeup alarm rows for the app. Do not depend on automatic restoration after force-stop. |
| Saver and denied notifications, followed by forced deep idle | Both received an early screen-off, recorded EARLY and remained foreground at collection. The short window ended before eligibility. Later delivery under sustained idle is unmeasured. This combined control cannot isolate each restriction's effect. |
| Reboot | Actual AVD restart and boot reconciliation rebuilt non-persisted content observation. A new Android setting change generated a request. Restoring the obsolete request across boots was not required. |

The API 35 extended run also passed the default instrumentation suite, session notification OCR and action, periodic observation, denied notifications, swipe lock with unsupported switching, and keyboard checks. Both extended runs covered content delivery, follow-up, temporary schedules and notification presentation.
