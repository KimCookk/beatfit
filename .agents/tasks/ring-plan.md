# Implementation Plan — Session ring → neon-glow + neumorphic-depth dial

Scope: re-implement the contraction/release circular progress dial in
`session_screen.dart` as a sophisticated **neon lime glow + subtle neumorphic
depth** dial. Visual-design quality is the whole point: a thick rounded
gradient arc that glows on the dark background, a recessed outer track groove,
and a dark inner disc with a soft inner shadow and an edge highlight ring so
the number appears to float on a raised/sunken dial. Nothing about timing,
phase gating, native code, settings, routing, or the 0.5s logic changes.

This plan is one implement-review loop (a single coherent concern). It is NOT
decomposed into FEAT artifacts.

## What I read (grounding)

- `lib/ui/session_screen.dart` — the current dial: `_PhaseLayout` wraps the
  number in `SizedBox(height: 260)` → `Stack` → `Center(SizedBox(width/height:
  RepTheme.ringDiameter=260) → _PhaseProgressRing)`. `_PhaseProgressRing`
  (StatefulWidget) owns the `AnimationController`, restarts from 0% on a new
  `phaseKey`, only advances while `active`, and paints via `_RingPainter`
  (CustomPaint keyed `ValueKey('phase-progress-ring')`). `_RingPainter`
  currently draws a flat track circle + one `drawArc` with a `SweepGradient`
  (`GradientRotation(-π/2)`, `StrokeCap.round`, `strokeWidth=5`).
- `lib/ui/rep_theme.dart` — tokens: `background=0xFF0E100F`, `panel=0xFF1B1E1D`,
  `border=0xFF303431`, `accent=0xFFC7F24B`, `ringGradientStart=0xFFEDFFB0`,
  `ringGradientEnd=0xFF5E7D12`, `ringTrack=0x33FFFFFF`, `ringStrokeWidth=5.0`,
  `ringDiameter=260.0`.
- `lib/workout.dart` — `WorkoutState.phaseSeconds` (double, animation-length
  source). Not modified.
- `test/app_test.dart` — the only ring assertions are: the ring `CustomPaint`
  exists under key `phase-progress-ring` during contraction/release; its
  `(painter as dynamic).progress` is `>0` mid-animation and `0` while paused;
  the ring is absent (`findsNothing`) during preparation; plus a 320×568 /
  1.6× text-scale no-overflow layout test. **No test asserts stroke width,
  diameter, colors, glow, or disc** — so the painter's public field name
  `progress` and the `phase-progress-ring` key must be preserved, but visual
  internals are free to change.
- Build base: Flutter 3.44.4 / Dart 3.12.2 via `fvm` (`.fvmrc` → `3.44.4`).
  Commands from README: `fvm flutter pub get`, `fvm dart format lib test`,
  `fvm flutter analyze`, `fvm flutter test`, `fvm flutter run`. No AGENTS.md /
  CONTRIBUTING / `.kiro/steering` exist — README is the only process doc.

## Pre-existing working-tree state (coder must know)

The tree is NOT a clean committed base. `git status` shows uncommitted edits to
`lib/ui/rep_theme.dart` (gradient tokens already nudged to
`ringGradientStart=0xFFEDFFB0` / `ringGradientEnd=0xFF5E7D12`) and to
`.agents/tasks/ring-review.md`. Build on top of the current working-tree file
contents (that is what `session_screen.dart`/`rep_theme.dart` show today) — do
not `git stash`/revert. These gradient values are the agreed lime family and
should be reused/extended, not reverted.

Two known pre-existing test failures are environment-driven, NOT caused by this
work, and were failing before on the clean base (`126cc94`): `audio failure
returns to setup and allows a retry` and `preview, start, interruption, resume
and stop preserve settings` (hit-test/viewport in the sandbox). Treat those two
as the accepted baseline; every other test — especially the ring test and the
small-screen overflow test — must stay green.

## Design decisions (made here, grounded in the code)

1. **Glow = `MaskFilter.blur` on a stroked arc layer (not multi-stroke
   stacking).** Draw the arc twice on the same path: first a blurred "glow"
   paint (`maskFilter = MaskFilter.blur(BlurStyle.normal, glowSigma)`, lime
   color at reduced alpha, slightly thicker than the core stroke), then the
   crisp gradient core arc on top. Rationale: a single `MaskFilter.blur` gives a
   smooth, controllable halo in one cheap pass and reads as real light bloom;
   hand-stacking N translucent strokes is more code, banding-prone, and harder
   to tune. One blur layer (optionally a second, wider+fainter layer for a soft
   outer bloom) keeps it "은은하게, 과하지 않게."

2. **Inner-disc depth = `RadialGradient` fill + an edge highlight ring (not a
   blur layer).** Fill the center disc with a `RadialGradient` from a slightly
   lighter center to a darker rim (dark neumorphic bowl), then stroke a thin
   bright-at-top edge-highlight ring (a `SweepGradient` or a top-biased
   gradient alpha) just inside the disc edge to simulate a raised lip. Rationale:
   `RadialGradient` is resolution-independent, crisp, and cheap, and it composes
   predictably under the number text; an extra blurred shadow sublayer is harder
   to confine inside the disc and risks muddying the number. If a soft inner
   shadow is wanted beyond the radial darkening, add it as a second inner
   `RadialGradient` ring (transparent center → translucent black rim) rather
   than a `MaskFilter.blur`, keeping everything inside the clipped disc.

3. **Outer track = recessed groove via two concentric strokes.** Keep a base
   track stroke near `ringTrack` tone but render it as a shallow groove: a
   slightly darker/wider "shadow" stroke offset-free underneath plus the
   existing light track on top at the arc radius, so the unfilled portion looks
   gently sunken. Keep it subtle — this is a groove hint, not a heavy bevel.

4. **Dimensions — grow the stroke, keep the dial inside ~402pt width.**
   - Core arc `strokeWidth` → **16.0** (new token `ringStrokeWidth=16.0`,
     within the 14–20 guidance). Glow stroke ≈ core + ~6 (≈22) and the blur
     sigma adds further visual spread.
   - **`ringDiameter` stays 260.0**, but the painter must inset the drawn circle
     so the thick stroke **and** the glow blur fit inside the 260×260 box
     without clipping. Compute `radius = (size.shortestSide - maxVisualStroke)
     / 2` where `maxVisualStroke` accounts for the glow stroke width **plus**
     ~`3*glowSigma` of blur spread (new token, e.g. `ringGlowPadding`). This is
     the key correctness point: the blur extends beyond the stroke, so radius
     must shrink enough that `radius + maxVisualStroke/2 + blurSpread ≤
     size.shortestSide/2`.
   - Because the blur can still bleed to the very edge of the CustomPaint box,
     **widen the hosting `SizedBox` to `RepTheme.ringDiameter +
     RepTheme.ringGlowPadding*2`** (≈ 260 + ~36 = ~296) so the glow halo is not
     hard-clipped by the SizedBox bounds, while the *drawn circle* stays at the
     260 visual diameter. 296pt centered in the ~402pt column still leaves
     ~53pt per side — no horizontal clipping on iPhone 17 Pro. Keep the number
     `SizedBox(height: 260)` slot; if the widened ring box needs more vertical
     room, bump that slot to match the widened ring box height (same value as
     the ring box) so the Stack never clips the halo. Verify via the small-
     screen overflow test (320×568).
   - The inner disc diameter = arc inner edge minus a small gap (e.g.
     `ringDiameter - coreStroke*2 - innerGap`), a new `ringDiscDiameter`-style
     derivation or token, sized so the 140px number (bounded to `width*0.6` and
     `FittedBox` scale-down) sits comfortably within it.

5. **Gradient alignment unchanged: 12 o'clock start.** Keep the arc `startAngle
   = -π/2` and the `SweepGradient` with `transform: GradientRotation(-π/2)` so
   the bright lime stop leads at 12 o'clock and flows to the deep lime toward
   the arc head as progress grows. `StrokeCap.round` preserved. Sweep stays
   `2π * progress`.

6. **Painter inputs.** `_RingPainter` keeps the `progress` field name (tests
   read it). Thread the new visual tokens either as painter fields read from
   `RepTheme` or by having the painter read `RepTheme` constants directly
   (consistent with how it already reads the gradient). Preserve the
   `shouldRepaint` contract: repaint when `progress` changes (and any field that
   actually varies frame-to-frame). Keep `if (progress <= 0) return;` for the
   arc so the paused/0% state shows only track + disc (the test asserts
   `progress == 0` while paused, and the disc/track must still render).

## New tokens to add in `rep_theme.dart`

All lime-family, dark-bg friendly, discretionary but documented with a short
Korean comment each:
- `ringStrokeWidth` → change `5.0` to `16.0` (thick rounded core stroke).
- `ringGlowColor` — lime glow tint (e.g. `accent` or `ringGradientStart` at
  partial alpha; the alpha can be applied in the painter).
- `ringGlowSigma` (double, e.g. `9.0`) — `MaskFilter.blur` sigma for the halo.
- `ringGlowStrokeWidth` (double, e.g. `22.0`) — blurred glow stroke width.
- `ringGlowPadding` (double, e.g. `18.0`) — extra box padding + radius inset so
  the halo isn't clipped.
- `ringDiscColorCenter` / `ringDiscColorEdge` — radial-gradient stops for the
  dark inner disc (e.g. a touch lighter than `panel` at center → darker than
  `background` at rim).
- `ringDiscHighlight` — edge highlight ring color (subtle light, low alpha).
- (Optional) `ringGrooveColor` — darker groove shadow stroke under the track.
Keep `ringDiameter=260.0`, `ringTrack`, `ringGradientStart/End`, `accent`.

---

- [ ] 1. Add the new dial tokens to `lib/ui/rep_theme.dart`.
      Change `ringStrokeWidth` to `16.0`; add `ringGlowColor`, `ringGlowSigma`,
      `ringGlowStrokeWidth`, `ringGlowPadding`, `ringDiscColorCenter`,
      `ringDiscColorEdge`, `ringDiscHighlight`, and (optional) `ringGrooveColor`,
      each with a one-line Korean comment. Keep existing ring tokens and the
      agreed `ringGradientStart=0xFFEDFFB0` / `ringGradientEnd=0xFF5E7D12`.
      Files: `lib/ui/rep_theme.dart`
      Verify: `fvm flutter analyze lib/ui/rep_theme.dart` — no errors (new
      constants compile; unused-until-step-2 is expected and cleared by step 4).

- [ ] 2. Widen the ring host box in `_PhaseLayout` so the glow halo is not
      clipped, and keep the number slot in sync.
      In `_PhaseLayout.build`, change the ring `SizedBox(width/height:
      RepTheme.ringDiameter)` to `RepTheme.ringDiameter +
      RepTheme.ringGlowPadding * 2`, and set the number-block `SizedBox(height:
      260)` to the same widened value so the Stack never hard-clips the halo.
      Do not change the number `TextStyle`, the `width*0.6` bound, the
      `FittedBox`, the unit `Positioned`, the label/helper spacing, or any of
      `ringActive`/`ringPhaseKey`/`ringDuration` wiring.
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter test test/app_test.dart -n "small screen"` — the
      320×568 / 1.6× overflow test passes with no layout exception.

- [ ] 3. Re-implement `_RingPainter.paint` as the neon-glow + neumorphic dial.
      In painting order: (a) draw the dark inner disc with a `RadialGradient`
      (`ringDiscColorCenter`→`ringDiscColorEdge`) filling the disc circle, then
      a thin edge-highlight stroke (`ringDiscHighlight`) just inside the disc
      edge; optionally an inner-shadow `RadialGradient` ring (transparent→
      translucent black) for added depth. (b) draw the recessed outer track:
      an optional wider darker groove stroke (`ringGrooveColor`) under the light
      `ringTrack` stroke at the arc radius. (c) if `progress > 0`, draw the glow
      arc first — `Paint()..style=stroke..strokeWidth=ringGlowStrokeWidth
      ..strokeCap=round..color=ringGlowColor(reduced alpha)..maskFilter=
      MaskFilter.blur(BlurStyle.normal, ringGlowSigma)` — then the crisp core
      arc with the existing `SweepGradient(GradientRotation(-π/2))`,
      `strokeWidth=ringStrokeWidth(16)`, `StrokeCap.round`, `startAngle=-π/2`,
      sweep `2π*progress`. Compute `radius` by insetting for the glow:
      `radius = (size.shortestSide - ringGlowStrokeWidth)/2 - ringGlowSigma*3`
      (or equivalent) so neither thick stroke nor blur clips. Keep the
      `progress` field and the `phase-progress-ring` `ValueKey` on the
      CustomPaint. Update `shouldRepaint` to compare `progress` (and any other
      field that varies).
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter test test/app_test.dart -n "progress ring is active"`
      — ring present and `progress>0` mid-contraction, absent in preparation,
      `progress==0` while paused. The two known env-failing tests are unrelated.

- [ ] 4. Format, analyze, and run the full suite.
      `fvm dart format lib test`, then `fvm flutter analyze`, then
      `fvm flutter test`.
      Files: (formatting only on files touched above)
      Verify: `fvm flutter analyze` prints "No issues found!" (no unused-field
      warnings for the new tokens). `fvm flutter test` shows only the two
      documented pre-existing env failures (`audio failure…`, `preview, start,
      interruption…`) and every other test green — the ring test and the
      small-screen overflow test must pass.

- [ ] 5. Capture the dial visually with a temporary debug harness, review,
      then remove the harness.
      Because the ring only renders during a native-driven contraction/release
      session (not reachable from a static simulator launch), add a **temporary**
      widget test at `test/ring_capture_test.dart` that pumps `_PhaseProgressRing`
      (or the `_PhaseLayout` number block) with `active: true` and a fixed
      progress, inside a 402×874 dark surface, and writes a PNG via
      `tester.binding` golden/`RepaintBoundary` capture (e.g. toImage →
      `File('.agents/tasks/ring-capture.png').writeAsBytes(pngBytes)`) at a few
      progress values (e.g. 0.0, 0.33, 0.66, 1.0). Note: `_PhaseProgressRing` /
      `_RingPainter` are private to `session_screen.dart`; the harness can
      instead render the public `RepSessionScreen` with a `FakeWorkout`-style
      running state (pattern in `test/app_test.dart`) to exercise the real dial.
      Run `fvm flutter test test/ring_capture_test.dart`, open the PNG(s), and
      confirm: thick rounded lime arc, visible-but-subtle glow halo, dark
      recessed disc with edge highlight, gradient flowing from 12 o'clock, no
      clipping at the box edges. If the look is off, iterate on tokens (step 1)
      and the painter (step 3) and re-capture. Alternative if capture is blocked
      in-sandbox: `fvm flutter run -d 8E39496F-78DB-4BF8-9592-E3A4C56417D2`
      (booted iPhone 17 Pro sim) and screenshot a running session — but the
      widget-test capture is preferred since it reaches the dial deterministically.
      Files: `test/ring_capture_test.dart` (TEMPORARY — delete before done),
      `.agents/tasks/ring-capture*.png` (scratch artifacts — NOTE `.agents/`
      is NOT gitignored, so these PNGs appear in `git status`; delete them in
      step 6, or write them to a path you are sure stays out of the commit and
      never `git add` them)
      Verify: capture PNG(s) produced and visually confirmed against the design
      goals above.

- [ ] 6. Remove the temporary harness and re-run the clean suite.
      Delete `test/ring_capture_test.dart` (and any debug-only scaffolding added
      for capture). Re-run `fvm dart format lib test`, `fvm flutter analyze`,
      `fvm flutter test`.
      Files: delete `test/ring_capture_test.dart`
      Verify: `fvm flutter analyze` → "No issues found!"; `fvm flutter test`
      shows only the two documented pre-existing env failures and all else green;
      no temporary capture code remains (`git status` shows only the intended
      `lib/` + `rep_theme.dart` edits plus the plan/artifacts).

## Preserved (must not change)

- Ring timing/restart rules: `ringActive` only on contraction/release when not
  paused; length = `state.phaseSeconds`; restart from 0% on a new
  `ringPhaseKey='${state.phase}-${state.count}'`; `showRing=false` early return
  for preparation/prep-pause; 0% on 운동 멈춤.
- Contraction/release unified lime (no per-phase color split).
- Native code, settings screen, routing, 0.5s half-second logic, pause/resume
  branching, the shared `_PhaseLayout` structure, and overall screen layout
  consistency.
- The `progress` field name on the painter and the `phase-progress-ring`
  `ValueKey` (consumed by `test/app_test.dart`).

## Which tests to update

- No existing test needs its assertions changed; they assert ring presence,
  painter `progress`, and no-overflow — all still hold. Steps 2–4 run them as
  regression guards.
- A temporary capture test (step 5) is added and then deleted (step 6). It is
  not part of the committed suite.
- If a reviewer later wants a permanent visual regression guard, a golden test
  would be additive and out of this task's scope.

## Assumptions

- Exact glow sigma / stroke / disc colors are design-discretionary; the token
  values above are starting points to tune during the step-5 capture loop,
  staying lime and "은은하게" per the brief.
- `.agents/` is outside the committed app code but is NOT gitignored, so any
  capture PNG written there shows in `git status` — it must be deleted in step 6
  and never staged. The only committed changes are `lib/ui/rep_theme.dart` and
  `lib/ui/session_screen.dart`.

## Verification (recorded for the reviewer)

### Iteration 2 (this pass) — re-capture the rendered dial

`ring-review.json` from iteration 1 returned `verdict: CHANGES_REQUESTED` with a
**single finding**: the neon-glow dial's code (criteria d timing/gating/restart
and e scope/tokens/no-leftover-harness) was sound, but **no rendered capture of
the dial survived on disk**, so the visual criteria (a thick rounded lime arc +
glow, b neumorphic disc depth + number contrast, c no clipping at ~402pt) could
not be judged against pixels — which the task forbids approving on code-reading
alone. The code was therefore **not changed** this pass (HEAD `338937d` already
satisfies d/e); the only work was producing a durable, reviewable render.

- **No code change**: `git diff 338937d -- lib/` is empty. `lib/ui/rep_theme.dart`
  and `lib/ui/session_screen.dart` are untouched from the reviewed commit.
- **Capture method (deterministic, repeatable)**: a temporary debug entrypoint
  `lib/main_ring_debug.dart` rendered the real `RepSessionScreen` with a fixed
  running contraction state (`status: running`, `count: 7`,
  `phase: 'contraction'`, `phaseSeconds: 20`) — the actual production dial, not
  a mock. Ran it on the booted iPhone 17 Pro sim
  (`8E39496F-78DB-4BF8-9592-E3A4C56417D2`) via
  `fvm flutter run -d … -t lib/main_ring_debug.dart` (Xcode build done 11.3s,
  installed + launched), then `xcrun simctl io … screenshot`. The widget-test
  `toImage` path is still blocked by the `MaskFilter.blur` layer in the
  headless rasterizer, so the simulator screenshot (the task's sanctioned
  fallback) was used. The temporary entrypoint was **deleted before commit**
  (`grep main_ring_debug lib test` → none; `git status` shows no harness).
- **Surviving reviewable artifacts** (committed under `.agents/tasks/`, a stable
  reviewable path — `.agents/` is not gitignored):
  - `.agents/tasks/ring-capture-partial.png` (1206×2622) — arc at ~20% sweep.
    The most diagnostic frame: round-cap arc head, bright→deep lime gradient
    from the 12 o'clock start, lime glow bloom on the filled portion, the dark
    recessed groove track on the unfilled portion, and the neumorphic inner disc
    (radial bowl + inner-shadow + edge-highlight lip) all distinctly visible.
  - `.agents/tasks/ring-capture-full.png` (1206×2622) — arc near 100%, showing
    the full gradient span and the complete glow halo wrapping the whole ring.
- **Visual confirmation against pixels** (both captures opened and inspected):
  - **(a) Thickness + glow**: bold ~16pt rounded arc (`StrokeCap.round` head
    clearly rounded), with a smooth lime neon halo — prominent but not banded,
    not clipped at the box edges.
  - **(a) Gradient contrast**: bright fluorescent lime (`ringGradientStart
    0xFFEDFFB0`) leads at the 12 o'clock start and flows to deep olive
    (`ringGradientEnd 0xFF5E7D12`) toward the arc head — strong, legible.
  - **(b) Disc depth + number contrast**: the inner disc reads as a recessed
    neumorphic bowl (center→rim darkening, inner-shadow ring, top-biased
    edge-highlight lip); the tabular white "7" stays crisp and high-contrast —
    the depth effects do not obscure or dim it.
  - **(c) No clipping**: the glow halo + groove sit well inside ~402pt logical
    width with wide side margins; label row / number / `회` unit / helper
    vertical rhythm preserved.
- **Static analysis** (re-run this pass): `fvm dart format lib test` →
  "Formatted 7 files (0 changed)"; `fvm flutter analyze` → **"No issues
  found!"**.
- **Tests** (re-run this pass): `fvm flutter test` → **+9 -2**. The two failures
  are exactly the documented pre-existing env-driven hit-test/viewport tests
  (`audio failure returns to setup and allows a retry`, `preview, start,
  interruption, resume and stop preserve settings`). The ring-active test and
  the `small screen … without overflow` test both pass.

### Iteration 1 — initial neon-glow implementation

Flutter 3.44.4 via fvm. Iteration note: `ring-review.json` existed with
`verdict: APPROVED` and **zero findings** (its `reviewDoc` reviews the prior
enlarge/lime-sweep commit `65fd71b`, not this neon-glow redesign). Nothing to
fix from review, so the neon-glow + neumorphic dial was implemented fresh per
this plan on top of the current working tree.

- **Static analysis**: `fvm dart format lib test` → "Formatted 7 files (0
  changed)". `fvm flutter analyze` → **"No issues found!"** — every new
  `rep_theme.dart` token is consumed by the painter/layout, so no
  unused-constant/variable warnings.
- **Tests**: `fvm flutter test` → **+9 -2**. The two failures are the
  documented pre-existing environment-driven hit-test/viewport tests
  (`audio failure returns to setup and allows a retry`,
  `preview, start, interruption, resume and stop preserve settings`) that fail
  identically on the clean base `126cc94`. The ring-active test
  (`progress ring is active during contraction and idle otherwise` — asserts
  painter `progress` > 0 mid-contraction, ring absent in preparation,
  `progress == 0` while paused via the preserved `phase-progress-ring` key +
  `progress` field) and the `small screen … without overflow` test (320×568,
  1.6× text scale, now with the widened 296pt ring/number slot) both pass. No
  existing test assertions needed changing.
- **iOS simulator build/run**: `fvm flutter run -d
  8E39496F-78DB-4BF8-9592-E3A4C56417D2` (iPhone 17 Pro, already booted) →
  "Xcode build done. 21.4s", synced and launched successfully. Build/install/
  run confirmed on the simulator.
- **Visual capture (육안 확인)**: the preferred widget-test `toImage` capture
  was **blocked in this sandbox** — `RenderRepaintBoundary.toImage` hangs in the
  headless `flutter test` rasterizer when the layer tree contains the
  `MaskFilter.blur` glow (0-byte PNG, never completes). Fallback per the task:
  a **temporary** debug entrypoint `lib/main_ring_debug.dart` rendered
  `RepSessionScreen` with a fixed running contraction state (`count 7`,
  `phaseSeconds 20`) on the booted iPhone 17 Pro sim, then
  `xcrun simctl io … screenshot` captured `/tmp/ring-sim.png` (1206×2622).
  The temporary entrypoint and all scratch PNGs were deleted before committing
  (`git status` shows only `lib/ui/*.dart` + the plan/review docs). Confirmed in
  the capture:
  - **Thickness**: a bold 16pt rounded arc (`StrokeCap.round` ends visible), far
    heavier than the old 5pt hairline.
  - **Glow visibility**: a clear lime neon halo blooms around the arc on the
    dark background — prominent but smooth (single `MaskFilter.blur`, sigma 9),
    no banding, not clipped at the box edges.
  - **Gradient contrast**: bright fluorescent lime (`ringGradientStart
    0xFFEDFFB0`) leads at the 12 o'clock start and flows to the deep olive
    (`ringGradientEnd 0xFF5E7D12`) toward the arc head — strong, legible
    bright→deep transition.
  - **Disc depth**: the dark inner disc reads as a recessed neumorphic bowl
    (radial center→rim darkening + soft inner-shadow ring + a subtle top-biased
    edge-highlight lip).
  - **Number legibility**: the tabular white "7" stays crisp and
    high-contrast against the disc — the depth effects do not obscure or dim it.
  - **No clipping**: the glow halo has ample margin on both sides at ~402pt
    logical width; label row / number / `회` unit / helper vertical rhythm
    preserved.
