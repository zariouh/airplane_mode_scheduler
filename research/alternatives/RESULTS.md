# Experimental record

## Conditions and provenance

Google APIs x86_64 userdebug AVDs, Android 15 (API 35) and 16 (36), enforcing SELinux. No adb root, su, modified images, direct host setting writes for airplane mode, host connectivity switches or production APK. The lab used the released Shizuku 13.1.5 client and unmodified provider binaries. An ADB starter gives actual UID 2000, with an explicit worker UID check. Host ADB remained attached to configure, simulate actions, inject faults and inspect the device. This is not a physical test of wireless pairing, cable removal or manufacturer power management. The apps are disposable Java fixtures. No Flutter, schedule database or production recovery integration ran on device.

The harness simulates an initial exact alarm grant and a person approving the app in the provider dialog. The host arms one short pair, requests background app termination and turns off the screen. Android alarms initiate switching. The client checks current state and lock before ON. No host rebootstrap after fault. A host-requested late evaluation in the Next trial did not itself grant authority. The successful samples used noninteractive swipe keyguard, Wi-Fi off and wireless debugging off. The emulator had mobile data before some switches. The tests demonstrate offline OFF with neither a default network nor mobile registration before restoration.

| Job and checkout | What to inspect |
|---|---|
| [Initial comparison 051eb44](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50662625245) | [Shevery 35](evidence/initial-shevery-35.txt), [Next 35](evidence/initial-next-35.txt). [Night 35](evidence/initial-night-35.txt) and [36](evidence/initial-night-36.txt) safely refused ON because the legacy local grant was absent despite provider approval. [Shevery 36](evidence/initial-shevery-36.txt) sampled too early, after 4,575 ms entry lateness and before the worker reply. Next 36 received HTTP 429 during dependency setup. No trial there. |
| [Provider-specific check and slower AVD a5a7a78](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50663031254) | [Night 35](evidence/night-35.txt), [Night 36](evidence/night-36.txt), [Shevery 36](evidence/shevery-36.txt), [Next 36](evidence/next-36.txt). Native permission added for Nightzuku. Continued to require Android grant and provider approval. Same hash-pinned dependencies using another Maven endpoint. |
| [Role reconnect 2de0bde](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50662684817) | [35](evidence/voice-35.txt), [36](evidence/voice-36.txt). ADB role assignment in setup only. Reboot with ON confirmed, no unlock or recovery request from host. |
| [Settings chooser 0408e25](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50663097485) | [35](evidence/chooser-voice-35.txt), [36](evidence/chooser-voice-36.txt). AVD input simulates Settings selection and acceptance of the system disclosure. Both alarm edges under forced idle. |
| [Late loss 3a74557](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50663377400) | Server loss immediately before OFF, one accelerated conditional retry. See below. |

## Scheduled OFF during a server failure

ON due at +8.5 s. Android 15 OFF at +24.5 s, Android 16 at +29.5 s after accommodating a slow cold start. Server killed about 11.4 seconds before OFF on both. Sample at about 6.5 s after OFF. The process and timing comparison is within each platform. One complete trial per provider per OS per condition. Times in milliseconds.

| Provider / Android | Shell PID before → after | OFF entry late | OFF bind to worker reply | OFF state and network | OFF entry late after losing both processes | State after both lost |
|---|---|---:|---:|---|---:|---|
| Nightzuku 15 | 2777 → 4265 | 2 | 397 | 0, returned | 48 | 1, none |
| Nightzuku 16 | 2753 → 4481 | 2 | 404 | 0, returned | 47 | 1, none |
| Shevery 15 | 2680 → 4249 | 53 | 470 | 0, returned | 39 | 1, none |
| Shevery 16 | 2782 → 4462 | 44 | 386 | 0, returned | 41 | 1, none |
| Next default 15 | 2661 → absent | 45 | no server | 1, none | — | — |
| Next default 16 | 2810 → absent | 32 | no server | 1, none | — | — |
| Original 15 / 16, [historical](../nonroot/RESULTS.md) | lost | 36 / 40 | no server | 1, none | — | — |

Both successful providers retained the same native parent. Pooled across these four single-loss samples, median OFF entry lateness 23 ms, maximum 53 ms. Bind-to-reply median 400.5 ms, maximum 470 ms. The alarm timing, process startup, command reply and subsequent sample are different milestones. The original OFF commands in the four successful cases completed from cold clients. The interrupted provider session did not rely on the original Go Airplane process. The second pair removed the identified native parent and child and requested background manager termination. No corresponding processes appeared in the final process snapshots. This is a deliberately stronger failure than either an isolated child crash or manager UI loss. No claim about survival of every possible OEM subprocess follows.

## Default assistant

- The chooser on both versions offered the fixture, showed an explicit trust warning and selected the voice service. No shell role assignment in those two tests. Locked, noninteractive, forced idle ON and OFF reached the platform voice activity. Request-to-framework OFF events were 520 / 582 ms. Both regained a default network. PowerManager reported saver=false even though Battery Saver was requested. Only idle is proven for those samples.
- In separate tests the host simulated initial role choice with cmd role. The alarm turned ON while locked and noninteractive. A reboot erased the alarms. When the OS rebound the service it found the durable obligation about 34.94 / 27.81 seconds overdue. From revalidation to the OFF broadcast took 2,433 / 2,475 ms. The keyguard was engaged but screens were interactive after boot. No PIN was configured. Both mobile registration states returned to 0/0. **Neither final post-boot sample had a default network.** This establishes automatic recovery of the setting and emulator service registration, not usable data after reboot. A powered-off phone cannot meet an elapsed deadline.
- The role fixture recognizes only one fixed obligation across one boot boundary within three minutes of its deadline. It never resurrects ON. It deliberately omits intervening schedule and user edits. A real implementation must hand this entry to the existing scheduler. [Phase 10.1](../nonroot/RESULTS.md) covers role withdrawal, process death, controlled late service readiness, Smart Resume via stock Shizuku on Android 15, and the existing Kotlin engine under simulated authority loss. That Smart Resume test is not evidence of full integration with any new backend.

## Failure inside the OFF window

The last job put the manager in the background, requested a trim and background kill and then terminated the server approximately 800 ms before OFF. The named manager was absent or exiting in the immediate snapshots while the shell parent and child remained. A trim signal tests a lifecycle path, not genuine low-memory killing. The 2.5-second client attach allowance elapsed without a server. All four original OFF samples were still ON with registration 3/3 and no default network. All four subsequently restored 0/0 and a default network without host restart, authorization or recovery requests. Each dispatched exactly one successful OFF through UID 2000 after the provider returned. Only Shevery 36 reported Battery Saver active in this set.

| Trace | Original OFF entry lateness | Successful OFF worker reply after original deadline | Provider PSS in KiB, manager + server + native parent |
|---|---:|---:|---:|
| [Night 35](evidence/edge-night-35.txt) | 46 ms | 16,771 ms | 24,427 + 62,383 + 630 |
| [Night 36](evidence/edge-night-36.txt) | 89 ms | 16,880 ms | 28,236 + 56,562 + 843 |
| [Shevery 35](evidence/edge-shevery-35.txt) | 40 ms | 16,748 ms | 28,855 + 49,724 + 621 |
| [Shevery 36](evidence/edge-shevery-36.txt) | 73 ms | 16,811 ms | 26,145 + 54,539 + 654 |

Median reply lateness 16,791 ms, worst 16,880 ms. **The delay is fixture-specific.** It includes a single conditional retry scheduled 13 seconds after a failed evaluation finished, not a measurement of the exact server restart time or a production promise. The first command never dispatched. No retry for ON or recursive rearming. Production uses its own protected alarms, registration and bounded retry policy. The lab exact wakeup is confined to the fixture. Do not transplant the test alarm or 13-second delay.

## Resource limits

Initial server-only PSS snapshots (KiB) and change in server user+system CPU ticks across roughly 4–5 seconds. See [machine checks](evidence/verified.txt).

| Server | Android 15 | Android 16 |
|---|---|---|
| Original, historical | 60,483 → 60,377 (+0) | 54,376 → 54,259 (+1) |
| Next | 66,886 → 66,882 (+1) | 55,771 → 49,902 (+4) |
| Night | 65,375 → 63,265 (+0) | 56,225 → 53,875 (+1) |
| Shevery | 65,341 → 64,838 (+0) | 59,382 → 54,677 (+1) |

In the separate late-loss samples, the parent was under 1 MiB PSS in every case. Sequential snapshots of the three provider processes sum to 77–86 MiB. The manager can later leave memory. The chooser assistant app alone went from 4,232 to 19,031 KiB on 35 and 5,190 to 13,118 on 36. These include different shared pages and exclude transient worker processes, Settings and system services. The final app may cost more, particularly if a system-bound service loads Flutter. Do not equate PSS with private memory or energy. No electrical or hardware wakeup measurements, no comparative CPU sample for the assistant, no steady-state process or LMK rates. No additional resident switching process in the scheduling client for the broker tests. Quick server samples cannot price optional manager workers, health timers or OEM restrictions.

## Interpretation

Host times are elapsed seconds since script start. App times are elapsed milliseconds since boot. Compare only within the same clock and boot. Broken-pipe diagnostics come from truncating dumpsys with head/grep. The verifier requires the actual registration fields and network indicator. Traces include cold PID changes, authority and dispatch. The app sometimes did not see a matching event during its brief listener window. A worker reply alone is not proof of a modem transition. Read both the independent samples and application logs. Registration 3 denotes power off and 0 denotes in service on this emulator. A default network does not prove Internet access. Neither emulator registration nor setting confirmation proves physical RF behavior.

The faults were deliberately induced. No natural outage rate, comparative survival probability or confidence interval can be inferred. A Java crash confined to the child is a narrower event than reboot, administrative stop or a group kill. A shell parent provides no independent failure domain for those. Short tests leave vendor behavior, real memory pressure, trusted wireless reconnect, physical radio return and natural Doze unresolved. No long sessions were run.
