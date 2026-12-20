# Appearance in 1.4

Settings → Appearance stores the palette and brightness together in the Android preferences store. The first launch uses Refined Violet and Follow system. The Flutter app reads the saved choice at launch and applies changes to the open interface immediately. Appearance preferences and Android’s launch-window brightness are updated independently of schedule evaluation.

## Typography and layout

We rendered Manrope and Inter on the same screens at the same sizes and weights. On the 390 dp overnight schedule, Manrope kept the end time and its AM marker together where Inter needed a second line. Manrope’s open shapes also kept the smaller permission labels legible beside large times. The APK includes the variable Manrope font and its SIL Open Font License. Settings → Help & about → Open-source licenses includes the license.

| Role | Base size in sp | Weight |
| --- | ---: | ---: |
| Screen title | 24 | 700 |
| Current setting | 26 | 600 |
| Session deadline | 36 | 600 |
| Schedule range | 23 | 600 |
| Section heading | 18 | 700 |
| Component title | 16 | 600 |
| Body | 14 | 400 |
| Metadata | 13 | 500 |
| Action | 14 | 700 |
| Navigation | 12 | 600 |

Time values use tabular numerals. Each end of a range can wrap as a unit. Device preferences supply the clock format, and Android text scaling applies throughout. Related rows use a 24 dp leading column and 12 dp text gap. Inline actions align their visible labels to the supporting text and keep a 48 dp touch target. Weekday controls share a width measured against the longest localized day.

## Surfaces and status

The palette definitions and component styles live in `lib/design/theme.dart`. Each palette has separate light and dark backgrounds, card surfaces, text, accents and tints. A tinted header shows the observed setting. A larger deadline appears when there is a confirmed setting, a currently scheduled window and an outstanding scheduled OFF. The flight lines beside the time are static artwork. Schedule cards describe individual windows. The header uses the existing combined session from Android. Permission, pause and recovery actions retain their individual labels.

## Rendering the screens

With the pinned SDK, set `FLUTTER_ROOT` to the SDK directory and run `flutter test tool/visual_qa_test.dart`. Images go to `build/visual-qa` or the directory selected by `VISUAL_QA_DIR`. The Flutter renderer uses the real app, its bundled font and simulated Android snapshots. The keyboard case sets the Android keyboard inset. System permission dialogs, the keyboard application, TalkBack, actual radio transitions and reboot persistence require device testing.

## 1.4.1 refinements

The airplane-mode card in Settings shows the observed setting and the manual control. Android’s own airplane-mode settings are under Advanced and appear near relevant switching, recovery and root access problems. The platform action opens Android Settings directly, independently of the scheduler’s root command. On devices that do not provide this settings activity, use the Android Quick Settings tile.

An explicit in-app switch can pause automatic scheduling. Android reporting an unexpected OFF during a schedule can also pause it, and the app cannot establish who made that change. A pause lasts to the boundary of the combined window, including any overlapping schedules. Outside a window the boundary is the next scheduled start. Expiry restores normal scheduling rules. Choosing Resume automation during an active window can switch airplane mode on if the phone reads OFF and the scheduler can register a safe end. If an automatic session still needs a scheduled switch-off, pausing can suppress the switch-on while leaving that protection in place. Airplane mode enabled independently remains under the user’s control.

Quick Sleep lives in Quick tools. Adding the preset or enabling an existing disabled preset previews the time range, recurrence and possible immediate effect. Opening an already enabled preset goes straight to its saved schedule. Single-line actions center their label and icons inside the 48 dp touch target.

## Pre-release Settings

The Settings tab identifies the page. The first card shows **Airplane mode now** as a live phone control. Below it are **Automatic resume**, **Notifications**, **Appearance**, **Permissions**, and **Help & about**, in that order. Use expandable groups for details. Keep missing or unverified permissions visible and show **Satisfied** only when Android alarm access and switching capability are both verified. The version in **Help & about** comes from the installed Android package.

The five section headers below the live phone control use 20 sp Manrope titles at weight 600, 16 sp summaries, 24 dp leading icons and 18 dp vertical padding. Leave 6 dp between a title and its summary and 16 dp between cards. Single-line headers have a 72 dp minimum. Headers can grow when text wraps, and expanded content uses the regular row styles.

On deliberate expansion, measure the group in its actual viewport after layout. Reveal a hidden bottom edge with up to 16 dp of breathing room, or show the heading first if the group is taller than the viewport. Respect reduced motion and user drags. Never initiate a reveal during a status refresh.

Use SettingsPicker for the three resume selections. Keep the icon and heading above a divider, whole-row radio choices below it and optional context at the end of the same scrolling surface. Mark experimental choices with a wrapping badge. Show the saved value separately from temporary status. Use short mode-specific rules and keep consent dialogs separate.

**Automatic resume** presents **Manually**, **After a delay**, and **When locked**, backed by the existing native policies. Show the minimum wait only for automatic choices. Request consent when enabling an automatic behavior. Warn when a changed policy or delay would cancel a current waiting request. A switching command already in progress is a separate scheduler state. The pause remains available for manual resume, and the original ending time stays in effect. Show **Checking again** directly after the expandable explanation only for **When locked**. Separate the saved selection from any temporary fallback.

The shared notification copy uses **Session controls**, **Start and end updates**, and **Problem alerts**. A blocked selection links to the most specific Android settings available. Use **Settings → Help & about → Copy diagnostic report** for the full native report. **Check airplane mode status** reads the current setting and verifies access without switching it.

Run `flutter test tool/settings_refinement_qa_test.dart` to render the real Flutter screens in all six appearances at 390 dp and at 320 dp with 165% text. The Refined Violet cases also cover 360 and 430 dp. The Android snapshots in these renders are fixtures.

## Android notifications

### Baseline audit

| Entry before 1.13 | Source and delivery | Lifecycle and gaps |
| --- | --- | --- |
| Active session monitoring | The Standard observer’s foreground service posted an ongoing low-importance, silent entry on `session_observer`. Android controlled lock-screen placement. | Required while the service runs. It could overlap with a separate resumed notice. The body tap cleared the app task. |
| Session controls | The observation window supplied pause, resume-in-progress, resumed, and recovery text on `session_controls`. The channel defaulted to high importance with sound and vibration disabled. An initial interruption could alert under the channel’s settings. | A single entry had Resume now and Stay paused actions when eligible, plus durable interruption dismissal. It expired at the observation deadline. Interruption metadata could briefly override confirmed ON during command settlement. Recovery warnings could disappear with the window. |
| Switch results | Command outcomes posted a separate entry on `airplane_execution`, default importance. Android and the channel controlled alerts. The same preference covered routine results and failures. | A dismissible result could remain after state changed. Generic OFF copy did not distinguish scheduled completion from other commands and suggested connectivity recovery. |

### Presentation and channels

The scheduler commits command, pause, and restoration state first. `NotificationState.kt` projects that state into a typed current-session or problem state. `ScheduleNotifications.kt` formats and delivers Android templates. The foreground service still has its required low-priority entry and its own bounded lifetime.

- **Session controls** uses `session_controls`. One card presents confirmed active scheduling, Resume in progress, or the current pause. `Airplane mode on` includes a protected effective OFF time. A successful ON in settlement takes precedence over the prior pause. A pause may show the earliest possible automatic resume, a pending request, or the result of Stay paused. A past reading is described as a last check. Manual handover ends the active scheduling card.
- **Start and end updates** uses `airplane_execution`. Start is a quiet receipt when a session card does not already communicate it. An ended session can say `Airplane mode off` and `Session finished.` after the effective window and any restoration obligation have cleared and the setting reads OFF. Receipts expire within five minutes, earlier if a start receipt becomes obsolete. Receipts never change the schedule.
- **Problem alerts** uses `schedule_problems`. It is an independent, explicit opt-in for new and upgraded installations. Existing selections and channels retain their prior configuration. An upgraded channel can keep its earlier Android label. Setup and Settings link to the selected channel when only that channel is blocked and to app notifications when Android blocks all notifications.
- **Smart Resume** keeps the quiet channel ID `session_observer` for the optional lock observer and its required **Waiting to resume** notification.

### Notification lifetime

Regular, overlapping and Quick sessions use the same rules.

- Start, finish, confirmed ON (including manual, external and automatic resumption) and a failed start without outstanding action are informational. Clear these on app entry, suppress while visible, and expire them within five minutes. Store the event and its original wall and elapsed deadlines in each notification slot. An interruption timestamp distinguishes a fresh resumption from a routine refresh of the same session.
- Pauses, automatic waits, exhausted attempts and Stay paused keep the relevant controls until dismissed or superseded, at most until the effective end. Resuming is replaced or cleared on completion. The Smart Resume foreground notice follows the service alone.
- Root, alarm access, detection and restoration problems have no app timeout. Resolution, loss of relevance, dismissal or disabling alerts clears the presentation. Dismissal never cancels recovery.
- Android 8 and later handle expiration with the system notification timeout. Android 7 supports only best-effort in-process removal and reconciliation at the next entry if the app was killed or asleep. There is no extra expiration alarm or worker.

### Attention, privacy, and actions

Use one short sentence in the collapsed template. Expanded text can explain a meaningful action or timing limit. Use device-local 12- or 24-hour time and an absolute date beyond the current local day. The earliest Resume time is an eligibility limit. Android controls actual delivery. The shade uses system typography, sizing, and contrast. The small icon identifies Go Airplane. Its shape carries no airplane-mode state.

Routine presentations and updates are silent by default. On API 30 and later, a routine receipt follows a sound explicitly configured for its channel. The first interruption and a new opted-in problem can alert according to their channels. Recovery retries keep the same problem entry and are quiet. Channels are created only when absent. The app never bypasses Do Not Disturb. Private templates and a minimal public version leave lock-screen disclosure to Android settings.

Resume now and Stay paused carry immutable session, interruption, and displayed-deadline identities through the private receiver. The scheduler revalidates the action and Resume now requires secure-keyguard authentication where applicable. Swipe dismissal affects only the presentation. Body taps reopen the app task without clearing it. Restoration actions open Android’s airplane-mode settings directly, with wireless or general settings as fallbacks.

A restoration problem keeps its own identity across retries and observation expiry. Dismissal lasts for that incident. A newly recurring problem can alert after the prior incident resolves. An ON assertion needs a reliable setting reading. A pending or unverified OFF is described independently of network connectivity. Resolution follows durable ownership and command state. Notification failures are logged and handled outside switching, alarm, and restoration code.

Android 16 can apply its own three-day expiration to notifications without an app-assigned timeout. A platform removal arrives through the same delete intent as a swipe. Go Airplane respects that removal for the incident, while the outstanding problem and restoration controls remain available in the app. The protected OFF and recovery rules follow scheduler state. [Android 16 notification service](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-16.0.0_r1/services/core/java/com/android/server/notification/NotificationManagerService.java)

Android template, privacy, and navigation conventions follow the platform guidance. [Notification design](https://developer.android.com/design/ui/mobile/guides/home-screen/notifications) · [Channels](https://developer.android.com/develop/ui/views/notifications/channels) · [Notification navigation](https://developer.android.com/develop/ui/views/notifications/navigation)

### Minimal notification accent

Use a transparent decorated body for timed session notifications on supported layouts. Keep the Android container, app icon, header, expansion affordance, and native actions. The compact and expanded XML layouts use scalable Android notification text. A single inline foreground color marks the localized clock value for an effective OFF deadline, session end, or earliest Resume eligibility. Assign the range as the scheduler-provided time is inserted into the sentence. Dates, punctuation, titles, and supporting text stay neutral. Clock text shares the surrounding size, weight, and baseline. Completion, progress, and recovery use ordinary native text. Recovery keeps its semantic error icon accent and explicit wording.

Use `Palette.scheme` for the Go Airplane icon, clock accent, and error tokens. The selected app Light or Dark appearance supplies the icon accent. RemoteViews carries both shade variants of the sentence, and its night-mode integer action makes only the matching variant visible to layout and accessibility. This selects the clock accent and neutral text together when SystemUI applies the view. Android still owns the surrounding surface. Flutter tests check all six mappings and representative contrast. Verify accent visibility and live changes using actual shade screenshots in addition to checking metadata.

Both Android 15 and 16 framework sources include a path that strips text spans from standard notification templates. The 1.13.2 emulator showed the intended accent on API 35 and removed it on API 36. A physical API 35 device also displayed neutral timing, although its exact rendering path remains unconfirmed. The original transparent prototype kept a fixed clock color and fell to approximately 1.7:1 contrast after a dark-to-light switch. Use the shade-resolved palette variant each time Android renders the adaptive layout. [Android 15 notification source](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-15.0.0_r1/core/java/android/app/Notification.java) · [Android 16 notification source](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-16.0.0_r1/core/java/android/app/Notification.java)

The 1.13.3 Google APIs emulator captures show the clock accent in compact and expanded notifications on both API 35 and 36. The captured violet clock switched between approximately 7.0:1 on the dark shade and 6.4:1 on the light shade without a new post. Pixel checks sampled the clock glyphs and adjacent text separately. The narrow 320 dp fixture at 165 percent text used the plain native fallback.

Native presentation reads the same `appearance.v1` DataStore entry as Flutter, including values saved before the upgrade. The read is bounded and happens only when a notification is built, after scheduler state and restoration protection are committed. System mode follows the current Android appearance. A missing preference uses Refined Violet in System mode. Use plain native text for a read failure, layout construction failure, Android versions below API 31, a landscape configuration, width below 360 dp, or font scale above 120 percent at the time of a genuine update. The clock loses its accent in these fallbacks. Native title and body metadata remain populated. The redacted public version and the foreground-service notice use native templates.

A palette preference applies on the next genuine notification update. Changing appearance leaves an existing card's posting time, expiry, incident, actions, and dismissal alone. SystemUI retains control of the header, outer surface, and native action buttons. [Android notification design](https://developer.android.com/design/ui/mobile/guides/home-screen/notifications) · [Android custom notification layouts](https://developer.android.com/develop/ui/views/notifications/custom-notification)

### Experimental on-demand Smart Resume

**Checking again** offers **Scheduled checks** (stored as `standard`), **Android-managed** and **On-demand observer**. Only the latter two have Experimental badges. The observer applies to a new pause. A scheduled check already completed can defer a change to Android-managed checks until the next pause.

Android reports setting changes for all three behaviors. See [migration, registration verification and recovery](docs/detection-1.15.md). The observation job has no switching authority.

A confirmed eligible interruption persists its original minimum delay and unconditional Resume alarm. The separate observer registers a screen listener as Android admits the service. The system may require background battery access to admit it from a cold content job. Settings links to Android's battery settings and never changes the device setting. Android-managed follow-up remains available when admission fails or the service becomes unavailable. The existing idle job stays independent of either live listener.

The service runs in `:smart_resume` and receives a single interruption lease. The deadline reserves the final fifth of the merged session, with a minimum reserve of five minutes and a maximum of one hour. Skip the service if the minimum wait reaches that deadline. A screen-off edge after the minimum creates a private immutable, one-shot handoff to the native scheduler. The scheduler owns the attempt, its minimum and freshness checks, the conditional keyguard-settling check and the independently protected OFF. The observer carries no schedule or root authority. A process-local screen registration is paired with an atomic edge record for rejecting callbacks after a newer screen cycle. Lifecycle requests and generations remain in the scheduler process.

Go Airplane clears the observer's lease when the request is cancelled, consumed or invalidated. If a live edge launches a command, its cycle fence remains available through the existing fresh pre-write check. The service stops at handoff or command failure and the ordinary detection mechanism resumes after confirmed ON. Cleanup runs on service and scheduler events, with an in-process expiry timer. No new wakeup is registered for expiry. An elapsed lease rejects late events even if Android delays cleanup across suspend. The service is nonsticky and the scheduler makes one service-start attempt per interruption.

The optional observer uses the existing quiet Smart Resume channel. Background battery access, foreground service admission, timely screen delivery and confirmed switching are separate outcomes. A diagnostic report includes process IDs, observer events, lease and cleanup information, and bounded Android process-exit history where available.

### Repeated interruptions and observer evidence in 1.13.6

Timed and Smart Resume share three automatic switching attempts per effective session. Each independently confirmed interruption gets a fresh minimum wait and at most one automatic write. A fourth pause after three writes offers **Resume now** and explains that the auto-resume limit was reached. **Stay paused** still takes precedence for the entire effective session. Neither a successful manual resume nor a change to an overlapping schedule replenishes the budget.

The native worker closes the request before handing it to the engine. It commits the count, interruption token and command identity before submitting an automatic ON to the executor. A previously stored true attempt flag counts as one. Only a matching terminal result proving dispatch never began can refund a reservation. A refund does not recreate the request. Uncertain dispatch and process loss retain the charge. Session continuity carries the count across reboot while stale elapsed-time requests are discarded.

The three live screen opportunities belong to an individual interruption. Startup state and pre-minimum events never latch a lock. A fresh interactive reading invalidates the last edge. Screen-on and user-present signals received after the device is already noninteractive cannot erase a newer lock. Without positive wake evidence the observer coalesces repeated OFF events for the three-second live-ticket window. Android provides no unique screen-cycle identifier here. A very late duplicate can therefore look like a new edge, and rapid locks within that interval without any delivered wake evidence can merge. Each accepted edge still needs the native lock, timing and restoration checks.

On ordinary scheduler entries the separate service must have a live foreground PID, a matching registration record and a current lease grant. Registration records establish successful setup. They cannot certify that Android will deliver a future broadcast. After startup grace, missing evidence returns observation to Android-managed follow-up. A stopped service can leave a cached process. The existing initial alarm, independent idle job and one-second conditional settling check remain in effect.

A copied diagnostic report separates Android setting observation from the Smart Resume service. Two bounded observer snapshots record startup, received edges, current interactivity, filtering, handoff and removal. The scheduler keeps a separate short history of authorizations, releases, command results and lifecycle changes. Compare the ticket timestamp with the receiver and scheduler decision before attributing a missed lock to any one stage. Sending a ticket alone does not establish delivery.

No extra alarm, periodic health check or observation wake lock is used. Multiple interruptions can increase total foreground residency. Three full leases would total 270 minutes. Shorter leases, failed checks without a dispatch and further manual resumptions can change this total. The per-lease bound is independent of the attempt count. No handset energy saving has been measured.
