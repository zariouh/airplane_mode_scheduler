# Phase 11 visual review

The comparison sheets put **1.18.0 above 1.19.0**. The same Flutter fixture supplies a daily overnight schedule, a note, a five-minute wait and confirmed access. The note is still editable. The older version did not show the installed version in its collapsed Help card. Images are Flutter renders with test scheduler snapshots and reserved system insets. They contain no simulated Android status or navigation graphics.

| Screen | Refined Violet light | Refined Violet dark |
| --- | --- | --- |
| Home, New schedule and Settings | [Before and after](main-light.png) | [Before and after](main-dark.png) |
| Permissions, Switching method, Automatic resume and time picker | [Before and after](details-light.png) | [Before and after](details-dark.png) |

- [320 dp](narrow.png) and [320 dp at 165%](enlarged.png) compare identical viewports. Larger content continues below the fold.
- [Editor widths](editors.png) show 320, 360, 390 and 430 dp with normal text.
- [Editor dialogs](editor-dialogs.png) show presets, the saved editor, keyboard time entry, the narrow dial and deletion.
- [Home](home.png) and [Appearance](appearances.png) show all six combinations. Each row pairs light and dark for Violet, Blue and Mint.
- [Session dialogs](dialogs.png) show quick start, custom duration, skip, delay, extend and end.
- [Switching setup](setup.png) shows authorization and consent using controlled snapshots. Real switching runs separately in the Android integration jobs.

## Reproduce

With the repository Flutter SDK activated, set FLUTTER_ROOT and run the following from the repository root. Each invocation is bounded separately.

```sh
timeout 210 flutter test --no-pub tool/consolidation_qa_test.dart
timeout 210 flutter test --no-pub tool/temporary_schedule_qa_test.dart --name 'violet dark (quick|custom|skip|delay|extend|end)$'
SWITCHING_QA=1 timeout 180 flutter test --no-pub tool/settings_refinement_qa_test.dart --name 'violet-(light|dark)$'
```

The original captures used the 3c8554c application, its own font loader and the same snapshot before the disclosure and editor routes changed. Compare the shared screens at the same width and text scale. The mock snapshots demonstrate layout and copy only. No screenshot establishes airplane mode switching or radio connectivity.
