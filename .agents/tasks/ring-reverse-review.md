# Reverse ring gradient color order on the release phase

The session dial now draws its core arc sweep gradient in reversed color order during the release (이완) phase so it reads differently from contraction (수축). Contraction keeps `colors: [ringGradientStart, ringGradientEnd]`; release flips to `[ringGradientEnd, ringGradientStart]`. The flip is threaded as a `bool ringReversed`/`reversed` from the existing `_release` getter down the ring widget chain (`RepSessionScreen._phaseView` → `_PhaseLayout` → `_PhaseProgressRing` → `_RingPainter`), defaulting to `false` at every hop. No new colors, no geometry change, no change to glow, track, disc, timing, or gating.

Watch for: nothing blocking. The two reused constants are correct, `shouldRepaint` was correctly extended to compare the flag (confirmed), and all preserved elements are untouched in the current source (confirmed). The headless capture caveat (`MaskFilter.blur` `toImage` hang) is a known environment limitation already documented and worked around.

**Verdict**: APPROVED

## High-level view

The reversal is implemented as a single phase-agnostic boolean rather than passing a phase string into the painter. Sourcing it from the already-present `_release` getter keeps the ring consistent with the phase label text and makes the painter contract minimal. The default of `false` everywhere means prep, pause, and guidance phases — which never set it — render exactly as contraction does today, so no non-release path changed behavior.

Only the one core-arc `SweepGradient` lost `const` (its `colors` is now a runtime choice); the two color lists stay `const` and the `GradientRotation(-π/2)` was re-`const`-ed, so `prefer_const_constructors` is satisfied and analyze stays clean per the recorded evidence. The sweep geometry — 12 o'clock start, clockwise fill, StrokeCap.round, thickness, diameter — is byte-for-byte unchanged; only the start/end tones swap, so the gradient's color flow reverses while the ring still fills clockwise.

`shouldRepaint` was extended to compare `reversed` in addition to `progress`, which closes the one real correctness gap: on a contraction↔release transition where `progress` is momentarily equal, the flag change alone now forces a repaint. The new permanent test asserts the live painter reports `reversed == false` on contraction and `true` on release, both with `progress > 0` — the observable proxy for the repaint reacting to the flag. Pixel confirmation was done via arc-only/simulator capture because the glow layer's blur hangs the headless rasterizer; captures were reviewed then deleted as scratch.

<details>
<summary>Issues (0)</summary>

No blocking or actionable concerns. See the notes below for non-blocking context.

</details>

<details>
<summary>Details</summary>

### The flip is a boolean, not a phase string

The reversal threads a `bool` from `RepSessionScreen._phaseView` (`ringReversed: _release`) through `_PhaseLayout.ringReversed` and `_PhaseProgressRing.reversed` into `_RingPainter.reversed`, each defaulting to `false`. Sourcing it from the existing `_release => state.phase == 'release'` getter (confirmed at line 28, also already driving the phase labels) means the ring and the text share one source of truth, so a future change to the release token fixes both at once. The default-`false` chain is what makes the prep/pause/guidance paths harmless: they never pass the flag, so they keep contraction's appearance. This is confirmed by reading the four call sites in the current source.

### Only the color-array order changes

In `_RingPainter.paint` the core arc resolves `colors` conditionally:

```dart
..shader = SweepGradient(
  colors: reversed
      ? const [RepTheme.ringGradientEnd, RepTheme.ringGradientStart]
      : const [RepTheme.ringGradientStart, RepTheme.ringGradientEnd],
  startAngle: 0,
  endAngle: 2 * math.pi,
  transform: const GradientRotation(-math.pi / 2),
).createShader(rect);
```

Both constants are the existing `ringGradientStart = 0xFFEDFFB0` (bright lime) and `ringGradientEnd = 0xFF5E7D12` (deep olive) from `rep_theme.dart` (confirmed, lines 14/16); no new color is introduced. `startAngle`, `endAngle`, and the `GradientRotation(-π/2)` are unchanged, so the 12 o'clock start and clockwise flow are preserved and only the start/end tones swap. Dropping `const` from this one `SweepGradient` while keeping the inner lists and the rotation `const` is the minimal churn that avoids a `prefer_const_constructors` regression — the plan's analyze evidence (`No issues found!`) confirms this held (confirmed via the recorded verification note; not re-run per instructions).

### Preserved geometry and layers

Reading the full painter in the current source confirms the arc thickness (`ringStrokeWidth`), diameter math, `StrokeCap.round`, the `if (progress <= 0) return;` early exit, the neumorphic inner disc (radial bowl + inner shadow + edge-highlight lip), the groove/track strokes, and the solid-color blurred glow halo are all untouched. The glow arc still uses the single `ringGlowColor` with its `MaskFilter.blur` and is painted before the core arc — the reversal touches only the crisp core arc's shader (confirmed by reading lines 448–553). The `ValueKey('phase-progress-ring')` and the painter's public `progress` field name are preserved, so the existing `test/app_test.dart` ring assertion keeps working.

### shouldRepaint reacts to the flag

`shouldRepaint` is now `old.progress != progress || old.reversed != reversed` (confirmed). This matters on a contraction↔release transition where `progress` can be momentarily equal (both near 0 at a new phase start) while the color order must flip — comparing only `progress` could leave a stale gradient order. In practice `ringPhaseKey = '${state.phase}-${state.count}'` already resets the controller per phase so a repaint usually fires anyway, but comparing the field directly is the correct, cheap guard rather than relying on that side effect. This is the one behavioral correctness improvement in the change, and it is handled.

### Test coverage

A permanent widget test (`test/ring_reverse_test.dart`) drives a running session, pushes `phase: 'contraction'` then `phase: 'release'`, pumps to `progress > 0`, and asserts the live painter (read via `(paint.painter as dynamic).reversed` off the stable key) reports `false` then `true`. This is the observable proxy that the widget rebuilt with the flipped flag and that `shouldRepaint` reacts to it. The painter type is private so a direct `shouldRepaint` unit call isn't possible; the live-flag assertion plus the `ringPhaseKey` reset together cover the repaint path. The test reuses the established `FakeWorkout extends WorkoutPlatform` + `RepBreathApp(platform:)` harness.

Not tested: a true pixel-level assertion of gradient color order. This is blocked by the documented `MaskFilter.blur` `toImage` hang in the headless rasterizer, so the author did pixel confirmation out-of-band via an arc-only / iOS-simulator capture (reviewed, then deleted as scratch per the plan). The evidence describes contraction as bright lime at the 12 o'clock head → deep olive, and release as the inverse, with identical thickness/glow/disc/track/start/sweep. This matches the existing project convention of asserting painter state rather than pixels, so it is an accepted limitation rather than a gap to block on.

### Temporary scaffolding removed; nothing else changed

The temporary capture test (`test/ring_reverse_capture_test.dart`), the debug entrypoint (`lib/main_ring_debug.dart`), and the two scratch PNGs are all absent from the tree, and `grep -rn main_ring_debug lib test` returns nothing (confirmed). The committed diff touches only `lib/ui/session_screen.dart`, the new permanent test, and the plan doc under `.agents/`. No native code, settings, routing, i18n/다국어, pause/resume, or half-second logic is touched (confirmed from the diff scope). The default-`false` flag on prep/pause/guidance is inert, so those phases' behavior is unchanged.

</details>

<details>
<summary>File map</summary>

- `lib/ui/session_screen.dart` — thread `ringReversed`/`reversed` through the ring chain; flip core-arc gradient color order on release; extend `shouldRepaint` to compare the flag.
- `test/ring_reverse_test.dart` — new permanent widget test asserting `reversed == false` on contraction and `true` on release with `progress > 0`.
- `.agents/tasks/ring-reverse-plan.md` — implementation plan + verification notes (scratch).

Full diff: `git diff 2728a87 ad6c625`.

</details>
