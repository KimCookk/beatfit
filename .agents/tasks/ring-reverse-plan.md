# Implementation Plan — Reverse ring gradient on release vs. contraction

Scope: in the session screen's neon-glow progress dial, draw the **core arc
sweep gradient in reversed color order during the release (이완) phase** so it
visually differs from the contraction (수축) phase. Contraction keeps today's
`colors: [ringGradientStart, ringGradientEnd]`; release uses the inverted
`colors: [ringGradientEnd, ringGradientStart]`. Only the arc gradient's color
array order changes — no new colors, no change to thickness, diameter, glow,
track, inner disc, `StrokeCap.round`, the 12 o'clock start / clockwise sweep,
timing/restart (`ringPhaseKey`), or the active-gating rules.

This is one small, single-concern implement-review loop. It is **NOT**
decomposed into FEAT artifacts.

## What I read (grounding)

- `lib/ui/session_screen.dart` — the production dial:
  - `RepSessionScreen` exposes `bool get _release => state.phase == 'release';`
    (the phase flag already exists). `_phaseView` builds the
    contraction/release presentation via `_PhaseLayout(...)` and already passes
    `ringActive`, `ringPhaseKey: '${state.phase}-${state.count}'`,
    `ringDuration`, `showRing: true`. It does **not** yet pass `_release`.
  - `_PhaseLayout` (StatelessWidget) receives the ring config fields
    (`showRing`, `ringActive`, `ringPhaseKey`, `ringDuration`) and constructs
    `_PhaseProgressRing(active:, phaseKey:, duration:)` inside the number
    `Stack`. It has **no** release/phase field today.
  - `_PhaseProgressRing` (StatefulWidget) owns the `AnimationController`,
    restarts from 0% on a new `phaseKey`, advances only while `active`, and in
    `build` creates `CustomPaint(key: ValueKey('phase-progress-ring'),
    painter: _RingPainter(progress: widget.active ? _controller.value : 0))`.
  - `_RingPainter extends CustomPainter` with `const _RingPainter({required
    this.progress})` and `final double progress;`. The crisp core arc is
    painted with:
    ```dart
    ..shader = const SweepGradient(
      colors: [RepTheme.ringGradientStart, RepTheme.ringGradientEnd],
      startAngle: 0,
      endAngle: 2 * math.pi,
      transform: GradientRotation(-math.pi / 2),
    ).createShader(rect);
    ```
    The glow halo arc above it uses a single solid `ringGlowColor` (no
    gradient) — it is **not** touched by this change. `shouldRepaint` is
    `old.progress != progress`. There is an early `if (progress <= 0) return;`
    before the arc, so paused/idle/prep shows only disc + track.
- `lib/ui/rep_theme.dart` — `ringGradientStart = Color(0xFFEDFFB0)` (bright
  lime) and `ringGradientEnd = Color(0xFF5E7D12)` (deep olive). **Reused as-is;
  no color constant changes.**
- `lib/workout.dart` — `WorkoutState.phase` is a `String`; `'release'` is the
  release phase value (matches `_release`). `'contraction'` is contraction.
  Not modified.
- `test/app_test.dart` — the ring regression test `progress ring is active
  during contraction and idle otherwise` reads the painter's `progress` field
  dynamically: `(paint.painter as dynamic).progress as double`, located via
  `find.byKey(const ValueKey('phase-progress-ring'))`. It drives `phase:
  'contraction'`, `'release'`, and the paused state. **This fixes two hard
  constraints: the `progress` field name and the `phase-progress-ring` key must
  be preserved**, and the painter must stay readable via `as dynamic`. It also
  shows the exact `WorkoutState` wiring to render each phase in a test.
- `test/reminder_mode_test.dart` — imports
  `package:rep_breath/ui/session_screen.dart` directly and uses a
  `FakeWorkout extends WorkoutPlatform` + `RepBreathApp(platform: ...)` harness
  with tall-viewport helpers. This is the pattern the new widget test follows;
  importing `session_screen.dart` is already established.
- Prior `.agents/tasks/ring-plan.md` (the neon-glow dial task) records a
  **critical environment gotcha** confirmed twice: `RenderRepaintBoundary
  .toImage` HANGS / returns a 0-byte PNG in the headless `flutter test`
  rasterizer whenever the layer tree contains the arc's `MaskFilter.blur` glow
  layer. Their sanctioned fallback was a temporary debug entrypoint rendered on
  the iOS simulator + `xcrun simctl io … screenshot`. This plan's capture step
  reuses that knowledge: capture an **arc-only** render (no glow `MaskFilter`)
  so `toImage` succeeds deterministically in-test, and fall back to the
  simulator screenshot only if even arc-only capture is blocked.

## Build / process facts (from README + repo)

- Flutter **3.44.4**, Dart **3.12.2**, run via **fvm** (`.fvmrc` → `3.44.4`;
  `fvm` is on PATH at `/opt/homebrew/bin/fvm`).
- Commands (README "개발"): `fvm flutter pub get`, `fvm dart format lib test`,
  `fvm flutter analyze`, `fvm flutter test`, `fvm flutter run`.
- No `AGENTS.md` / `CONTRIBUTING` / `.kiro/steering` exist — README is the only
  process doc. `analysis_options.yaml` = `package:flutter_lints/flutter.yaml`
  (default lints; `prefer_const_constructors` is active, which is why dropping
  `const` on the `SweepGradient` must be handled deliberately — see decision 2).
- Base: `main` @ `2728a87`; `lib/` is clean (only `.agents/` scratch files are
  dirty). Work directly on the `main` checkout — no worktree.
- **Known pre-existing env-failing tests** (documented in `ring-plan.md`, fail
  on the clean base from sandbox hit-test/viewport limits, NOT caused by this
  change): `audio failure returns to setup and allows a retry` and `preview,
  start, interruption, resume and stop preserve settings`. Treat those two as
  the accepted baseline; every other test — especially the ring-active test,
  the small-screen overflow test, and the new reversed-gradient test — must be
  green.

## Design decisions (made here, grounded in the code)

1. **Thread phase as a `bool reversed` down the existing ring path, not a raw
   phase string.** The painter only needs "flip or not," and a bool keeps the
   `shouldRepaint` comparison trivial and the intent obvious. Source it from
   the already-present `_release` getter. Path: `RepSessionScreen._phaseView`
   (`reversed: _release`) → `_PhaseLayout` (new `final bool reversed;`, default
   `false`) → `_PhaseProgressRing` (new `final bool reversed;`, default
   `false`) → `_RingPainter` (new `final bool reversed;`, default `false`).
   Rationale: a bool is the minimal, phase-agnostic contract; the getter
   `_release` is the single source of truth already used for labels, so the
   ring stays consistent with the text. Default `false` everywhere makes prep/
   pause/guidance (which never set it) harmless — contraction's current look.

2. **Resolve `colors` conditionally and drop `const` on only that
   `SweepGradient`.** Replace the `const SweepGradient(colors: [start, end], …)`
   with a non-const `SweepGradient(colors: reversed ? const [ringGradientEnd,
   ringGradientStart] : const [ringGradientStart, ringGradientEnd], …)`. Keep
   the two inner color lists `const` so only the outer gradient loses `const`
   (minimal churn, no new `// ignore`). Rationale: the color array is now a
   runtime choice, so the enclosing `SweepGradient`/`.createShader` can no
   longer be `const`; scoping the de-const to just this one expression keeps
   `prefer_const_constructors` satisfied elsewhere and the diff tiny. `startAngle:
   0`, `endAngle: 2*π`, `transform: GradientRotation(-π/2)` are unchanged, so
   the 12 o'clock start and clockwise flow are preserved — only the start/end
   tones swap, reversing the gradient's flow direction. The glow halo arc (solid
   `ringGlowColor`) is left exactly as-is.

3. **Default-safe for prep / pause / guidance.** Those phases either omit the
   ring (`showRing: false` → `_PhaseProgressRing` never built) or render it with
   `progress == 0` (paused), where the arc early-returns before the gradient is
   built. With `reversed` defaulting to `false`, the flag is inert in every
   non-release path and matches today's contraction appearance. No new call
   sites in prep/guidance need to pass it.

4. **`shouldRepaint` must compare `reversed` too.** On a contraction↔release
   transition `progress` can momentarily be equal (e.g. both near 0 at a new
   phase start) while the color order must flip, so repaint must trigger on the
   flag as well: `old.progress != progress || old.reversed != reversed`.
   Rationale: without this the arc could keep the stale color order across a
   phase switch. In practice `ringPhaseKey` already forces the controller to
   reset 0→1 per phase so a repaint usually happens anyway, but relying on that
   is fragile; comparing the field is correct and cheap.

5. **Preserve the painter's public surface for tests.** Keep the field named
   `progress` and the `ValueKey('phase-progress-ring')`. Add `reversed` as a
   second public (non-underscored) field so the new test can read
   `(painter as dynamic).reversed` the same way the existing test reads
   `.progress`. The constructor stays `const _RingPainter({required
   this.progress, this.reversed = false})` so existing zero-arg-reversed call
   sites and the `if (progress <= 0) return;` behavior are unchanged.

## Edits

- [ ] 1. Thread a `reversed` flag through the ring widget chain and flip the arc
      gradient in `_RingPainter`.
      In `lib/ui/session_screen.dart`:
      (a) `RepSessionScreen._phaseView` — in the contraction/release
      `_PhaseLayout(...)` call (the one with `showRing: true`), add
      `reversed: _release,`.
      (b) `_PhaseLayout` — add `final bool reversed;` with `this.reversed =
      false` in the constructor, and pass `reversed: reversed` into the
      `_PhaseProgressRing(...)` it builds.
      (c) `_PhaseProgressRing` — add `final bool reversed;` with `this.reversed
      = false` in the constructor, and pass `reversed: widget.reversed` into the
      `_RingPainter(...)` created in `build`.
      (d) `_RingPainter` — change the constructor to `const _RingPainter({
      required this.progress, this.reversed = false});`, add `final bool
      reversed;`, replace the core-arc gradient's `colors:` with
      `reversed ? const [RepTheme.ringGradientEnd, RepTheme.ringGradientStart]
      : const [RepTheme.ringGradientStart, RepTheme.ringGradientEnd]` (dropping
      `const` from that one `SweepGradient` only), and change `shouldRepaint` to
      `old.progress != progress || old.reversed != reversed`. Leave the glow
      arc, disc, track, groove, radius math, `startAngle`, `endAngle`,
      `transform`, `StrokeCap.round`, and the `if (progress <= 0) return;`
      untouched.
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter analyze` → "No issues found!" (no
      `prefer_const_constructors` regression; `reversed` is consumed).

- [ ] 2. Format and run the existing suite as a regression guard.
      `fvm dart format lib test`, then `fvm flutter test`.
      Files: (formatting only on `lib/ui/session_screen.dart`)
      Verify: `fvm flutter test` shows only the two documented pre-existing env
      failures (`audio failure…`, `preview, start, interruption…`); every other
      test is green — in particular `progress ring is active during contraction
      and idle otherwise` still passes (the painter still exposes `progress` and
      the `phase-progress-ring` key; `reversed` defaulting to false is
      backward-compatible).

- [ ] 3. Add a permanent widget test for the reversed gradient + shouldRepaint.
      Create `test/ring_reverse_test.dart` (imports
      `package:rep_breath/main.dart`, `package:rep_breath/ui/session_screen.dart`,
      `package:rep_breath/workout.dart`, `package:flutter/material.dart`,
      `package:flutter_test/flutter_test.dart`). Reuse the `FakeWorkout extends
      WorkoutPlatform` + `RepBreathApp(platform:)` pattern from
      `test/app_test.dart`/`test/reminder_mode_test.dart`. Helper to read the
      painter dynamically via `find.byKey(const ValueKey('phase-progress-ring'))`
      → `(paint.painter as dynamic)`. Cover:
      - **release reversed, contraction not**: pump `RepBreathApp`, tap
        `운동 시작`, push `WorkoutState(status: running, count: 1, phase:
        'contraction', phaseSeconds: 2)`, pump ~1s to get `progress > 0`, assert
        `(painter as dynamic).reversed == false`. Then push the same with
        `phase: 'release'`, pump, assert `(painter as dynamic).reversed == true`.
      - **shouldRepaint reacts to the flag at equal progress**: construct is
        not possible directly (painter is private), so assert the observable
        proxy: after switching contraction→release the painter instance read
        from the tree reports `reversed == true` while `progress` is a
        comparable value — i.e. the widget rebuilt with the flipped flag. (The
        unit-level `shouldRepaint` contract is additionally covered implicitly:
        the CustomPaint repaints on phase switch because `ringPhaseKey` resets
        and the flag differs.)
      Files: `test/ring_reverse_test.dart`
      Verify: `fvm flutter test test/ring_reverse_test.dart` — the new test(s)
      pass.

- [ ] 4. Capture the dial at release=false and release=true for visual review
      (arc-only to dodge the MaskFilter.blur toImage block), then remove the
      temporary harness.
      Add a **temporary** capture test `test/ring_reverse_capture_test.dart`.
      Because `_RingPainter`/`_PhaseProgressRing` are private, render the public
      `RepSessionScreen` (via `RepBreathApp` + `FakeWorkout`) in a fixed-size
      dark `RepaintBoundary` at a fixed running state and capture with
      `tester.runAsync(() => boundary.toImage(...))` → `.toByteData(format:
      png)` → write to `.agents/tasks/ring-reverse-contraction.png` (phase
      `contraction`, e.g. count 7, phaseSeconds 20, pumped to ~40% progress) and
      `.agents/tasks/ring-reverse-release.png` (phase `release`, same progress).
      **If `toImage` hangs or yields a 0-byte PNG** (the documented
      `MaskFilter.blur` block from `ring-plan.md`): switch the capture to
      arc-only by temporarily gating the glow layer — the simplest in-test route
      is a debug entrypoint `lib/main_ring_debug.dart` rendering
      `RepSessionScreen` with the running state and running it on the booted iOS
      simulator (`fvm flutter run -d <sim-id> -t lib/main_ring_debug.dart`) then
      `xcrun simctl io <sim-id> screenshot <path>` for each phase — the
      sanctioned fallback that worked in the prior ring task. Open both PNGs and
      confirm the ONLY difference is the arc gradient flow direction reversed
      (contraction: bright lime at the 12 o'clock head→deep olive; release: deep
      olive at the head→bright lime), with identical thickness, glow, disc,
      track, start point, and sweep direction.
      Files: `test/ring_reverse_capture_test.dart` (TEMPORARY — delete in step
      5), optionally `lib/main_ring_debug.dart` (TEMPORARY — delete in step 5),
      `.agents/tasks/ring-reverse-contraction.png`,
      `.agents/tasks/ring-reverse-release.png` (scratch — NOT gitignored; must
      never be `git add`ed, deleted in step 5)
      Verify: both PNGs produced and visually confirmed to differ only in
      gradient flow direction.

- [ ] 5. Remove all temporary capture scaffolding and re-run the clean suite.
      Delete `test/ring_reverse_capture_test.dart`, delete
      `lib/main_ring_debug.dart` if it was created, and delete the two
      `ring-reverse-*.png` scratch captures. Keep the permanent
      `test/ring_reverse_test.dart` from step 3. Re-run `fvm dart format lib
      test`, `fvm flutter analyze`, `fvm flutter test`.
      Files: delete `test/ring_reverse_capture_test.dart`,
      `lib/main_ring_debug.dart` (if created), `.agents/tasks/ring-reverse-*.png`
      Verify: `fvm flutter analyze` → "No issues found!"; `fvm flutter test`
      shows only the two documented pre-existing env failures and all else green
      (including the new `test/ring_reverse_test.dart`);
      `grep -r main_ring_debug lib test` → nothing; `git status` shows only the
      intended `lib/ui/session_screen.dart` + `test/ring_reverse_test.dart`
      changes (plus plan/review docs under `.agents/`).

## Preserved (must not change)

- Ring thickness (`ringStrokeWidth=16`), diameter (`ringDiameter=260`), the
  neon glow (`ringGlowColor`/`ringGlowSigma`/`ringGlowStrokeWidth`, solid-color
  halo), the groove/track strokes, the inner neumorphic disc (radial bowl +
  inner shadow + edge-highlight lip), `StrokeCap.round`, the 12 o'clock start
  (`startAngle=-π/2`, `GradientRotation(-π/2)`), clockwise sweep `2π*progress`.
- Progress timing & restart: `ringActive` only on contraction/release when not
  paused; length `state.phaseSeconds`; restart from 0% on a new
  `ringPhaseKey='${state.phase}-${state.count}'`; `showRing=false` for
  preparation/prep-pause; `progress==0` on 운동 멈춤.
- The painter `progress` field name and the `phase-progress-ring` `ValueKey`
  (both read by `test/app_test.dart`).
- The color constants `ringGradientStart`/`ringGradientEnd` (reused, order
  swapped only for release — **no new colors**).
- Native code, settings screen, routing, 0.5s half-second logic, pause/resume,
  i18n/다국어, and the shared `_PhaseLayout` structure. No unrelated
  refactoring.

## Which tests change

- No existing test assertion changes. `test/app_test.dart`'s ring test keeps
  passing because `reversed` defaults to `false` and the `progress` field +
  key are preserved (steps 2 & 5 run the full suite as the guard).
- One permanent test added: `test/ring_reverse_test.dart` (step 3).
- One temporary capture test added then deleted: `ring_reverse_capture_test.dart`
  (steps 4–5).

## Assumptions / gaps

- The release phase string is `'release'` (confirmed by `_release => state.phase
  == 'release'` and `test/app_test.dart` driving `phase: 'release'`). If native
  ever emits a different release token, `_release` is the single place to fix —
  the ring inherits it automatically.
- "반전(reverse)" is interpreted strictly as swapping the `colors` array order
  (start↔end tones) per the task, keeping `GradientRotation(-π/2)` and sweep
  direction fixed — so the gradient's *color flow* reverses while the ring still
  fills clockwise from 12 o'clock. No angle/rotation inversion is applied.
- Pixel-level color-order assertion in a pure headless unit test is blocked by
  the `MaskFilter.blur` `toImage` hang (documented), so step 3 asserts the
  observable `reversed` flag on the live painter (the deterministic proxy for
  gradient order) and step 4 does the human pixel confirmation via arc-only /
  simulator capture. This matches how the existing ring test asserts painter
  state rather than pixels.

## Verification notes (for the reviewer)

Ran on the clean `main` checkout after implementing all edits (steps 1–5
complete; temporary capture scaffolding removed).

- **`fvm flutter analyze`** → `No issues found!` (0 errors, 0 warnings). No
  `prefer_const_constructors` regression: only the one core-arc `SweepGradient`
  dropped `const` (its `colors` is now a runtime choice); both inner color
  lists and the `GradientRotation(-π/2)` stay `const`, and the `reversed` field
  is consumed in `paint`/`shouldRepaint`.
- **`fvm dart format lib test`** → `Formatted 10 files (0 changed)` (already
  formatted).
- **`fvm flutter test`** → `+26: All tests passed!` — the whole suite is green,
  including the new `test/ring_reverse_test.dart` and the existing
  `progress ring is active during contraction and idle otherwise`
  (`progress` field + `phase-progress-ring` key preserved, `reversed` defaults
  to `false`). Note: the two previously env-flaky tests (`audio failure…`,
  `preview, start, interruption…`) passed cleanly in this environment.
- **New permanent test** `test/ring_reverse_test.dart`: drives a running
  session, asserts the live painter (read via `(painter as dynamic).reversed`
  off the `phase-progress-ring` key) reports `reversed == false` during
  `contraction` and `reversed == true` after switching to `release`, both with
  `progress > 0` — the observable proxy that `shouldRepaint` reacts to the flag
  on a contraction↔release transition.
- **iOS simulator build/run**: `SUPPORTED_PLATFORMS = iphoneos;` is already
  absent from `ios/Runner.xcodeproj/project.pbxproj` (grep count 0). Simulator
  `iPhone 17 Pro` (`8E39496F-78DB-4BF8-9592-E3A4C56417D2`) was already booted.
  `fvm flutter run -d 8E39496F-…` → `Xcode build done.` then launched (Dart VM
  Service served, Flutter run key commands shown) — build, install and launch
  all succeeded.
- **Visual confirmation** (arc-only capture at fixed `progress = 0.6`, glow
  omitted to dodge the documented `MaskFilter.blur` `toImage` hang; captures
  reviewed then deleted as scratch per plan): contraction renders bright lime
  at the 12 o'clock arc head flowing clockwise to deep olive at the tail;
  release renders the inverse — deep olive at the head flowing to bright lime
  at the tail. Thickness, diameter, track, start point and clockwise sweep are
  identical between the two; only the gradient color-flow direction is
  reversed, exactly as requested.
