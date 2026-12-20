# Audit trail

These are the upstream revision, release and package observations collected during this investigation. The inventory is a snapshot. GitHub release timestamps and prerelease flags describe distribution, not reliability. Repository license classifications are from GitHub metadata. Review individual modules and notices before reusing code. The experiment uses installed APKs and the existing Shizuku client.

## Project index

Each source link points at the selected release commit or at the default branch snapshot when no GitHub release was returned. The separate HEAD link records maintenance since that release. The first five GitHub releases were queried for each project. No GitHub release does not exclude third-party distribution.

### RikkaApps/Shizuku

[HEAD b844bc49](https://github.com/RikkaApps/Shizuku/tree/b844bc491f1790c72328e1a8e5b2349f8978f0ea) · 2025-06-18 · Apache-2.0
 · [v13.6.0](https://github.com/RikkaApps/Shizuku/releases/tag/v13.6.0) on 2025-05-25 · [source 2650830c](https://github.com/RikkaApps/Shizuku/tree/2650830c5b099ae0dd34fedf614d4f592ca05d65)

[BootCompleteReceiver.kt](https://github.com/RikkaApps/Shizuku/blob/2650830c5b099ae0dd34fedf614d4f592ca05d65/manager/src/main/java/moe/shizuku/manager/receiver/BootCompleteReceiver.kt) · [starter.cpp](https://github.com/RikkaApps/Shizuku/blob/2650830c5b099ae0dd34fedf614d4f592ca05d65/manager/src/main/jni/starter.cpp)

### rushiranpise/Shizuku-Next

[HEAD 111fa0f0](https://github.com/rushiranpise/Shizuku-Next/tree/111fa0f05ce5e58188095763c24fc4bc593cf5ea) · 2026-12-20 · Apache-2.0
 · [v14.0.47-next](https://github.com/rushiranpise/Shizuku-Next/releases/tag/v14.0.47-next) on 2026-12-20 · [source b945ac68](https://github.com/rushiranpise/Shizuku-Next/tree/b945ac6895f1b14ab4f7fffcaea6106d08f07764)

[AdbStarter.kt](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/manager/src/main/java/moe/shizuku/manager/adb/AdbStarter.kt) · [BootCompleteReceiver.kt](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/manager/src/main/java/moe/shizuku/manager/receiver/BootCompleteReceiver.kt) · [ShizukuReceiverStarter.kt](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/manager/src/main/java/moe/shizuku/manager/receiver/ShizukuReceiverStarter.kt) · [WatchdogAlarmReceiver.kt](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/manager/src/main/java/moe/shizuku/manager/receiver/WatchdogAlarmReceiver.kt) · [WatchdogService.kt](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/manager/src/main/java/moe/shizuku/manager/service/WatchdogService.kt) · [AdbStartRun.kt](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/manager/src/main/java/moe/shizuku/manager/start/AdbStartRun.kt) · [StartTransport.kt](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/manager/src/main/java/moe/shizuku/manager/start/StartTransport.kt) · [starter.cpp](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/manager/src/main/jni/starter.cpp) · [ServerWatchdog.java](https://github.com/rushiranpise/Shizuku-Next/blob/b945ac6895f1b14ab4f7fffcaea6106d08f07764/server/src/main/java/rikka/shizuku/server/ServerWatchdog.java)

### thejaustin/ShizukuPlus

[HEAD 9c94db8c](https://github.com/thejaustin/ShizukuPlus/tree/9c94db8c4a5a07d23f62ed6bf5baa1885931f9b8) · 2026-12-15 · Apache-2.0
 · [13.7.0.r3511](https://github.com/thejaustin/ShizukuPlus/releases/tag/13.7.0.r3511) on 2026-12-07 (pre-release) · [source 48c1001e](https://github.com/thejaustin/ShizukuPlus/tree/48c1001ec641801aee7c73ea4c164846943da2e2)

[AdbStarter.kt](https://github.com/thejaustin/ShizukuPlus/blob/48c1001ec641801aee7c73ea4c164846943da2e2/manager/src/main/java/af/shizuku/manager/adb/AdbStarter.kt) · [BootCompleteReceiver.kt](https://github.com/thejaustin/ShizukuPlus/blob/48c1001ec641801aee7c73ea4c164846943da2e2/manager/src/main/java/af/shizuku/manager/receiver/BootCompleteReceiver.kt) · [ShizukuReceiverStarter.kt](https://github.com/thejaustin/ShizukuPlus/blob/48c1001ec641801aee7c73ea4c164846943da2e2/manager/src/main/java/af/shizuku/manager/receiver/ShizukuReceiverStarter.kt) · [WatchdogAlarmReceiver.kt](https://github.com/thejaustin/ShizukuPlus/blob/48c1001ec641801aee7c73ea4c164846943da2e2/manager/src/main/java/af/shizuku/manager/receiver/WatchdogAlarmReceiver.kt) · [WatchdogService.kt](https://github.com/thejaustin/ShizukuPlus/blob/48c1001ec641801aee7c73ea4c164846943da2e2/manager/src/main/java/af/shizuku/manager/service/WatchdogService.kt) · [WatchdogWorker.kt](https://github.com/thejaustin/ShizukuPlus/blob/48c1001ec641801aee7c73ea4c164846943da2e2/manager/src/main/java/af/shizuku/manager/worker/WatchdogWorker.kt) · [starter.cpp](https://github.com/thejaustin/ShizukuPlus/blob/48c1001ec641801aee7c73ea4c164846943da2e2/manager/src/main/jni/starter.cpp) · [DeviceControlPlusImpl.kt](https://github.com/thejaustin/ShizukuPlus/blob/48c1001ec641801aee7c73ea4c164846943da2e2/server/src/main/java/rikka/shizuku/server/DeviceControlPlusImpl.kt)

### d4rken-org/porter

[HEAD a1ded29c](https://github.com/d4rken-org/porter/tree/a1ded29c392124848c88d9ba0b450603f567dbea) · 2026-12-19 · Apache-2.0
 · [v0.8.2-rc0](https://github.com/d4rken-org/porter/releases/tag/v0.8.2-rc0) on 2026-11-09 · [source 9d63aeb1](https://github.com/d4rken-org/porter/tree/9d63aeb1484f3ceaa801c3c588b141043257472c)

[AdbStarter.kt](https://github.com/d4rken-org/porter/blob/9d63aeb1484f3ceaa801c3c588b141043257472c/manager/src/main/java/eu/darken/porter/manager/adb/AdbStarter.kt) · [BootCompleteReceiver.kt](https://github.com/d4rken-org/porter/blob/9d63aeb1484f3ceaa801c3c588b141043257472c/manager/src/main/java/eu/darken/porter/manager/receiver/BootCompleteReceiver.kt) · [PorterReceiverStarter.kt](https://github.com/d4rken-org/porter/blob/9d63aeb1484f3ceaa801c3c588b141043257472c/manager/src/main/java/eu/darken/porter/manager/receiver/PorterReceiverStarter.kt) · [WatchdogService.kt](https://github.com/d4rken-org/porter/blob/9d63aeb1484f3ceaa801c3c588b141043257472c/manager/src/main/java/eu/darken/porter/manager/service/WatchdogService.kt) · [starter.cpp](https://github.com/d4rken-org/porter/blob/9d63aeb1484f3ceaa801c3c588b141043257472c/manager/src/main/jni/starter.cpp) · [ServerConstants.kt](https://github.com/d4rken-org/porter/blob/9d63aeb1484f3ceaa801c3c588b141043257472c/server/src/main/java/eu/darken/porter/privileged/ServerConstants.kt)

### kerneldroid/Nightzuku

[HEAD 6a912293](https://github.com/kerneldroid/Nightzuku/tree/6a91229304d99a78eefe0d38e9b171f02b35f124) · 2026-12-09 · Apache-2.0
 · [v13.7.1-r67-hotfix](https://github.com/kerneldroid/Nightzuku/releases/tag/v13.7.1-r67-hotfix) on 2026-12-09 · [source 6a912293](https://github.com/kerneldroid/Nightzuku/tree/6a91229304d99a78eefe0d38e9b171f02b35f124)

[NightDogClient.kt](https://github.com/kerneldroid/Nightzuku/blob/6a91229304d99a78eefe0d38e9b171f02b35f124/manager/src/main/java/moe/shizuku/manager/nightdog/NightDogClient.kt) · [BootCompleteReceiver.kt](https://github.com/kerneldroid/Nightzuku/blob/6a91229304d99a78eefe0d38e9b171f02b35f124/manager/src/main/java/moe/shizuku/manager/receiver/BootCompleteReceiver.kt) · [DirectBootStartService.kt](https://github.com/kerneldroid/Nightzuku/blob/6a91229304d99a78eefe0d38e9b171f02b35f124/manager/src/main/java/moe/shizuku/manager/service/DirectBootStartService.kt) · [NightDog.kt](https://github.com/kerneldroid/Nightzuku/blob/6a91229304d99a78eefe0d38e9b171f02b35f124/nightdog/src/main/java/rikka/shizuku/nightdog/NightDog.kt) · [main.rs](https://github.com/kerneldroid/Nightzuku/blob/6a91229304d99a78eefe0d38e9b171f02b35f124/rust/starter/src/main.rs) · [PermissionGrantCoordinator.kt](https://github.com/kerneldroid/Nightzuku/blob/6a91229304d99a78eefe0d38e9b171f02b35f124/server/src/main/java/rikka/shizuku/server/PermissionGrantCoordinator.kt) · [ServerConstants.kt](https://github.com/kerneldroid/Nightzuku/blob/6a91229304d99a78eefe0d38e9b171f02b35f124/server/src/main/java/rikka/shizuku/server/ServerConstants.kt)

### HmnDev-Tech/shevery

[HEAD 2efd2524](https://github.com/HmnDev-Tech/shevery/tree/2efd25243f9f4773dfb209868a7b52712bbda1c8) · 2026-12-19 · Apache-2.0
 · [15.0.r1168](https://github.com/HmnDev-Tech/shevery/releases/tag/15.0.r1168) on 2026-12-19 (pre-release) · [source 6b1802f9](https://github.com/HmnDev-Tech/shevery/tree/6b1802f962010d617d943407cfaff3ad4f8973bd)

[ErrorProtect.kt](https://github.com/HmnDev-Tech/shevery/blob/6b1802f962010d617d943407cfaff3ad4f8973bd/errorprotect/src/main/java/rikka/shizuku/errorprotect/ErrorProtect.kt) · [AdbStarter.kt](https://github.com/HmnDev-Tech/shevery/blob/6b1802f962010d617d943407cfaff3ad4f8973bd/manager/src/main/java/moe/shizuku/manager/adb/AdbStarter.kt) · [BootCompleteReceiver.kt](https://github.com/HmnDev-Tech/shevery/blob/6b1802f962010d617d943407cfaff3ad4f8973bd/manager/src/main/java/moe/shizuku/manager/receiver/BootCompleteReceiver.kt) · [ShizukuReceiverStarter.kt](https://github.com/HmnDev-Tech/shevery/blob/6b1802f962010d617d943407cfaff3ad4f8973bd/manager/src/main/java/moe/shizuku/manager/receiver/ShizukuReceiverStarter.kt) · [WatchdogManager.kt](https://github.com/HmnDev-Tech/shevery/blob/6b1802f962010d617d943407cfaff3ad4f8973bd/manager/src/main/java/moe/shizuku/manager/service/WatchdogManager.kt) · [main.rs](https://github.com/HmnDev-Tech/shevery/blob/6b1802f962010d617d943407cfaff3ad4f8973bd/native/starter/src/main.rs) · [ServerConstants.kt](https://github.com/HmnDev-Tech/shevery/blob/6b1802f962010d617d943407cfaff3ad4f8973bd/server/src/main/java/rikka/shizuku/server/ServerConstants.kt)

### thedjchi/Shizuku

[HEAD 15ade0e4](https://github.com/thedjchi/Shizuku/tree/15ade0e40042dc72f0e502d50b4cb16e3a19095e) · 2026-07-14 · Apache-2.0
 · [v13.7.0-thedjchi](https://github.com/thedjchi/Shizuku/releases/tag/v13.7.0-thedjchi) on 2026-07-02 · [source 608fcf0e](https://github.com/thedjchi/Shizuku/tree/608fcf0e49d9cffc53427189cf7e0d5b3a6a23e4)

[AdbStarter.kt](https://github.com/thedjchi/Shizuku/blob/608fcf0e49d9cffc53427189cf7e0d5b3a6a23e4/manager/src/main/java/moe/shizuku/manager/adb/AdbStarter.kt) · [BootCompleteReceiver.kt](https://github.com/thedjchi/Shizuku/blob/608fcf0e49d9cffc53427189cf7e0d5b3a6a23e4/manager/src/main/java/moe/shizuku/manager/receiver/BootCompleteReceiver.kt) · [ShizukuReceiverStarter.kt](https://github.com/thedjchi/Shizuku/blob/608fcf0e49d9cffc53427189cf7e0d5b3a6a23e4/manager/src/main/java/moe/shizuku/manager/receiver/ShizukuReceiverStarter.kt) · [WatchdogService.kt](https://github.com/thedjchi/Shizuku/blob/608fcf0e49d9cffc53427189cf7e0d5b3a6a23e4/manager/src/main/java/moe/shizuku/manager/service/WatchdogService.kt) · [starter.cpp](https://github.com/thedjchi/Shizuku/blob/608fcf0e49d9cffc53427189cf7e0d5b3a6a23e4/manager/src/main/jni/starter.cpp)

### iamr0s/Dhizuku

[HEAD 9dde1f24](https://github.com/iamr0s/Dhizuku/tree/9dde1f2410bd964fb592a05cedfe01f55511110c) · 2026-12-16 · GPL-3.0
 · [v2.13.1](https://github.com/iamr0s/Dhizuku/releases/tag/v2.13.1) on 2026-11-27 · [source aae5b6b5](https://github.com/iamr0s/Dhizuku/tree/aae5b6b560b978adf8b84e3131a387cae86c14e6)

[MyDhizukuService.kt](https://github.com/iamr0s/Dhizuku/blob/aae5b6b560b978adf8b84e3131a387cae86c14e6/app/src/main/java/com/rosan/dhizuku/server/MyDhizukuService.kt)

### tytydraco/LADB

[HEAD 60f48029](https://github.com/tytydraco/LADB/tree/60f48029cf9d8e0bc848ca41a7bd76694d4ab796) · 2026-07-26 · NOASSERTION
 · no listed release sampled

[ADB.kt](https://github.com/tytydraco/LADB/blob/60f48029cf9d8e0bc848ca41a7bd76694d4ab796/app/src/main/java/com/draco/ladb/utils/ADB.kt) · [DnsDiscover.kt](https://github.com/tytydraco/LADB/blob/60f48029cf9d8e0bc848ca41a7bd76694d4ab796/app/src/main/java/com/draco/ladb/utils/DnsDiscover.kt)

### chaoscreater/Shizuku

[HEAD c859be87](https://github.com/chaoscreater/Shizuku/tree/c859be8742844da2caf248678049dc9f8eb5770b) · 2026-08-11 · Apache-2.0
 · no listed release sampled

[AdbStarter.kt](https://github.com/chaoscreater/Shizuku/blob/c859be8742844da2caf248678049dc9f8eb5770b/manager/src/main/java/moe/shizuku/manager/adb/AdbStarter.kt) · [BootCompleteReceiver.kt](https://github.com/chaoscreater/Shizuku/blob/c859be8742844da2caf248678049dc9f8eb5770b/manager/src/main/java/moe/shizuku/manager/receiver/BootCompleteReceiver.kt) · [ShizukuReceiverStarter.kt](https://github.com/chaoscreater/Shizuku/blob/c859be8742844da2caf248678049dc9f8eb5770b/manager/src/main/java/moe/shizuku/manager/receiver/ShizukuReceiverStarter.kt) · [WatchdogService.kt](https://github.com/chaoscreater/Shizuku/blob/c859be8742844da2caf248678049dc9f8eb5770b/manager/src/main/java/moe/shizuku/manager/service/WatchdogService.kt) · [starter.cpp](https://github.com/chaoscreater/Shizuku/blob/c859be8742844da2caf248678049dc9f8eb5770b/manager/src/main/jni/starter.cpp)

### yangFenTuoZi/Shizuku

[HEAD 8df06de2](https://github.com/yangFenTuoZi/Shizuku/tree/8df06de2b95103a2ed1c84434aca5cb8c9f084a6) · 2025-10-02 · Apache-2.0
 · [v13.6.0-R4](https://github.com/yangFenTuoZi/Shizuku/releases/tag/v13.6.0-R4) on 2025-06-21 · [source b150a402](https://github.com/yangFenTuoZi/Shizuku/tree/b150a402b639edc6876efb1405fe88cc3784834b)

[AdbWirelessHelper.kt](https://github.com/yangFenTuoZi/Shizuku/blob/b150a402b639edc6876efb1405fe88cc3784834b/manager/src/main/java/moe/shizuku/manager/adb/AdbWirelessHelper.kt) · [BootCompleteReceiver.kt](https://github.com/yangFenTuoZi/Shizuku/blob/b150a402b639edc6876efb1405fe88cc3784834b/manager/src/main/java/moe/shizuku/manager/receiver/BootCompleteReceiver.kt) · [starter.cpp](https://github.com/yangFenTuoZi/Shizuku/blob/b150a402b639edc6876efb1405fe88cc3784834b/manager/src/main/jni/starter.cpp)

### niait/Cinnazuku

[HEAD ed3206bc](https://github.com/niait/Cinnazuku/tree/ed3206bc832c3f43801cc0f5ad8969c3fadfd5aa) · 2026-09-05 · Apache-2.0
 · [Beta](https://github.com/niait/Cinnazuku/releases/tag/Beta) on 2026-09-05 · [source bc98d548](https://github.com/niait/Cinnazuku/tree/bc98d54834e88568f08f7b8c31c9b6c0ee4506b8)

[BootCompleteReceiver.kt](https://github.com/niait/Cinnazuku/blob/bc98d54834e88568f08f7b8c31c9b6c0ee4506b8/manager/src/main/java/moe/shizuku/manager/receiver/BootCompleteReceiver.kt) · [starter.cpp](https://github.com/niait/Cinnazuku/blob/bc98d54834e88568f08f7b8c31c9b6c0ee4506b8/manager/src/main/jni/starter.cpp)

### sklndev/Service-Keeper

[HEAD 356b3d98](https://github.com/sklndev/Service-Keeper/tree/356b3d987a8b4ff1a6e7183fbb8313b0a653d105) · 2026-09-22 · GPL-3.0
 · [v1.0.5](https://github.com/sklndev/Service-Keeper/releases/tag/v1.0.5) on 2026-09-09 · [source 4b4cc4cf](https://github.com/sklndev/Service-Keeper/tree/4b4cc4cf8342c8c65febaca71aea56b51ea0ee06)

[KeeperForegroundService.kt](https://github.com/sklndev/Service-Keeper/blob/4b4cc4cf8342c8c65febaca71aea56b51ea0ee06/android/app/src/main/kotlin/com/shaunkleyn/service_keeper/KeeperForegroundService.kt) · [MonitorWorker.kt](https://github.com/sklndev/Service-Keeper/blob/4b4cc4cf8342c8c65febaca71aea56b51ea0ee06/android/app/src/main/kotlin/com/shaunkleyn/service_keeper/MonitorWorker.kt) · [ShizukuExecutor.kt](https://github.com/sklndev/Service-Keeper/blob/4b4cc4cf8342c8c65febaca71aea56b51ea0ee06/android/app/src/main/kotlin/com/shaunkleyn/service_keeper/ShizukuExecutor.kt)

### arusaha/pocket-flight

[HEAD 0937c9e6](https://github.com/arusaha/pocket-flight/tree/0937c9e6bedfc633115990f4e6a971421286879a) · 2026-10-17 · unclassified
 · [v1.5](https://github.com/arusaha/pocket-flight/releases/tag/v1.5) on 2026-10-17 · [source 0937c9e6](https://github.com/arusaha/pocket-flight/tree/0937c9e6bedfc633115990f4e6a971421286879a)

[FlightBridgeService.java](https://github.com/arusaha/pocket-flight/blob/0937c9e6bedfc633115990f4e6a971421286879a/app/src/main/java/dev/pocketflight/FlightBridgeService.java) · [PocketService.java](https://github.com/arusaha/pocket-flight/blob/0937c9e6bedfc633115990f4e6a971421286879a/app/src/main/java/dev/pocketflight/PocketService.java) · [ShizukuBridge.java](https://github.com/arusaha/pocket-flight/blob/0937c9e6bedfc633115990f4e6a971421286879a/app/src/main/java/dev/pocketflight/ShizukuBridge.java)

### Shroud15/ShizukuAutoStart

[HEAD 2a695475](https://github.com/Shroud15/ShizukuAutoStart/tree/2a6954755f7bb20675acfbaae266174683f3b71f) · 2026-12-13 · Apache-2.0
 · [v1.6.4](https://github.com/Shroud15/ShizukuAutoStart/releases/tag/v1.6.4) on 2026-12-13 · [source 2a695475](https://github.com/Shroud15/ShizukuAutoStart/tree/2a6954755f7bb20675acfbaae266174683f3b71f)

[RestartService.kt](https://github.com/Shroud15/ShizukuAutoStart/blob/2a6954755f7bb20675acfbaae266174683f3b71f/app/src/main/java/com/helper/shizukuautostart/RestartService.kt) · [ShizukuManagers.kt](https://github.com/Shroud15/ShizukuAutoStart/blob/2a6954755f7bb20675acfbaae266174683f3b71f/app/src/main/java/com/helper/shizukuautostart/ShizukuManagers.kt)

## Binary checks

[Package evidence](evidence/packages.txt) records actual asset URLs, hashes, APK certificate digests, package names, minimum SDK and available native libraries. APKs were inspected with Android Build Tools 35.0.0. The two stub APKs emitted a resource warning on a framework icon during badging. The package and SDK fields were readable. Use the byte hash for verification. For each release, download the indicated asset, check its SHA-256, run `apksigner verify --print-certs`, `aapt dump badging`, `aapt dump permissions` and list its ZIP entries. For Shevery extract assets/shevery-stub.apk from the verified package. Brevent's latest URL is mutable. The snapshot is 4.2.32.1. A matching signature across a vendor's variants does not establish that a build was reproducibly built from public source or that the vendor is trustworthy.

## Platform and external references

- [Phase 10.1 source index](../nonroot/SOURCES.md) links the Android 15 and 16 ConnectivityService checks, voice activities, Settings controls, Android Enterprise allowlist, Automate, Easer, role and distribution rules. [Airplane mode voice action](https://developer.android.com/reference/android/provider/Settings#ACTION_VOICE_CONTROL_AIRPLANE_MODE), [voice service lifecycle](https://developer.android.com/reference/android/service/voice/VoiceInteractionService), [role configuration](https://android.googlesource.com/platform/packages/modules/Permission/+/refs/tags/android-16.0.0_r1/PermissionController/res/xml/roles.xml#105), [default-handler requirements](https://developer.android.com/guide/topics/permissions/default-handlers).
- [PendingIntent identity](https://developer.android.com/reference/android/app/PendingIntent), [system dispatch](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-16.0.0_r1/services/core/java/com/android/server/am/PendingIntentRecord.java#648), [alarm lifetime](https://developer.android.com/develop/background-work/services/alarms/schedule), [direct boot](https://developer.android.com/privacy-and-security/direct-boot). [UserManager restrictions](https://developer.android.com/reference/android/os/UserManager#DISALLOW_AIRPLANE_MODE).
- [Shizuku SDK lifecycle and UserService](https://github.com/RikkaApps/Shizuku-API), [official setup](https://shizuku.rikka.app/guide/setup/), [ADB requirements](https://developer.android.com/tools/adb). [Brevent](https://brevent.jianyv.com/), [shell bootstrap](https://brevent.sh/), [store listing](https://play.google.com/store/apps/details?id=me.piebridge.brevent). No equivalent open server source was established for the inspected Brevent package.
