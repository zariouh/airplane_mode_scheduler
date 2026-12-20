# Decision matrix

T = observed here, H = historical Go Airplane result, S = source or platform contract, I = inference, ? = unresolved. Each scored event is a short emulator observation. No score estimates field frequency. [Source index with maintenance, release links and licenses](PROJECTS.md) · [Measurements](RESULTS.md) · [Mechanisms](REVIEW.md).

## Availability and restoration

“Offline” means a running backend can execute without Wi-Fi, wireless debugging or Internet. ADB launch and ADB restart are separate. “Cold” means the scheduling app can be absent before delivery. User stops and denial always override automation. Ranking is for a Go Airplane experiment.

| Candidate | ON and scheduled OFF | Cold / background | Recovery after unexpected server loss | All authority processes gone / reboot | Offline | Fit |
|---|---|---|---|---|---|---|
| Root baseline | Existing engine, bounded verified operation | Native alarm entries | New root session if manager remains available | Root manager and boot reconciliation required | Yes with root | Retain for existing users |
| 1 Nightzuku | T locked, both edges | T cold | T native parent rebuilt server on both OS versions | T parent+child lost, failed OFF. Boot needs new authority S | T | Preferred tagged pilot build |
| 2 Shevery | T locked, both edges | T cold | T same recovery result | T same joint loss. Conditional relaunch S | T | Equivalent functional result, pre-release |
| 3 Selected assistant | T locked, forced idle | H service race can be bridged | System rebind S/H | T automatic overdue OFF after reboot, data unresolved | T | Best independent route if genuinely a user-selected assistant |
| 4 Next | T locked ON, default server loss stranded ON | T cold | Optional manager watchdog and ADB launcher S | Depends on working debugging transport S | Live ON T, cold restart ? | Conditional specialist research |
| Porter | Compatible command plausible I | Client/stub cold start ? | FGS + ADB worker S | Conditional Wi-Fi/TCP and permissions | Live likely I | Maintained minimal candidate, test if requested |
| Shizuku+ | Shared worker plausible I, reject convenience result | ? | Watchdog, ADB recovery, workers S | Reauthorization/transport dependent | Live likely I | Extra surface without proven advantage |
| Original | H both edges | H cold | H no server after loss, manager-only stop sometimes left server | H loss. Trusted network restart conditional S | H | Reference, unsupported for guaranteed OFF |
| thedjchi | Similar interface S | ? | Manager, worker, ADB S | Conditional launch | Live likely I | No distinct restoration improvement found |
| Direct LADB / wireless | Shell can switch S | Client reconnection ? | Needs usable ADB endpoint | Reconnect, policy and keys | Unreliable | Self-disconnection risk |
| Purpose-built shell pair | Feasible by analogy I | Possible I | Could match native parent | No extra bootstrap right | Likely I | Duplicate engineering |
| Dhizuku / Device Owner | No general bidirectional switch S | Policy-specific | Admin rights only | Policy can persist | Policy only | Fleet restrictions insufficient |
| Brevent | No verified third-party contract | ? | ? | Needs bootstrap in ADB mode | ? | Do not depend on private endpoints |
| WSS / ordinary SDK | H raw value only / denied | Irrelevant | None | Persisted flag misleading | No authority | Reject |
| UI accessibility / OEM routines | UI conditional or vendor-specific | Locked operation unreliable | UI / OEM specific | No portable contract | Varies | No defensible cross-device guarantee |
| USB host | Shell possible S | Independent of app | Requires host continuity | Reconnect subject to debugging policy | Yes via cable | Bench only |

## Cost, security and distribution

Android 15 and 16 evidence applies only to T/H rows. Minimum APK SDK is a packaging floor, not a guarantee of an available connectivity command. The existing app floor is API 24. Ordinary wireless pairing generally starts at API 30. Android versions before 9 and OEM builds require explicit capability checks. No cross-manufacturer certification. Stock client requires a compatible provider for its API_V23 permission and Binder. APK compatibility shims can occupy the original package name.

| Choice | Initial setup / PC / extra packages | Resident and scheduled work | Security and distribution | Complexity and maintenance |
|---|---|---|---|---|
| Root | Existing consent | Existing libsu and scheduler | High authority already selected | No new dependency |
| Nightzuku | Advanced, manager + stub tested, phone pairing possible, SDK 25 | Shell server + small sleeping parent, manager may exit. Optional heartbeat and recovery | Broad shell, additional features, validate both certificates and native grant. Apache-2.0 | Medium, active tagged build |
| Shevery | Advanced, manager + bundled stub, SDK 24 | Same parent class, optional periodic health work and restart | Broad shell, legacy permission path, Apache-2.0 | Medium, active pre-release |
| Assistant | Default Apps selection, one APK possible, no PC | System-bound service, transient Settings activity. No app polling or new persistent notification in lab | Sensitive exclusive trust, genuine role and disclosure required. Check Play policy | High product burden, framework and OEM variance |
| Next | Advanced, SDK 24, manager. Pairing or PC | Shell + optional FGS, heartbeat, worker and alarms | Debugging exposure if additional transports enabled. Apache-2.0 | Medium client, high setup variance, active |
| Porter | Advanced, SDK 24, manager + compatibility app | Shell, optional FGS and startup worker | Scope remains shell, Apache-2.0 | Medium, active, RC-tagged |
| Shizuku+ | Advanced, SDK 24, Drop-In or manager and hub | Shell, optional FGS, alarms, temporary locks, periodic worker | Broad extra APIs, Apache-2.0 | Higher review cost, active pre-release |
| Original / thedjchi | Advanced, SDK 24, one provider, phone or PC | Live broker. Fork adds watchdog FGS and worker | Same ID, different signers, Apache-2.0 | Medium, older release snapshots |
| LADB / own broker | Pair and manage keys or use PC | ADB connection or resident broker | Broad debugging authority. LADB license restricts Play redistribution | High |
| Admin / Dhizuku | Provision managed device, often PC, delegate app | Admin app and optional bridge | Broad device control, Dhizuku GPL-3.0 | High and insufficient |
| Brevent | Extra package and debugging setup | Separate service, cost unknown | Unverified external API and license for reuse | High uncertainty |
| Helpers / accessibility / host | More apps, sensitive access or permanent hardware | UI services, optional monitors, workers or host | Store disclosure, UI access and debugging trust | High, device-specific |
| WSS | ADB authorization | No resident broker | Broad settings grant, wrong operation | Low but unsafe |

No measured CPU, PSS, wakeup or wake-lock value should be inferred for untested rows. See the resource table for measured rows. Foreground watchdogs require platform notifications when active. A shell daemon can lack an ordinary FGS notification yet still consume resources. Debugging indicators and manager channels vary. Do not suppress system disclosures.
