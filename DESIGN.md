# Appearance in 1.4

Settings → Appearance stores the palette and brightness together in the Android preferences store. The first launch uses Refined Violet and Follow system. The Flutter app reads the saved choice at launch and applies changes to the open interface immediately. Changing appearance does not call the scheduler platform channel.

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
