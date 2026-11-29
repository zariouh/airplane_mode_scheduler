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
