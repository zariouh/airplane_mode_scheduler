# Appearance in 1.4

Settings → Appearance stores the palette and brightness together in the Android preferences store. The first launch uses Refined Violet and Follow system. The Flutter app reads the saved choice at launch and applies changes to the open interface immediately. Appearance preferences and Android’s launch-window brightness are updated independently of schedule evaluation.

## Typography and layout

We rendered Manrope and Inter on the same screens at the same sizes and weights. On the 390 dp overnight schedule, Manrope kept the end time and its AM marker together where Inter needed a second line. Manrope’s open shapes also kept the smaller permission labels legible beside large times. The APK includes the variable Manrope font and its SIL Open Font License. Settings → Advanced → Open-source licenses includes the license.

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

The palette definitions and component styles live in `lib/design/theme.dart`. Each palette has separate light and dark backgrounds, card surfaces, text, accents and tints. A tinted header shows the observed setting. A larger deadline appears when there is a confirmed setting, a currently scheduled window and an outstanding scheduled OFF. The flight lines beside the time are static artwork. Schedule cards describe individual windows. The header uses the existing combined session from Android. Permission, pause and recovery actions retain their individual labels. History expands to show the recorded detail.

## Rendering the screens

With the pinned SDK, set `FLUTTER_ROOT` to the SDK directory and run `flutter test tool/visual_qa_test.dart`. Images go to `build/visual-qa` or the directory selected by `VISUAL_QA_DIR`. The Flutter renderer uses the real app, its bundled font and simulated Android snapshots. The keyboard case sets the Android keyboard inset. System permission dialogs, the keyboard application, TalkBack, actual radio transitions and reboot persistence require device testing.

## 1.4.1 refinements

The airplane-mode card in Settings shows the observed setting and the manual control. Android’s own airplane-mode settings are under Advanced and appear near relevant switching, recovery and root access problems. The platform action opens Android Settings directly, independently of the scheduler’s root command. On devices that do not provide this settings activity, use the Android Quick Settings tile.

An explicit in-app switch can pause automatic scheduling. Android reporting an unexpected OFF during a schedule can also pause it, and the app cannot establish who made that change. A pause lasts to the boundary of the combined window, including any overlapping schedules. Outside a window the boundary is the next scheduled start. Expiry restores normal scheduling rules. Choosing Resume automation during an active window can switch airplane mode on if the phone reads OFF and the scheduler can register a safe end. If an automatic session still needs a scheduled switch-off, pausing can suppress the switch-on while leaving that protection in place. Airplane mode enabled independently remains under the user’s control.

Quick Sleep lives in Quick tools. Adding the preset or enabling an existing disabled preset previews the time range, recurrence and possible immediate effect. Opening an already enabled preset goes straight to its saved schedule. Single-line actions center their label and icons inside the 48 dp touch target.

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
- **Start and end updates** uses `airplane_execution`. Start is a quiet receipt when a session card does not already communicate it. An ended session can say `Airplane mode off` and `Session finished.` after the effective window and any restoration obligation have cleared and the setting reads OFF. Receipts expire after two hours, or at the session end for a start receipt. API 24–25 remove expired receipts on the next scheduler event. Receipts never change the schedule.
- **Problems needing attention** uses `schedule_problems`. It is an independent, explicit opt-in for new and upgraded installations. Existing selections and channels retain their prior configuration. An upgraded channel can keep its earlier Android label. Setup and Settings link to the selected channel when only that channel is blocked and to app notifications when Android blocks all notifications.
- **Session monitoring** uses `session_observer` for the existing foreground service. It stays silent and subordinate to the session card. Android's foreground-service visibility rules still apply.

### Attention, privacy, and actions

Use one short sentence in the collapsed template. Expanded text can explain a meaningful action or timing limit. Use device-local 12- or 24-hour time and an absolute date beyond the current local day. The earliest Resume time is an eligibility limit. Android controls actual delivery. The shade uses system typography, sizing, and contrast. The small icon identifies Go Airplane. Its shape carries no airplane-mode state.

Routine presentations and updates are silent by default. On API 30 and later, a routine receipt follows a sound explicitly configured for its channel. The first interruption and a new opted-in problem can alert according to their channels. Recovery retries keep the same problem entry and are quiet. Channels are created only when absent. The app never bypasses Do Not Disturb. Private templates and a minimal public version leave lock-screen disclosure to Android settings.

Resume now and Stay paused carry immutable session, interruption, and displayed-deadline identities through the private receiver. The scheduler revalidates the action and Resume now requires secure-keyguard authentication where applicable. Swipe dismissal affects only the presentation. Body taps reopen the app task without clearing it. Restoration actions open Android’s airplane-mode settings directly, with wireless or general settings as fallbacks.

A restoration problem keeps its own identity across retries and observation expiry. Dismissal lasts for that incident. A newly recurring problem can alert after the prior incident resolves. An ON assertion needs a reliable setting reading. A pending or unverified OFF is described independently of network connectivity. Resolution follows durable ownership and command state. Notification failures are logged and handled outside switching, alarm, and restoration code.

Android 16 can apply its own three-day expiration to notifications without an app-assigned timeout. A platform removal arrives through the same delete intent as a swipe. Go Airplane respects that removal for the incident, while the outstanding problem and restoration controls remain available in the app. The protected OFF and recovery rules follow scheduler state. [Android 16 notification service](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-16.0.0_r1/services/core/java/com/android/server/notification/NotificationManagerService.java)

Android template, privacy, and navigation conventions follow the platform guidance. [Notification design](https://developer.android.com/design/ui/mobile/guides/home-screen/notifications) · [Channels](https://developer.android.com/develop/ui/views/notifications/channels) · [Notification navigation](https://developer.android.com/develop/ui/views/notifications/navigation)

### Themed notification content

On API 35, the accent-only prototype changed the header icon treatment and left the body and actions in SystemUI colors. A decorated compact prototype clipped the second line of the Smart Resume message in the same shade. The hybrid kept the native compact hierarchy and gave the expanded content a recognizable palette, without displacing the action row. The comparison uses actual Android captures of the 1.13.0 layout, both prototypes, and the hybrid.

Use the native compact and heads-up templates. They keep the status and essential text legible in Android's limited space. Expanded cards can use a decorated, lightly tinted content strip with an accent edge, readable title, and real native text. Highlight a known session time when the expanded text contains it. Give recovery problems their semantic error accent and keep the problem wording and available actions explicit.

The system draws the outer surface, header, icon treatment, expand control, and action buttons. Android may adapt the requested accent. Keep the notification title, collapsed text, expanded description, and private/public versions populated in either layout. Public notifications and the required foreground service keep their native layout.

Use `Palette.scheme` as the source for the tint, primary and secondary text, accent, and error colors. The Flutter appearance test compares all six Android resource sets against those tokens and checks at least 4.5:1 contrast for app-controlled text on the tint. Treat the foreground and surface as a pair. Use scalable native text and avoid decorative text or bitmap lettering.

Native presentation reads the same `appearance.v1` DataStore entry as Flutter, including values saved before the upgrade. This read is bounded and happens only when the notification is built, after scheduler state and restoration protection are committed. System resolves the current Android configuration. A missing preference uses Refined Violet in System appearance. A read failure or timeout falls back to the uncustomized native template. The compact template remains native, and narrow, landscape, enlarged-text, and older Android configurations use native expanded text as well.

A palette preference applies to the next genuine notification update. Changing appearance leaves an existing card's posting time, expiry, incident, actions, and dismissal alone. Android has no conditional update API for a notification that may have just been swiped away. This presentation never makes an appearance change behave like a new event.

On Android 12 and later, even custom content is presented within a system frame. Go Airplane cannot control native action colors, its outer surface, or SystemUI recoloring bugs. Custom text and tint are always paired, while those system-owned elements can still show the platform's contrast issue during a live theme transition. [Android custom layouts](https://developer.android.com/develop/ui/views/notifications/custom-notification) · [DecoratedCustomViewStyle](https://developer.android.com/reference/androidx/core/app/NotificationCompat.DecoratedCustomViewStyle) · [Notification design guidance](https://developer.android.com/design/ui/mobile/guides/home-screen/notifications)
