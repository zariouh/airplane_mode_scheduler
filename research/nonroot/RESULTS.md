# Experimental record

All switches below are from isolated applications on disposable x86_64 Google APIs Android 15 (35) and 16 (36) images. These were userdebug images with shell UID 2000, SELinux enforcing, no adb root, no su and no production signing keys. This is evidence of non-root execution on these images, not certification of locked retail hardware. The app logs give the caller and process IDs. The shell-side UserService checks its own UID before the fixed command. The separate assistant package has no Shizuku dependency, WSS, network or audio permission.

The host installed disposable APKs, granted alarm access, configured the emulator, bootstrapped Shizuku over emulator ADB, automated consent, simulated assistant selection, operated the screen and Android Settings, injected failures and read diagnostics. The host never ran an airplane-mode switching command. Real AlarmManager broadcasts triggered the application requests. The probes have no production schedule database or root adapter. The host starts the fixtures and explicitly asks for late recovery in some trials. No claim of self-repair from an unsolicited background event follows from that.

## Evidence and interpretation

| Trial | Revision and GitHub Actions | Android 15 | Android 16 |
|---|---|---|---|
| Permissions, Shizuku, loss, reboot | [03d846d](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50644903341) | [Raw](evidence/trial-35.txt) | [Raw](evidence/trial-36.txt) |
| Default assistant, role loss, reboot | [a5a908e](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50645352090) | [Raw](evidence/voice-35.txt) | [Raw](evidence/voice-36.txt) |
| Shizuku with swipe lock, Settings interruption and grant guard | [5cf54df](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50645843437) | [Raw](evidence/lock-35.txt) | [Raw](evidence/lock-36.txt) |
| Assistant cold race | [dc8f485](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50645891237) | [Raw](evidence/voice-swipe-35.txt) | [Raw](evidence/voice-swipe-36.txt) |
| Assistant limited OFF handoff | [a965007](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50646236478) | [Raw](evidence/voice-ready-35.txt) | [Raw](evidence/voice-ready-36.txt) |
| 1.17.0 scheduler with simulated authority loss | [Kotlin scenario](Loss.kt) and [results](evidence/engine.txt) | JVM only | JVM only |

GitHub success means the experiment ran. Some of the most important negative results are in successful jobs. The original label “locked” in the first two workflows means the script pressed Sleep. Those traces actually reported **interactive=false, locked=false**. Only the later swipe runs constitute keyguard evidence. The Shizuku follow-up Android 16 dependency download initially hit HTTP 429 before emulator testing.

### Evidence levels

1. A setting read is a stored value. Even the connectivity shell query reads it. A successful operation exit with a matching value is stronger, but cannot establish network recovery.
2. Look for an actual connectivity-service command under the correct identity or a verified Settings voice task, then a matching setting. Look separately for a system event. The assistant received the expected framework broadcasts in the matched runs. The short Shizuku app receiver did **not** observe them within its 850 ms observation window. Its result alone cannot distinguish delayed delivery from a missing event. The focused run also sampled system broadcast history, which does not attribute a specific write.
3. Independent host snapshots of telephony registration and the default network provide downstream evidence. In these AVDs voice/data registration state 0 means in service, 1 out of service and 3 power off. “none” is no default network. Broken pipe text comes from limiting dumpsys output using grep or head. Use only rows with the corresponding fields present. The snapshot fields are sequential, not atomic. Wi-Fi was deliberately disabled after bootstrap to remove a transport confound. adbWifi is the wireless debugging flag. Emulator ADB remained available to the host.
4. No measurements establish physical RF state, actual Internet access, successful calls, per-SIM behavior or battery energy. Airplane mode can legitimately leave Wi-Fi or Bluetooth on. Do not make a network request or require cellular service as the success predicate for a production switch.

### Grant tests

| App-side operation | 35 | 36 |
|---|---|---|
| Direct app UID cmd connectivity airplane-mode enable | Exit 255 | Exit 255 |
| Ordinary global write and airplane broadcast | Both denied | Both denied |
| ADB grant NETWORK_SETTINGS / NETWORK_AIRPLANE_MODE | Both refused | Both refused |
| ADB grant WRITE_SECURE_SETTINGS | Accepted | Accepted |
| App writes global ON with WSS | Value 1, protected broadcast denied | Value 1, protected broadcast denied |
| Independent observation while value 1 | Wi-Fi enabled, voice/data 0/0, default 100 | Wi-Fi enabled, voice/data 0/0, default 100 |

After the controlled mismatch the same app cleared the flag, then the host revoked WSS before the Shizuku trial. Do not use this technique on a real phone. A spurious flag could also fool a scheduler into dropping an OFF obligation or trigger a change on the next boot.

### Matched observations

Each platform and backend completed two scheduled ON/OFF pairs, one ordinary and one with forced idle at ON. Idle was released before OFF. In all eight pairs the downstream observations were 3/3 with no default network after ON and 0/0 with a default network after OFF. These small, deliberately fast samples establish feasibility only.

| Measurement in ms | 35 median / max | 36 median / max | Samples per API |
|---|---:|---:|---:|
| Shizuku alarm deadline to app entry | 54.5 / 129 | 49 / 384 | 4 |
| Shizuku bind request to worker reply | 459.5 / 1,276 | 562 / 1,538 | 4 |
| Assistant request to matching event | 539.5 / 975 | 626.5 / 926 | 4 |

These are **different intervals**. Binder acquisition, the package UID check, command execution, callback dispatch, modem registration and downstream sampling are not interchangeable. See [samples](evidence/summary.txt). No paired physical energy ranking follows.

- Shizuku had no app PID at either edge in the matched trials. Different fresh PIDs executed ON and OFF. In forced idle the app reported idle=true on both. Only 36 also reported saver=true in that first test. The app checked the manager identity and issued a bounded connectivity command in a non-daemon UserService. No resident Go Airplane process was needed.
- Killing the server left the OFF entry **36 ms late on 35 and 40 ms late on 36**, but with no worker, airplane mode 1, registration 3/3 and no default network. After explicit server restart and a recovery call, both got an OFF command reply and value 0. Neither immediate sample was back in service on both paths. The next pre-cycle samples showed 0/0 and a default network. A delayed connection is different from a failed switch.
- Force-stopping the **manager package** did not remove its separate shell server in these trials. OFF worked. This must never be used to defeat a user stop or treated as evidence that the broker cannot die.
- Android permission revocation and Shizuku manager authorization are distinct. On fresh processes after the host revoked the Android permission, the first probe observed grant=-1 while Shizuku still returned permission=0 and accepted OFF. That was a **test of inconsistent permission layers**, not a reliable restoration path. It did not simulate every in-manager revocation flow. The revised probe explicitly requires both grants before binding and again before dispatch. Do not rely on a stale positive, even for OFF.
- The first Shizuku reboot occurred after the permission experiment. With airplane mode on, no server returned and the value was still 1. A host restart then showed permission=-1 and recovery did not switch. This combines revoked access and reboot. It does not measure a clean persistent grant or the optional trusted Wi-Fi boot path.
- The assistant lost OFF on both images when the role was reassigned. Reassigning it to the fixture and explicitly requesting recovery restored 0/0 with a default network. After a later reboot the role survived and the service was ready. An explicit recovery request changed the value to 0 on both, but neither final sample verified a network. No boot rescheduling code was added to the prototype.

### Resource observations

| Component | 35 | 36 |
|---|---:|---:|
| Shizuku shell server PSS, two short idle snapshots | 60,483 → 60,377 KiB | 54,376 → 54,259 KiB |
| Same PID userspace + kernel ticks | 23 → 23 over 4.96 s | 18 → 19 over 4.33 s |
| Assistant application PSS after role assignment | 5,767 KiB | 6,014 KiB |
| Assistant application PSS after reboot and recovery | 14,770 KiB | 15,090 KiB |

The server alone used about 53–59 MiB PSS. A manager process, transient worker, target app and Android Settings can cost more. The numbers are not whole-system totals, and the assistant can displace an existing resident service. A server already running for other apps changes marginal cost. Sampling itself may perturb CPU. No persistent observer, polling, new app foreground service or app wake lock was used for switching. Existing Shizuku, debugging and assistant system components have their own lifetimes and indicators. The app scheduled two wakeup alarms per pair, plus one short eligibility alarm in the interruption fixture when triggered. Deliveries are visible in logs. Hardware wakeups, system wake-lock durations, steady-state drain and overnight reliability were not measured.

## What the follow-ups actually established

### On-device interruption and lock

The focused shell fixture enables a swipe lock without a credential. It checks noninteractivity and keyguard on arrival and again before dispatch. It registers a one-shot Android content job after ON. The host taps the stock Android settings row as the user, without performing a privileged write. A confirmed OFF starts a **six-second accelerated wait** and offers one evaluation. The first ON and scheduled OFF deadlines are 8.5 and 44 seconds after arming. This intentionally tiny session has no real five-minute budget. It is an isolated transport/observation experiment, not a production Smart Resume run. It does not implement adaptive service lifetimes, three-attempt accounting, full ownership recovery, a real protected alarm-clock pair or the production minimum-wait alarm. Those remain in Go Airplane.

- **35** — The process was absent before ON. The cold alarm saw locked=true and interactive=false. The immediate UI snapshot was early and still showed 1. A new PID then received the content delivery with value 0. The elapsed minimum deadline was 81,718 ms and the evaluation logged 81,750 ms. Its internal entry lateness was 9 ms before the diagnostic reads. Worker UID 2000 returned success. The independent original OFF deadline remained 97,665 ms, with 40 ms internal entry lateness and an OFF reply in 403 ms from bind. Final registration was 0/0 with a default network. A separate ON ran with saver=true and the local grant guard then refused OFF after revocation. The last manual tap was sampled too early to confirm a successful escape.
- **36 initial** — The cold alarm was 4,721 ms late and locked. The host sampled too early and exited while the bind was completing. There was no matching worker result. A [later setup attempt](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50646634774) could not locate the consent dialog and made no switch ([trace](evidence/lock-setup-36.txt)). Neither counts as a pass.
- **36 final setup** — The [last focused workflow](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50646981176) at 6972249 moved consent before the keyguard setup. The ADB starter reported PID 2543, but the subsequent process check failed before authorization or arming ([final trace](evidence/lock-final-36.txt)). The trace cannot distinguish a process exit from a process lookup or startup race. The complete Shizuku swipe-lock and interruption sequence remains unverified on Android 16. The independent successful screen-off pairs above do not cover this case.
- The original 1.17.0 [Android regression run](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50639195332) is historical evidence for Android content detection, observer fallback/expiry, external resumption, upgrade and settings. It is not an integrated test of either non-root backend. An Android content job and readiness checks do not establish several hours of uninterrupted observation.

### Assistant lifetime and cold start

Both original swipe tests turned ON under keyguard but failed to turn OFF after deliberate process death. The fresh alarm receiver ran **4 ms on 35 and 12 ms on 36** before the voice service reported ready. The naive prototype dropped the OFF request. The selected role itself was still present. This was a lifecycle bug, distinct from loss of authorization.

The lab change remembers only an owed OFF for the same armed ID in the current process, for up to 2.5 seconds, and drains it once on readiness after a fresh ON check. No delayed ON is queued. In the first follow-up the Android 15 probe had a receiver cleanup crash on role initialization and never armed. Android 16 rebound before OFF and restored normally, so it did not exercise the waiting path. See the original traces above.

We corrected receiver lifecycle ownership and [tested controlled ordering](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50646634666) by deliberately delaying application readiness across OFF after real process death. [35](evidence/voice-controlled-35.txt) and [36](evidence/voice-controlled-36.txt) both entered the pending path. They reissued the same request for evaluation 303 and 296 ms later, respectively. The framework OFF events followed and both final samples showed 0/0 with a default network. This is a controlled readiness test with real Android switching. It does not repair a revoked role. In Go Airplane only the scheduler could revalidate such a request, including ownership and any intervening extension, handover or user action.

### Real engine, simulated authority

[Loss.kt](Loss.kt) links the unmodified 1.17.0 release Kotlin engine to its existing FakePort. No app or radio runs here. It verifies that restoration is armed before ON, then recreates the engine on each controlled entry. With OFF continuously rejected, the initial call plus the 1, 5 and 15 minute retry delays yield four port calls total at offsets 0, 60, 360 and 1,260 seconds. These are offsets under the simulated clock, not real waits or claims of four dispatched shell commands. Authority returning at +15 or +200 seconds was used on the next eligible retry. Returning at +1,300 seconds did not cause a fifth call. Ownership remained. Modeling the explicit successful authorization reset, followed by reconciliation and the settling read, cleared ownership after OFF. All 51 existing planner and engine tests passed. No code here is a reason to reset counters automatically on ordinary reconnect.

### Limits of the conditions tested

- Battery Saver was requested in several scripts. Count it only when the entry reported saver=true. Confirmed examples include 36 Shizuku forced-idle ON and 35 Shizuku swipe-lock ON. The assistant samples do not establish Battery Saver support. No forced-idle OFF guarantee, natural deep sleep, unattended overnight trial, long-term manufacturer behavior or physical wireless pairing was tested.
- The initial probe's “revoke” uses Android's permission manager, not Shizuku's own Applications page. Shizuku's explicit revocation implementation also changes its server records. That distinct interaction, app update and role selection on retail devices need separate verification.
- Switching authority returning does not itself launch an absent scheduler. The host's explicit recovery call demonstrates that a newly reachable actuator *can* be used, not a guaranteed automatic wakeup. There is no proven recovery from power loss before unlock, explicit force-stop, permission withdrawal or loss of all communication paths.
- Raw text is copied from the workflow artifacts with trailing whitespace normalized. Original artifacts can expire. Use the links and the recorded revisions for exact source provenance. Compilations and initial image downloads are separate from test times. The longest captured emulator session ended after about 323 seconds including a reboot. No long-duration testing was performed.
