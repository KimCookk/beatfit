# Settings scroll affordance: edge fades + reminder-mode auto-scroll

The settings screen gave no hint that content existed below the fold, so on phone-height viewports users could not tell the 모드 toggle, exercise dropdown, and preview were there until they dragged. This change converts `RepSettingsScreen` from a `StatelessWidget` to a `StatefulWidget`, drives a top/bottom gradient fade from a `ScrollController`, and auto-scrolls the exercise dropdown into view when the user switches into reminder mode. The sticky 운동 시작 footer already existed and is unchanged. The two previously-failing `app_test.dart` cases were fixed by giving those tests a tall viewport (a test-harness fix, not a production change).

Watch for: the bottom fade is background→transparent over 40pt on a near-black background, so it is visually very subtle in the preparation capture — the affordance leans more on the auto-scroll than on a strongly perceptible fade (possible). Auto-scroll fires only on entering reminder mode, not when the dropdown is otherwise below the fold (confirmed, by design per plan).

**Verdict**: APPROVED

## High-level view

The affordance is split in two. A pair of `IgnorePointer` gradient overlays sit in a `Stack` above the `ListView`; their opacity is bound to scroll-edge state (`_atTop`, `_atBottom`, `_scrollable`) recomputed on every scroll and after each layout via post-frame callbacks. When content fits (no scroll), both fades stay hidden, so tall screens don't get a spurious hint. This is the general "more below" signal.

The reminder-specific problem — selecting 리마인더 모드 reveals a dropdown that was below the fold — is solved separately in `didUpdateWidget`: on the preparation→reminder transition it calls `Scrollable.ensureVisible` on the dropdown's `GlobalKey` with bottom alignment, so the dropdown surfaces just above the footer. Returning to preparation does not force-scroll. The rendered reminder capture confirms the dropdown and preview end up above the footer after the switch.

The public constructor is unchanged, so `main.dart` and existing tests needed no call-site edits. The settings behaviors (steppers, start-order toggle, mode toggle, dropdown selection, preview, start) are untouched; the fade overlays are pointer-transparent so hit-testing is unaffected. Coverage adds four widget tests at a short viewport for fade-on-scroll, no-fade-when-fits, dropdown reveal, and footer visibility in both modes; the capture evidence covers the aesthetic layer the widget tests can't assert.

<details>
<summary>Issues (2)</summary>

1. **Subtle bottom fade** — the 40pt background→transparent gradient is barely perceptible on the near-black background in the preparation capture, so the "more below" hint rests largely on the auto-scroll rather than the fade. Not blocking; consider a slightly taller fade or a faint scrollbar if field testing shows users still miss it.
2. **Auto-scroll only on mode entry** — the dropdown is auto-revealed only on the preparation→reminder transition, not whenever it sits below the fold (e.g. on first load already in reminder mode). Matches the plan's stated scope; flagged so it isn't mistaken for universal behavior.

</details>

<details>
<summary>Details</summary>

### Edge-fade gating and scroll measurement

`_measure()` reads the controller position and sets `_scrollable = maxScrollExtent > 0`, `_atTop`, and `_atBottom`, calling `setState` only when one of those flips. It runs on every scroll notification (via the controller listener) and once per layout through `addPostFrameCallback`, including after `didUpdateWidget` so a mode or error change that alters content height re-evaluates the edges. The bottom fade shows only when `_scrollable && !_atBottom` and the top fade only when `_scrollable && !_atTop`, which is what keeps a non-scrolling tall screen clean — directly asserted by the `tall viewport that does not scroll hides both fades` test (maxScrollExtent 0, both opacities 0). The `scrollable short viewport` test confirms the start state (bottom 1 / top 0) and the scrolled-to-end state (bottom 0 / top 1).

The fades are wrapped in `IgnorePointer`, so the overlay never intercepts taps on the controls beneath it. That is the property that lets the preview/error controls at the bottom of the list stay tappable despite the overlay, and it's why the existing hit-test behavior is preserved rather than shifted.

### Reminder-mode dropdown reveal

The dropdown panel carries `_dropdownKey` and is always built (in preparation mode it is present but `onChanged: null`), so the key always has a live context for `Scrollable.ensureVisible`. The call is guarded by `mounted` and a null-context check and uses `alignment: 1` to pull the dropdown to the bottom of the viewport, landing it just above the sticky footer. The `switching to reminder mode scrolls the exercise dropdown into view` test asserts the dropdown rect lands within the viewport, and `start button stays visible above the last item in both modes` additionally asserts `dropdownRect.bottom <= startRect().top`, i.e. the dropdown is not hidden under the footer. The rendered `scroll-affordance-reminder.png` matches: after the switch the 운동1 dropdown and 한 번 미리 듣기 are above the lime footer, with the top content faded.

### Preserved settings behavior

The constructor signature (`settings, busy, preview, error, onChange, onStart, onPreview, onReload`) is unchanged, so `main.dart`'s `_settingsView` and the existing test interactions bind the same way with no call-site edits. The stepper min/max/format, start-order and mode toggles, dropdown `onChanged` (still gated on reminder mode + not busy), preview button, and error/reload block are carried over verbatim, only re-parented into the `Stack`. No production logic leaked into the test-only viewport helpers.

### Test-harness fix vs production change

The two `app_test.dart` cases that previously mis-hit (`preview, start, interruption...` and `audio failure returns to setup...`) now call `useTallViewport`, matching the pattern already used in `reminder_mode_test.dart`. This changes only the test viewport so `ensureVisible` + `tap` land on-target; no app code was altered to make them pass. The pre-existing hit-test failures called out as environmental are therefore resolved at the harness level, consistent with the instruction not to treat them as blocking.

### Evidence

The plan records `fvm flutter analyze` → "No issues found!" (0 warnings), `fvm flutter test` → 25 passing (the 4 new scroll tests plus the 2 repaired app_test cases, no overflow/`takeException` regressions), and a successful `fvm flutter run` iOS simulator build with the two captures. The diff is consistent with these claims: no skipped tests, no `print`/`debugPrint`/TODO/debug harness left in `lib/`, and `project.pbxproj` is noted to omit the simulator-blocking `SUPPORTED_PLATFORMS = iphoneos;` line. Per instructions I did not rerun the suite; the narrow checks (debug-artifact grep, test inventory, call-site integrity) corroborate the recorded evidence rather than contradict it.

### Not in scope

The i18n request from the original task (English/Chinese/Japanese/Korean by OS locale) is a separate work item; this diff keeps the hardcoded Korean strings and is not evaluated against i18n here.

</details>

<details>
<summary>File map</summary>

- `lib/ui/settings_screen.dart` — Stateless→Stateful; ScrollController + edge measurement; top/bottom `IgnorePointer` gradient fades in a `Stack`; `didUpdateWidget` auto-scroll to the dropdown on entering reminder mode; `_ScrollFade` helper. List bottom padding 20→48.
- `test/settings_scroll_test.dart` — new: fade-on-scroll, no-fade-when-fits, dropdown reveal, footer visibility in both modes (short viewport).
- `test/app_test.dart` — `useTallViewport` helper applied to the two previously mis-hitting cases.
- `.agents/tasks/scroll-affordance-plan.md`, `scroll-affordance-preparation.png`, `scroll-affordance-reminder.png` — task artifacts / rendered captures.

Full diff: `git show 2728a87`.

</details>
