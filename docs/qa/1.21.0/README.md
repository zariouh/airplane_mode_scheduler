# Scheduled Wi-Fi · experimental 1.21.0

[Light comparison](comparison-light.png) · [Dark comparison](comparison-dark.png) · [Six appearances](editor.png) · [Width and text scaling](accessibility.png)

The comparisons show 1.20.0 on the left. Flutter widget captures use the same editor, bundled fonts and example schedules. The narrow examples include 320 dp at 165% scaling. Regenerate using `flutter test tool/consolidation_qa_test.dart` and the VISUAL_QA_DIR environment variable.

## What ran

[Provider probe and test code](https://github.com/zariouh/airplane_mode_scheduler/tree/c30aac6/tool/switching) · [Android 15 and 16 results](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/51783770919)

| Method | Android 15 and Android 16 emulator evidence | Product decision |
|---|---|---|
| Root shell | After the non-root tests, restarted disposable adbd as UID 0. Both switch directions confirmed with cmd wifi status. | Experimental. The app uses a separate, short-lived libsu shell. Physical root managers still need testing. |
| Nightzuku | Authorized UID 2000 UserService enabled and disabled Wi-Fi while airplane mode was on. WifiManager independently returned 3 (enabled) and 1 (disabled). Scheduled airplane mode OFF succeeded with Wi-Fi off after server termination and recovery. | Experimental with the existing trusted manager and stub. |
| Digital assistant | Android rejected setWifiEnabled even with CHANGE_WIFI_STATE in the disposable probe. No Wi-Fi voice control activity resolved. | Default only. Saved explicit choices remain editable back to Default. No automatic provider change. |

Neither emulator used root to assist the non-root tests. Production requests only ordinary Wi-Fi state access for this feature. There are no scans or network identifiers. Wi-Fi switch state cannot establish association or Internet access.

Both root probes started with Wi-Fi on. The first airplane mode ON disabled Wi-Fi. Enabling Wi-Fi while in airplane mode left it on through OFF and the next ON. Explicitly disabling it then left it off at OFF. This is consistent with [Android 15](https://android.googlesource.com/platform/packages/modules/Wifi/+/refs/heads/android15-release/service/java/com/android/server/wifi/WifiSettingsStore.java) and [Android 16](https://android.googlesource.com/platform/packages/modules/Wifi/+/refs/heads/android16-release/service/java/com/android/server/wifi/WifiSettingsStore.java). The app never edits Android's remembered radio preferences.

## Boundaries

- Default means no command. Existing schedules migrate to Default twice. New choices apply to future sessions. Wi-Fi-only changes preserve occurrence revisions.
- Sessions freeze their initiating choices at confirmed activation. Quick sessions supply defaults. Touching or overlapping schedules keep the first pair. A 22:00–06:00 session overlapped by 05:00–08:00 ends at 08:00. Conflicting simultaneous starts fall back independently to Default for each disputed value. The editor warning uses weekly times. The scheduler uses actual starts after exceptions.
- A confirmed return to Active reapplies the start choice. A pause does not apply the end choice. Manual takeover abandons both. The final event waits for confirmed airplane mode OFF and release of restoration ownership. A missed ending over two minutes old is discarded. Unfinished writes are never replayed on restart.
- One bounded check after Android settles, a second sample for unstable states, at most one write and a separate verification. No periodic enforcement. An explicit action can briefly interrupt a connection. Very late delivery, a frozen or killed process, missing authority, device policy or a slow radio can leave Wi-Fi unchanged. Start writes are suppressed within five seconds of the protected end. Airplane mode has priority.
- The nine pairs, initial states and remembered outcomes are deterministic tests. The release workflow adds a locked Nightzuku schedule with a manual Wi-Fi change, external pause and return, and final OFF. The host simulates user changes. Test the signed build on a supervised handset before relying on any explicit choice. Check both switch positions and real connectivity independently.
