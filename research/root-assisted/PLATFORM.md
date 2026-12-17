# Which Android boundaries does root actually move?

This review uses Android 15 and 16 release sources. Vendor changes, release flags and manager policy can alter individual paths. [Measurements](REPORT.md) use specific Google x86_64 images. Links below distinguish the contracts from those implementations.

## Interruption detection and process startup

The app can request a job on a particular content URI. Android holds this registration while the process is absent. A change triggers batching, subject to restrictions and job availability. The provider can coalesce an OFF/ON pair. Delivery requires reading the current value and rearming even if no actionable change remains. Subscription is incompatible with persisted and periodic jobs. Restore it after boot. See [JobInfo.Builder][jobs], [Android 15][job35] and [16][job36] content controllers. A job loss with no other entry remains silent. A sleeping privileged listener has a similar problem if killed.

A libsu service has a package context, but Android didn't launch it as an ordinary app. The framework checks the calling PID in its process table for provider access. See [15 line 1181][content15] and [16 line 1184][content16] for the same error as our logs. A context-registered broadcast may return normally without installing a listener if the application thread is unknown to ActivityManager. See [15 line 14687][ActivityManagerService15] and [16 line 317][controller16]. This explains why a successful method return is weak evidence. We didn't trace the framework branch taken on each AVD. The independent [Shizuku UserService documentation][shizuku] reports similar context problems. It would add another privileged dependency and user lifecycle. No Shizuku integration was attempted.

## Locks, wake and time

* Screen-off is a power transition. In [Android 15][Notifier15] and [16][Notifier16], Notifier uses registered receivers and requests deferral until active. See also [broadcast behavior][broadcast] and [the cached app freezer][freeze]. Adding a manifest receiver cannot cold-start an absent app for this transition. Recents removal, a cached process, a frozen process, an absent PID, Stop and force-stop are separate conditions.
* A [display listener][display] also needs a live client. [Android 15][DisplayManagerService15] tracks cached UIDs. [Android 16][DisplayManagerService16] adds paths tracking frozen state subject to flags. Default display changes may arrive before lock, multiple times, or while interactive. Using only a keyguard change also has a hole when the lock screen was already showing and only interactivity changes.
* [KeyguardManager][keyguard] exposes the lock-state callback on recent Android versions. SUBSCRIBE_TO_KEYGUARD_LOCKED_STATE is signature/module/role on [15][perm15], with a flag-dependent privileged variant on [16][perm16]. It isn't a runtime permission for an ordinary installed utility. [KeyguardManager source][key16] and the trials support using lock-screen visibility with a fresh power read. Requiring isDeviceSecure or credential-locked state would exclude swipe users. AOD, trusted unlock, multiple displays and secondary users remain device tests.
* Neither edge appears just because a minimum elapsed time passes. An independent alarm is still needed for an already locked phone. [Elapsed realtime][elapsed] includes suspend. A Handler delay uses uptime and cannot enforce an elapsed expiry while asleep. Reject expired work even if teardown runs late. A non-waking timer can clean up on the next wake. A permanently awake helper is unnecessary.
* [Alarm guidance][alarm], [Doze][doze] and [15][alarm15] / [16][alarm36] AlarmManagerService describe batching, idle quotas and exact-alarm access. A delivery marked wakeup can run while the device was already awake. Exact access can be revoked. An extra while-idle alarm could interfere with other deliveries under quota. Before considering any timing change, verify policy fit for a user-requested minimum and prove the protected OFF path under shared quotas. Idle-job eligibility has a separate inactivity threshold. A locked screen alone does not imply immediate job delivery.
* [Foreground-service admission][fgs] is evaluated at start. An exemption can make an application eligible. Process survival and prompt broadcasts remain separate questions. [Android Task Manager Stop][stop] removes the app from memory without a guaranteed callback. Previously scheduled work can still run. [Force-stop on Android 15][userstop] also cancels pending intents. Neither adjusting device-wide settings nor resurrecting a stopped observer is acceptable.

## Privilege, IPC and system boundaries

The app uses libsu core 5.2.2. The lab also pins the matching service artifact. [RootService][libsu] has a bound and a daemon mode. [RootServiceManager][manager] protects its internal connection receiver. [RootServiceServer][service] reacts to Binder death by unbinding the client's services. A cached client in a separate app process is an intentionally fragile lifetime boundary. It buys survival across loss of the UI process, then fails closed on client death. [Binder][binder] is asynchronous with respect to other scheduler activity. A valid binding never substitutes for a live session. A [PendingIntent][intent] is an authority-bearing capability. Keep it private, explicit, immutable, random and revocable. A send can race with cancellation.

| Manager | What is documented | What still has to be demonstrated |
| --- | --- | --- |
| [Magisk][magisk] and [su tools][magisktools] | A manager-mediated su path, its own daemon, context and policy. | Already approved noninteractive launch, child lifetime after grant removal, denied prompt, app updates, user Stop and policy differences. No module or policy modification. |
| [KernelSU app profiles][kernelsu] | Profiles can vary UID, groups, Linux capabilities and SELinux context. | Test actual permission to subscribe, deliver and disconnect under least privilege. A working switch command doesn't establish subscription access. |
| [APatch][apatch] | ARM64 requirement and sensitive SuperKey. | The x86_64 AVD cannot establish compatibility. Use only ordinary, explicit manager authorization on supported hardware. Never handle the SuperKey. |

No portable revocation broadcast for an already running privileged child was established. A manager can refuse future su calls without terminating an existing child. No listener should rely on a cached grant as proof of current permission. Treat unverifiable revocation as a shipping blocker. Keep observation code out of the switching shell and exclude IPC for arbitrary commands, path arguments, app data, logs or policy changes.

The [NDK][ndk] can block on descriptors efficiently. It lacks an equivalent supported subscription pair for framework lock state plus application lifecycle. Reading input devices would overcollect and miss software locks. Display blanking, sysfs nodes and compositor events don't encode the swipe keyguard. Private Binder transaction numbers, firmware-dependent paths and [hidden interfaces][hidden] add maintenance and security risks. A native child with a Java bridge still needs the bridge, client lifetime and revocation checks.

[magisk]: https://raw.githubusercontent.com/topjohnwu/Magisk/master/docs/details.md
[magisktools]: https://raw.githubusercontent.com/topjohnwu/Magisk/master/docs/tools.md
[kernelsu]: https://raw.githubusercontent.com/tiann/KernelSU/main/website/docs/guide/app-profile.md
[apatch]: https://raw.githubusercontent.com/bmax121/APatch/main/README.md
[libsu]: https://raw.githubusercontent.com/topjohnwu/libsu/5.2.2/service/src/main/java/com/topjohnwu/superuser/ipc/RootService.java
[service]: https://raw.githubusercontent.com/topjohnwu/libsu/5.2.2/service/src/main/java/com/topjohnwu/superuser/internal/RootServiceServer.java
[freeze]: https://source.android.com/docs/core/perf/cached-apps-freezer
[stop]: https://developer.android.com/develop/background-work/services/fgs/handle-user-stopping
[keyguard]: https://developer.android.com/reference/android/app/KeyguardManager
[alarm]: https://developer.android.com/develop/background-work/services/alarms/schedule
[doze]: https://developer.android.com/training/monitoring-device-state/doze-standby
[DisplayManagerService15]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-15.0.0_r1/services/core/java/com/android/server/display/DisplayManagerService.java
[Notifier15]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-15.0.0_r1/services/core/java/com/android/server/power/Notifier.java
[ActivityManagerService15]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-15.0.0_r1/services/core/java/com/android/server/am/ActivityManagerService.java
[DisplayManagerService16]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/services/core/java/com/android/server/display/DisplayManagerService.java
[Notifier16]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/services/core/java/com/android/server/power/Notifier.java
[ActivityManagerService16]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/services/core/java/com/android/server/am/ActivityManagerService.java
[jobs]: https://developer.android.com/reference/android/app/job/JobInfo.Builder
[job35]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/job/controllers/ContentObserverController.java
[job36]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/apex/jobscheduler/service/java/com/android/server/job/controllers/ContentObserverController.java
[fgs]: https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start
[binder]: https://source.android.com/docs/core/architecture/ipc/binder-threading
[alarm36]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/apex/jobscheduler/service/java/com/android/server/alarm/AlarmManagerService.java
[perm15]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-15.0.0_r1/core/res/AndroidManifest.xml
[perm16]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/core/res/AndroidManifest.xml
[key16]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/core/java/android/app/KeyguardManager.java
[manager]: https://raw.githubusercontent.com/topjohnwu/libsu/5.2.2/service/src/main/java/com/topjohnwu/superuser/internal/RootServiceManager.java
[ndk]: https://developer.android.com/ndk/reference
[shizuku]: https://raw.githubusercontent.com/RikkaApps/Shizuku-API/master/README.md
[userstop]: https://developer.android.com/about/versions/15/behavior-changes-all
[content15]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-15.0.0_r1/services/core/java/com/android/server/am/ContentProviderHelper.java
[content16]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/services/core/java/com/android/server/am/ContentProviderHelper.java
[hidden]: https://developer.android.com/guide/app-compatibility/restrictions-non-sdk-interfaces
[broadcast]: https://developer.android.com/develop/background-work/background-tasks/broadcasts
[intent]: https://developer.android.com/reference/android/app/PendingIntent
[elapsed]: https://developer.android.com/reference/android/os/SystemClock
[controller16]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-16.0.0_r1/services/core/java/com/android/server/am/BroadcastController.java
[display]: https://developer.android.com/reference/android/hardware/display/DisplayManager
[alarm15]: https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-15.0.0_r1/apex/jobscheduler/service/java/com/android/server/alarm/AlarmManagerService.java
