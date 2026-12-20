# Non-root options for Go Airplane

**Evidence key** • **T** tested on disposable Android 15 and 16 Google APIs images • **S** source or documentation • **I** engineering inference • **?** unverified or vendor-dependent. A test validates only the sampled configurations. See [measurements](RESULTS.md) and [source notes](SOURCES.md).

## What authority would the user have to grant?

The table concerns the minimum supported setup for the particular method. No consumer method establishes irrevocable authority. “No” under ON or OFF means no independent system switch via that mechanism. A reminder can still be useful.

| Method | ON | OFF | Root | Computer / extra app | Setup, grant and reboot |
|---|---|---|---|---|---|
| Ordinary SDK, reflection, app UID native code or local cmd | No | No | No | Neither | No grant for third-party switching. A direct app command failed on both. T/S |
| ADB grant of WRITE_SECURE_SETTINGS (WSS), WRITE_SETTINGS, app-ops | Flag only with WSS | Flag only with WSS | No | ADB host or paired client | WSS may persist across restarts and same-signed updates until revoked/reset. It cannot confer network authority. Signature grant attempts refused. T/S |
| Shizuku in ADB mode, short UserService | Yes | Yes | No | Shizuku, no PC with supported wireless pairing 11+, PC normally needed on older Android | Medium/high. Start server, allow app. Consent can persist. Server dies on reboot. Conditional 13+ restart has extra prerequisites. T/S |
| Shizuku Binder wrapper | Likely | Likely | No | Same | Same underlying authority, would also need a compatible transaction/API implementation. I |
| Dedicated USB ADB host | Yes | Yes | No | Computer or another USB host, host automation | High. Paired key and physical connection, host must remain available. Can reconnect after reboot subject to device debugging policy. S/I |
| Direct wireless ADB, embedded or LADB-style | Conditional | Conditional | No | Paired client in app or external host/app | High. Pairing can persist, live connections and port cannot be assumed after restart or reboot. S/I |
| Own ADB-started shell companion or independent OFF timer | Conditional | Conditional | No | ADB startup, own broker | High. Same-boot lifetime. Restart needs authority again. No safe indefinite grant. I |
| Default assistant with VoiceInteractionSession | Yes | Yes | No | No PC for user selection, no extra app if built in | Exclusive assistant choice, system binds the service. Role retained at reboot in both tests. Host assigned the role in the lab. T/S |
| External assistant, OEM mode/routine, automation app | Vendor-dependent | Vendor-dependent | Varies | System feature or additional app | Must separately configure and maintain the feature. No general authorized contract to delegate an exact session and cancel it. S/I |
| Accessibility driving Quick Settings | Conditional | Conditional | No | Normally neither | High-trust accessibility access, availability can persist but initialization, restricted settings and OEM policies vary. I |
| Go Airplane tile, notification or airplane settings shortcut | User | User | No | Neither | Simple. Notification permission for alerts. User acts each time. S |
| Enterprise Device Owner or eligible administrator | No generic ON | Can disallow airplane mode | No | Provisioning, management software | Very high. Device-wide managed policy generally survives reboot. Does not yield symmetric control. S |
| OEM integration / platform-signed system app | Possible | Possible | No | Manufacturer agreement, system component | Very high for developer. System capabilities can persist under vendor control. A regular APK cannot obtain this by sideloading. S/I |
| Rooted Shizuku, Sui, libsu | Yes | Yes | **Yes** | Root manager and optional companion | Out of scope as non-root solutions. Current root grant persistence depends on manager and setup. S |

## Can it finish an unattended session?

“Cold” means loss of the ordinary application process, with the package still enabled. It excludes explicit user stop. “Offline” means the actuation itself does not depend on Wi-Fi or an Internet service. System authority, OS delivery and downstream radio recovery are separate requirements.

| Method | Locked / screen off | Cold | Offline | Can ON undermine OFF? | OFF risk | Incremental resources, implementation, audience and disposition |
|---|---|---|---|---|---|---|
| Ordinary SDK / local cmd | No / no | No switch | Local | No authority | Cannot restore | Low, low. Reject for automation |
| WSS or similar | Flag / flag | Grant often persists | Yes | Yes, inconsistent flag and radio state | Cannot reliably restore | Low, low. Reject even as fallback |
| Shizuku UserService | Yes with authority / yes | Yes in trials | Yes once up | Disabling Wi-Fi can remove restart route | Server, grant or reboot loss can strand user | Resident external server, transient worker. Medium/high. Expert research only |
| Shizuku wrapper | Expected / expected | Conditional | Yes once up | Same | Same | Same broker, potentially cheaper calls, higher platform coupling. No preferred use |
| USB host | Conditional / conditional | Host independent | Yes over USB | Usually independent of Wi-Fi | Cable, host or debugging loss | Always connected external system, high. Lab only |
| Direct wireless ADB | Conditional / conditional | Must reconnect | No reliable Wi-Fi-free path | **Yes**, Wi-Fi may stop debugging | OFF transport may disappear immediately | Debug transport and keys, high. Reject |
| Bespoke shell broker / timer | Expected / expected | While alive | Yes once up | Same bootstrap issue as Shizuku | Unreliable after kill/reboot, stale timer can violate ownership | Persistent process and privileged IPC, very high. Reject |
| Voice assistant | Yes for ON / yes for matched cycles | Role can rebind, readiness race | Yes | No network dependency | Role loss or late rebind | Resident assistant, temporary Settings activity. High product cost. Research only |
| Vendor / external tools | ? / ? | Vendor-dependent | Varies | Network-backed assistants can fail | Competing schedules or stale state | Varies, high to support. No shared general-purpose backend |
| Accessibility | Unreliable / unreliable | OS may rebind | Yes | UI state, lock and OEM differences | No guaranteed UI path at OFF | Resident service, screen/input overhead, fragile, high. Reject |
| Assisted shortcut | Requires user / no | Notifications can enter cold | Yes | No network dependency | Manual only | Low, low/medium. Best broad consumer option **with explicit assistance** |
| Enterprise policy | Policy / policy | Conditional | Locally enforced policy yes | Remote policy changes may be unreachable | Restriction can force OFF but prevents voluntary ON | Management stack, high. Separate fleet use only |
| OEM system integration | Vendor-dependent | Vendor-dependent | Typically yes | Depends on vendor | Requires a vendor guarantee | Contract-specific, very high. Separate opportunity |
| Existing root | Supported while authorized | Existing native entry | Yes | Does not depend on wireless debugging | Root can still be revoked | Existing costs and checks. Keep unchanged |

## What lasts?

- Ordinary process death, task removal, an OEM kill, explicit force-stop and reboot are different. No proposed method should work around a user stop. Android 15 cancels the stopped package's pending intents. A stopped companion's Linux server may have a different lifetime. Do not use its continued presence to override withdrawal of consent.
- A same-package, same-signer update normally retains app storage and many grants. A role can be lost if component names, eligibility or user selection change. Binder handles, processes, jobs and in-flight work must be revalidated on replacement. Neither Shizuku nor assistant upgrades were experimentally verified here. Reinstall, OS updates, auto-reset, work profile boundaries, debugging-key expiry and OEM permissions require separate checks.
- Alarm registrations do not survive reboot. Persist ownership, effective end, pending operation and counters before ON. Rebuild eligible work at boot and unlock. Do not revive a stale Smart Resume request or infer that an old elapsed deadline belongs to this boot. An ordinary boot receiver cannot create shell authority.
- **No ordinary one-time grant** was found for silent, bidirectional stock switching. The closest durable phone-only mechanism is an exclusive system role with much broader responsibilities. A granted setting-write permission, remembered ADB key and running privileged service are three different things.
