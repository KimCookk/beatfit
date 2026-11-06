# Session dial redesign — neon glow + neumorphic depth

The contraction/release ring in `session_screen.dart` was re-implemented as a thick rounded lime arc (16pt, `StrokeCap.round`) with a `SweepGradient` flowing bright→deep lime from the 12 o'clock start, a `MaskFilter.blur` glow halo, a recessed groove track, and a dark neumorphic inner disc (radial bowl + inner-shadow ring + top-biased edge-highlight lip). The host box and the number slot are widened by the glow padding so the halo is not hard-clipped. All color/dimension values live as tokens in `rep_theme.dart`; timing, phase gating, restart rules, the `progress` field, the `phase-progress-ring` key, native/settings/routing/0.5s logic, and the shared `_PhaseLayout` structure are unchanged. This is iteration 2: iteration 1 was CHANGES_REQUESTED for one reason only — no rendered capture survived on disk. That has now been delivered.

Watch for: nothing blocking. The single prior finding (missing rendered capture) is resolved — two committed PNGs now exist and were inspected pixel-by-pixel (confirmed).

**Verdict**: APPROVED

## High-level view

The visual goal is met and verified against pixels, not just code. Two captures were committed under `.agents/tasks/` and opened directly: `ring-capture-partial.png` (~20% sweep) shows the thick rounded arc head, the bright fluorescent lime→deep olive gradient, a visible neon glow bloom on the filled portion, the dark recessed groove on the unfilled portion, and the neumorphic inner disc; `ring-capture-full.png` (near-100% sweep) shows the complete glow halo wrapping the whole ring. In both, the halo sits well inside the ~402pt width with wide side margins and the white "7" stays crisp and high-contrast over the dark bowl (confirmed).

The code side is sound and was already approvable for the behavioral criteria in iteration 1. Ring gating is intact: `ringActive` is true only on contraction/release when not paused, duration derives from `state.phaseSeconds`, `ringPhaseKey='${phase}-${count}'` drives the 0% restart, preparation and prep-pause take a ring-less branch, and the paused (운동 멈춤) state renders `progress==0` so only the disc + track show (confirmed).

Scope is clean: only `rep_theme.dart` and `session_screen.dart` carry code changes, all eight new tokens are consumed by the painter/layout (so analyze stays clean), and no temporary harness, debug entrypoint, or scratch route survived — the working tree is clean and `lib/main_ring_debug.dart` is gone (confirmed).

<details>
<summary>Issues (0)</summary>

No blocking or actionable concerns. All six criteria (a)-(f) pass.

</details>

<details>
<summary>Details</summary>

### Arc thickness, round cap, lime gradient, and glow — criterion (a)

Both captures confirm a bold ~16pt stroke with a clearly rounded cap at the arc head, a world apart from the old 5pt hairline. The `SweepGradient(ringGradientStart 0xFFEDFFB0 → ringGradientEnd 0xFF5E7D12, GradientRotation(-π/2))` reads as a strong bright-fluorescent-lime-to-deep-olive transition starting at 12 o'clock (confirmed in both frames). The glow is drawn as a single blurred lower-alpha lime stroke (`ringGlowColor` at 0.55 alpha, `MaskFilter.blur(normal, sigma 9)`, 22pt) under the crisp core — in `ring-capture-full.png` the halo blooms smoothly around the full ring with no banding, which matches the plan's rationale for one blur layer over hand-stacked strokes (confirmed).

### Neumorphic disc depth and number contrast — criterion (b)

The inner disc is a `RadialGradient` bowl (`ringDiscColorCenter 0xFF24292A` center → `ringDiscColorEdge 0xFF07090A` rim), a confined inner-shadow ring (transparent→`0x40000000` over stops 0.72→1.0), and a 1.5pt top-biased edge-highlight lip (`ringDiscHighlight 0x26FFFFFF` via a sweep gradient rotated to brighten the top). In both captures the disc reads as a recessed dial with a visible raised lip catching light at the top, and the tabular white "7" stays sharp and high-contrast — the depth effects darken the rim without dimming the number (confirmed).

### No clipping at ~402pt — criterion (c)

The painter insets the drawn radius for both the glow stroke width and ≈3·sigma of blur spread (`radius = (shortestSide - 22)/2 - 9*3`), and `_PhaseLayout` widens both the ring host `SizedBox` and the number slot to `ringDiameter + ringGlowPadding*2` (≈296pt) so the Stack never hard-clips the bloom. In `ring-capture-full.png` — the worst case, with the halo wrapping the entire ring — the glow has clear margin on both sides and top/bottom; the label row, number, `회` unit, and helper line keep their vertical rhythm (confirmed). The recorded small-screen overflow test (320×568, 1.6× text scale) passes with the widened slot.

### Timing, gating, restart, and layout preservation — criterion (d)

`ringActive = !_paused && (contraction || release)`, `ringDuration` from `state.phaseSeconds * 1000` clamped, and `ringPhaseKey='${state.phase}-${state.count}'` feeding the controller's reset-on-new-key restart are all unchanged by this diff. Preparation and prep-pause route through `_inPreparationContext` with no ring; the paused state passes `ringActive: false`, so the painter's `if (progress <= 0) return` leaves only the disc + track — which the recorded ring-active test asserts (progress>0 mid-contraction, absent in preparation, 0 while paused). The diff touches no native code, settings, routing, the 0.5s half-second encoding, or the pause/resume branching (confirmed by scoping the diff to the two UI files).

### Scope, tokens, and leftover harness — criterion (e)

The code change is confined to `rep_theme.dart` (token edits) and `session_screen.dart` (painter + host box). All eight new tokens (`ringGlow*`, `ringDisc*`, `ringGroove*`) are referenced in the painter/layout, so there are no unused-constant warnings — consistent with the recorded `flutter analyze` → "No issues found!". The `_RingPainter` constructor was slimmed to just `progress` (reading the rest from `RepTheme`), and `shouldRepaint` correctly compares only `progress`, the sole frame-varying input. The working tree is clean, there is no `lib/main_ring_debug.dart`, and no debug route or scratch PNG is staged — the temporary capture harness was removed as planned (confirmed).

### Visual verification evidence — criterion (f)

Iteration 1 was rejected for exactly this: the capture had been deleted, so the visual criteria could not be judged against pixels. Iteration 2 added no code change (`git diff 338937d -- lib/` is empty) and committed two durable 1206×2622 PNGs under `.agents/tasks/`, rendered from the real `RepSessionScreen` with a fixed running contraction state on the iPhone 17 Pro simulator (the task's sanctioned fallback, since the widget-test `toImage` path hangs on the `MaskFilter.blur` layer). I opened both images and verified the arc, gradient, glow, disc depth, number legibility, and absence of clipping directly (confirmed) — the approval rests on the rendered result, not on reading the code.

</details>

<details>
<summary>File map</summary>

- `lib/ui/rep_theme.dart` — gradient tokens nudged to the brighter/deeper lime pair; `ringStrokeWidth` 5→16; eight new dial tokens (glow color/sigma/stroke/padding, disc center/edge/highlight, groove).
- `lib/ui/session_screen.dart` — `_PhaseLayout` host box + number slot widened by glow padding; `_RingPainter.paint` re-implemented as disc + groove + glow + core arc; constructor and `shouldRepaint` reduced to `progress`.
- `.agents/tasks/ring-capture-partial.png`, `ring-capture-full.png` — committed rendered captures (review evidence).

Full diff: `git show 338937d` (code), `git show d1b9956` (captures).

</details>
