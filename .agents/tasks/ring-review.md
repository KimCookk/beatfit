# Background progress-fill replaced with a centered circular ring

The session screen's contraction/release progress indicator was switched from a full-screen vertical gradient fill to a thin circular ring that wraps the large central count. The whole-screen `_PhaseProgressFill` front layer (a `Positioned.fill` with a bottom-to-top gradient) is gone; the background keeps its existing dark tone. The ring reuses the old animation machinery verbatim (same `active`/`color`/`phaseKey`/`duration` parameters, same controller lifecycle and restart rules) and only changes what `build` paints. This addresses the user's complaint that the full-fill animation was visually dizzying.

Watch for: nothing blocking. The ring's active-gating is re-expressed differently from the old fill but resolves to equivalent behavior (confirmed). Two pre-existing environment-driven test failures remain and are documented as not-new (confirmed via clean-tree comparison in the coder's notes).

**Verdict**: APPROVED

## High-level view

The removal is complete and surgical. The front `Positioned.fill` fill layer is deleted from the session `Stack`, and the `_PhaseProgressFill` widget plus its gradient `build` are gone — replaced by `_PhaseProgressRing` and a `_RingPainter`. The dark background and the glow-image placement are untouched.

The ring lives inside the number block's `Stack`, behind the central count (`Center` number drawn after the ring, so it stays on top). It's constrained to a fixed 200pt box centered on the number, so it wraps the count without disturbing the `_PhaseLayout` label/number/helper structure or the `FittedBox` legibility handling.

Active-gating is preserved in behavior but restructured. Preparation (including prep-pause) returns early from `_phaseView` into the number-only layout with `showRing=false`, so the ring widget never renders there. For contraction/release the ring renders with `ringActive = !_paused && (contraction||release)`, meaning the paused "운동 멈춤" state shows the track at 0%. This matches the old fill's effective behavior.

Color mapping, phase length, and restart-from-0% are carried over unchanged from the fill: lime `contractionFill` / teal `releaseFill`, `duration` from `state.phaseSeconds`, and a controller reset whenever a new `phaseKey` arrives while active. The unused `fillMaxOpacity` constant was removed and replaced with `ringTrack`/`ringStrokeWidth`/`ringDiameter`; the coder reports analyze is clean. The test was renamed and rewritten to read the painter's `progress` and to assert ring absence in preparation. No native code, settings, routing, 0.5s logic, or pause/resume branch changed — the commit touches only the two UI files and the test (plus plan.md).

<details>
<summary>Issues (0)</summary>

No blocking or non-blocking issues surfaced. The change is complete and behavior-preserving across all reviewed criteria.

</details>

<details>
<summary>Details</summary>

### Fill layer fully removed, background untouched

The `Positioned.fill(child: _PhaseProgressFill(...))` that sat at the bottom of the session `Stack` is deleted (confirmed in the diff — the entire z-bottom block including the vertical-gradient `DecoratedBox` is removed). The `_PhaseProgressFill` class, its `FractionallySizedBox`/`Align`/`LinearGradient` `build`, and the `fillMaxOpacity` token are all gone. Nothing in the diff adds a replacement full-screen layer; the glow `Positioned` and the dark scaffold background are left as-is. Criterion (a) is satisfied (confirmed).

### Ring placement and layout safety

The ring is placed as the first child of the number block's `Stack` (now `alignment: Alignment.center`), inside a `Center` → fixed 200pt `SizedBox`, with the central count `Center` drawn after it so the number renders on top. The number block keeps its `height: 170`, so a 200pt ring clears it without overlap, and the `FittedBox(scaleDown)` number shrinks inside the ring. The label row and helper line are unchanged. Criterion (b) layout/legibility is satisfied (confirmed).

For active-gating, the old fill carried an explicit `!_inPreparationContext` term because it was mounted unconditionally at the `Stack` root. The ring instead relies on structural gating: `_phaseView` returns early for `_inPreparationContext` (both plain preparation and prep-pause) into a `_PhaseLayout` with `showRing=false`, so no ring widget exists in preparation at all. For the remaining contraction/release path, `ringActive = !_paused && (contraction||release)` keeps the ring at 0% during the paused "운동 멈춤" state. The two formulations are behaviorally equivalent, and the test asserts both facts directly: ring widget absent under `preparing`, and `progress == 0` under `paused` with `phase: contraction`. Criterion (b) active/inactive gating is satisfied (confirmed).

### Color, phase length, and restart rules carried over

`ringColor = _release ? RepTheme.releaseFill : RepTheme.contractionFill` reproduces the old fill's lime/teal mapping (confirmed). `ringDuration` is the same `(state.phaseSeconds * 1000).round().clamp(300, 60000)` expression moved verbatim from the fill. `ringPhaseKey = '${state.phase}-${state.count}'` is unchanged, and `_PhaseProgressRingState` keeps the identical `initState`/`didUpdateWidget` logic — reset→forward on a new `phaseKey` or on transitioning into active, stop when inactive. `_RingPainter` draws the arc from `-π/2` clockwise with `sweep = 2π × progress` and `StrokeCap.round`, with `progress = active ? controller.value : 0`, so a new phase restarts the arc from 0%. Criterion (c) is satisfied (confirmed).

### Constant cleanup and test update

`fillMaxOpacity` is removed and three ring tokens (`ringTrack = 0x33FFFFFF`, `ringStrokeWidth = 5.0`, `ringDiameter = 200.0`) are added; `contractionFill`/`releaseFill` comments were updated to "ring 진행 색". The coder's notes record `flutter analyze` → "No issues found!" with no unused constants/imports. The test was renamed to `'progress ring is active during contraction and idle otherwise'`, dropped the `FractionallySizedBox.heightFactor` helper, and now reads the painter's `progress` via a `ValueKey('phase-progress-ring')` lookup, plus a `findsNothing` assertion for preparation. Reading `(paint.painter as dynamic).progress` is a reasonable workaround for the private painter type and is confined to the test. Criterion (d) is satisfied (confirmed).

The coder reports `flutter test` at `+9 -2`, with the two failures (`audio failure returns to setup...`, `preview, start, interruption, resume and stop preserve settings`) reproducing identically on the stashed clean tree at `f135ec1` — environment-driven (hit-test/viewport, loopback socket limits per README), not a regression from this change. This matches the plan's documented test limitations; no re-run performed, as instructed (confirmed from evidence).

### Scope containment

`git diff HEAD~1 --name-only` shows only `lib/ui/rep_theme.dart`, `lib/ui/session_screen.dart`, `test/app_test.dart`, and `.agents/tasks/plan.md`. No iOS/Android native files, no settings/routing, no 0.5s encoding, and no pause/resume branch are touched. `workout.dart` is unchanged; `phaseSeconds` is still consumed the same way. Criterion (e) is satisfied (confirmed).

</details>

<details>
<summary>File map</summary>

- `lib/ui/rep_theme.dart` — removed `fillMaxOpacity`; added `ringTrack`/`ringStrokeWidth`/`ringDiameter`; relabeled fill-color comments as ring colors.
- `lib/ui/session_screen.dart` — deleted the full-screen `_PhaseProgressFill` layer and widget; added `_PhaseProgressRing` + `_RingPainter`; wired ring params through `_PhaseLayout` with a `showRing` gate.
- `test/app_test.dart` — renamed the progress test; reads painter `progress` via `ValueKey`; asserts ring absence in preparation and 0% when paused.
- `.agents/tasks/plan.md` — implementation plan and verification record.

Full diff: `git diff HEAD~1` (commit `126cc94`).

</details>
