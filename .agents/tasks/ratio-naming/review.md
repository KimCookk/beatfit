# 박/박자 wording replaced with 비율, plus a live ratio summary

The settings screen and the session beat indicator no longer show "박" anywhere. The section is now "동작 비율". The interval helper reads "비율 1에 해당하는 시간" and the section helper reads "동작 사이의 시간 비율을 정해요". The phase steppers show bare numbers. A new `_RatioSummary` next to the section header renders `{a} : {b} · 1회 {t}초`. It gets the per-rep beat total from `buildPlan`, the same source the native engine receives, and does the math in integer tenths. The change is display-only: `beatCount`, `beatIntervalSeconds`, the persisted keys, the plan/snapshot wire fields, `lib/exercise.dart`, `lib/session_plan.dart` and the Swift engine are all untouched. `fvm flutter analyze` (No issues found) and `fvm flutter test` (+126, all passed) were re-run for this review and match notes.md.

Watch for: squat's summary reads `3 : 1 · 1회 6.0초`. The 2 extra seconds are the per-rep bracing preparation. The code confirms that preparation repeats on every rep, but the two visible numbers don't add up to the time shown (likely to confuse some users, non-blocking). The session-screen semantics label `3 중 2번째` reads a little terse (non-blocking).

**Verdict**: APPROVED

## High-level view

The rename touches only display strings in `settings_screen.dart` and `session_screen.dart`. `grep -rn "박" lib` now matches only a code comment in `rep_theme.dart` ("박스"). The rep-count words (하나, 둘…) are unchanged. Ranges, defaults, reminder text and the section order are the same. The only layout change is the header turning into a baseline-aligned `Row` that holds the summary on the right.

The summary sums `beatCount` over `buildPlan(exercise, config).phases` and multiplies by `beatIntervalTenths`. It formats with `${t ~/ 10}.${t % 10}`, which gives exactly one decimal with no float artifacts. Because it reuses `buildPlan`, squat's preparation beats (`ceil(20 / tenths)`) are included automatically and track interval changes. The notes justify including them with correct line references. `enterPhase` arms `beatCount × interval` for the prep phase, and `handlePhaseElapsed` loops `(index + 1) % count` back into phase 0 after every rep.

On accessibility, the ratio rows now announce `{phase} 비율 {n}`, because the row label uses the tooltip prefix. Only the two ratio steppers pass a tooltip, so other rows keep labels such as `리듬 간격 1.0초`. The summary announces `비율 a 대 b, 1회 t초` as one node. The session beat indicator shows `2 / 3` and announces `3 중 2번째`.

The tests cover every scenario in the brief, including live updates from both the interval and ratio steppers. The squat case asserts 6.0 instead of the brief's base figure of 4.0. That is consistent with the decision the brief allowed when backed by evidence. The commit contains only the two UI files, three test files, notes.md and the screenshot. The unrelated `.agents/tasks/*` files stayed uncommitted.

<details>
<summary>Issues (2)</summary>

1. **Squat summary arithmetic is hidden from the user** — `3 : 1 · 1회 6.0초` doesn't reconcile with the visible ratio, because the prep phase isn't shown in it (likely). Consider adding a hint (e.g. "준비 포함") or confirm with the user that the hidden prep time is fine. Non-blocking.
2. **Beat-indicator semantics phrasing** — `3 중 2번째` is understandable but terse (possible). Something like `총 3 중 2번째` would read more naturally. Non-blocking polish.

</details>

<details><summary>Details</summary>

### Per-rep duration and the breathingPreparation decision

```dart
final beats = buildPlan(exercise, config)
    .phases.fold<int>(0, (sum, p) => sum + p.beatCount);
final tenths = config.beatIntervalTenths * beats;
final seconds = '${tenths ~/ 10}.${tenths % 10}';
```

The values check out against the brief. 1.0 s × 3 gives 3.0, 0.8 s × 3 gives 2.4, and squat at 1.0 s gives 1.0 × (2 + 3 + 1) = 6.0. The screenshot's leg curl 0.5 s × (1 + 5) = 3.0 also matches. At intervals that don't divide 2.0 s, the prep rounds up (0.3 s → 7 beats → 2.1 s), and the summary reflects that exactly because it uses the same `buildPlan` result native runs.

Including prep was verified, not just taken from the notes. In `AppDelegate.swift`, `enterPhase` arms `phase.beatCount × intervalNs` for every phase. The non-preview path ends with `enterPhase((currentPhaseIndex + 1) % plan.phases.count, …)`, so phase 0 (bracing) runs again before each rep. `anchor(after:)` only re-anchors on lateness and adds no fixed gap. Per-rep time is therefore deterministic.

The UX side effect is the squat mismatch in Issue 1: the visible numbers are 3 and 1, but the time is 6.0 s (likely confusing). The brief accepted this trade-off when backed by evidence, so it isn't blocking.

### Accessibility labels

`_StepperSetting` now builds its row label as `'$prefix ${format(value)}'`, where `prefix = tooltip ?? label`. Without the prefix change, a bare-number row would have announced only "다리 접기 1". The −/＋ tooltips also read `{phase} 비율 줄이기/늘리기`. On the session screen, `3 중 2번째` replaces `3박 중 2박째`. It works, but see Issue 2.

### Tests

The new `ratio summary` group covers all four scenarios in the brief: default 1:2 (text and semantics), interval 0.8 set directly, interval 0.8 reached by stepping, squat default, and ratio stepper live updates (2:2 → 4.0, 2:1 → 3.0). Existing tests were updated for the new strings. Not tested: the summary layout at large text scale on narrow screens. The existing small-screen/large-text overflow test still passes, which covers that risk in part.

</details>

<details>
<summary>File map</summary>

- `lib/ui/settings_screen.dart` — new strings, `_RatioSummary`, header row, stepper semantics prefix
- `lib/ui/session_screen.dart` — neutral beat indicator text and semantics
- `test/app_test.dart` — updated strings, new ratio summary group
- `test/ring_reverse_test.dart`, `test/settings_scroll_test.dart` — updated strings and labels
- `.agents/tasks/ratio-naming/notes.md`, `settings-ratio.png` — verification record

Full diff: `git show 89e26bc`

</details>
