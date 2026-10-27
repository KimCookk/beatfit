# Implementation Plan — Session ring restyle (larger, unified lime, gradient sweep)

## Verification record (completed)

Environment: fvm Flutter 3.44.4 / Dart 3.12.2 (`.fvmrc` → 3.44.4).

- `fvm dart format lib test` → `Formatted 7 files (0 changed)`.
- `fvm flutter analyze` → **No issues found!** (0 errors, no unused-constant/
  variable warnings; `contractionFill`/`releaseFill` removed cleanly).
- `fvm flutter test` → **+9 -2**. The 2 failures (`audio failure returns to
  setup and allows a retry`, `preview, start, interruption, resume and stop
  preserve settings`) are the documented pre-existing environment-driven
  (hit-test/viewport) failures — confirmed to fail identically on the stashed
  clean tree at `126cc94`. No new failures. The ring test (`progress ring is
  active during contraction and idle otherwise`) and the small-screen overflow
  test both PASS, confirming the 260pt ring + 260 number-block height do not
  break layout.
- iOS simulator (device `8E39496F-78DB-4BF8-9592-E3A4C56417D2`, iPhone 17 Pro,
  already booted; `SUPPORTED_PLATFORMS = iphoneos;` absent from
  ios/Runner.xcodeproj/project.pbxproj as required): `fvm flutter run` →
  **Xcode build done (19.0s)**, app launched, Dart VM Service available. Build/
  install/launch confirmed. Setup-screen screenshot captured (ring only renders
  during an active contraction/release session driven by the native timer).
- Gradient-flowing-along-arc is argued from the code path: `_RingPainter.paint`
  builds `SweepGradient(colors:[ringGradientStart, ringGradientEnd], startAngle:0,
  endAngle:2π, transform: GradientRotation(-π/2)).createShader(rect)`, aligning
  the 0.0 stop (bright lime) to the arc start (12 o'clock) and flowing to the
  deeper lime toward the head; `StrokeCap.round` preserved; sweep `2π*progress`.

PRESERVED: ring timing/restart rules, prep/pause/stop behavior, `showRing`
gating, the subtle `ringTrack`, native/settings/routing/0.5s logic, and the
shared `_PhaseLayout` structure — only ring size/color/gradient changed.

---


Scope: restyle the contraction/release circular progress ring in the session
screen only. Three user-requested changes: (1) make the ring larger, (2) drop
the per-phase contraction/release color split and unify to the app accent lime
(`0xFFC7F24B`), (3) replace the solid arc with a lime-family gradient that flows
along the arc as it fills. Nothing else changes: ring timing/restart rules,
prep/pause/stop behavior, the shared `_PhaseLayout` structure, native code,
settings, routing, and 0.5s-step logic all stay as-is.

## Design decisions (made here, grounded in the code I read)

- **Ring diameter → 260.0.** Current `ringDiameter = 200.0`; the number block is
  `SizedBox(height: 170)` with a 140px tabular number that is further bounded to
  `width * 0.6` and wrapped in `FittedBox(scaleDown)`. 260 gives a comfortable
  gap around the number without touching it. On iPhone 17 Pro (~402pt logical
  width) a 260pt ring centered in the column leaves ~71pt margin per side — no
  side-margin clipping. 280 would be the upper bound; 260 is the safer choice for
  readability and the gap requirement.
- **Number SizedBox height → 260.0** (match the ring). At 200 the ring fit inside
  the 170-tall Stack by overflowing symmetrically (Stack doesn't clip by default),
  but growing the ring to 260 while leaving the box at 170 would let the ring
  extend 45pt above/below the box and compress the 36/32px gaps to the label and
  helper text. Setting the box height to the ring diameter keeps the ring fully
  inside its own slot and preserves the label-row / number / helper vertical
  rhythm. The number itself is unaffected (it's center-aligned and size-bounded
  independently of the box height).
- **Unify color to `RepTheme.accent`** and drive the arc with a `SweepGradient`
  of two lime-family tokens (bright → dimmer/semi-transparent lime). Remove the
  `_release ? releaseFill : contractionFill` branch. `contractionFill` and
  `releaseFill` are used *only* in `session_screen.dart` (the branch + the
  `ringColor` default) — confirmed by grep — so they can be deleted after the
  branch is gone.
- **Gradient approach: `SweepGradient`** rotated so its 0.0 stop sits at the arc
  start (12 o'clock, `-π/2`). This makes the gradient flow from arc start toward
  the arc head as `progress` grows, which matches the user's "gradient flows as
  the circle progresses" request. `StrokeCap.round` is preserved.
- **API change: pass gradient colors, not a single `Color`.** Replace the single
  `color` field threaded through `_PhaseLayout` → `_PhaseProgressRing` →
  `_RingPainter` with two gradient color tokens read from `RepTheme`. Since the
  ring is now phase-independent, the simplest correct design is to **drop the
  color parameter entirely** from `_PhaseLayout` / `_PhaseProgressRing` and have
  `_RingPainter` read the two gradient constants from `RepTheme` directly. This
  removes the now-meaningless per-call color plumbing while keeping `progress`,
  `trackColor`, and `strokeWidth` as painter inputs. (Tests read
  `(painter as dynamic).progress` only — unaffected.)

## Gradient color tokens (new constants in rep_theme.dart)

Lime fluorescent family on dark bg. Readable, subtle flow:
- `ringGradientStart = Color(0xFFDFFF7A)` — brighter lime (arc start / 0.0 stop)
- `ringGradientEnd   = Color(0xFFA6CC2E)` — deeper lime (arc head / 1.0 stop)

Both stay in the accent lime family so the ring reads as the unified theme color.
Values are at discretion; keep them lime and legible on `background 0xFF0E100F`.

---

- [x] 1. Update ring tokens and gradient constants in `lib/ui/rep_theme.dart`.
      Change `ringDiameter` from `200.0` to `260.0`. Add two new constants
      `ringGradientStart = Color(0xFFDFFF7A)` and `ringGradientEnd = Color(0xFFA6CC2E)`
      with a short Korean comment noting they are the lime-family arc gradient
      stops. Delete the now-unused `contractionFill` and `releaseFill` constants
      and their comments (confirmed used only in session_screen.dart, which step 2
      cleans up). Leave `accent`, `ringTrack`, `ringStrokeWidth` unchanged.
      Files: `lib/ui/rep_theme.dart`
      Verify: `fvm flutter analyze` reports no errors or unused-field warnings for
      rep_theme.dart (run after step 2 so the session_screen references are gone;
      if analyzing standalone here, expect only the soon-to-be-fixed references).

- [x] 2. Remove the per-phase ring color branch and color plumbing in
      `lib/ui/session_screen.dart`.
      In `_phaseView`, delete the `ringColor: _release ? RepTheme.releaseFill :
      RepTheme.contractionFill,` line from the `_PhaseLayout(...)` call. In
      `_PhaseLayout`: remove the `this.ringColor = RepTheme.contractionFill,`
      constructor param, the `final Color ringColor;` field, and stop passing
      `color: ringColor` into `_PhaseProgressRing`. In `_PhaseProgressRing`:
      remove the `required this.color,` param and the `final Color color;` field,
      and remove `color: widget.color` from the `_RingPainter(...)` call. Keep the
      `SizedBox(width/height: RepTheme.ringDiameter, ...)` wrapper (now 260 via
      step 1), `ringActive`, `ringPhaseKey`, and `ringDuration` exactly as they are.
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter analyze` — no errors/warnings; the file still compiles.

- [x] 3. Enlarge the number block slot to fit the larger ring in
      `lib/ui/session_screen.dart`.
      In `_PhaseLayout.build`, change the number `SizedBox(height: 170, ...)` to
      `height: 260` so the 260pt ring sits fully inside its Stack slot without
      overflowing into the 36px/32px gaps around the label row and helper text.
      Do not change the big-number `TextStyle`, the `width * 0.6` bound, the
      `FittedBox`, the unit `Positioned`, or the label/helper spacing.
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter test test/app_test.dart` — the "small screen with large
      text can scroll to start without overflow" and layout tests pass with no
      exceptions (ring/number still render without overflow).

- [x] 4. Repaint the arc with a `SweepGradient` in `_RingPainter`
      (`lib/ui/session_screen.dart`).
      Remove the `required this.color` / `final Color color` from `_RingPainter`
      and its use in `paint`. In `paint`, after building the arc rect
      (`Rect.fromCircle(center, radius)`), build the arc `Paint` with a shader
      instead of a solid color:
      `..shader = SweepGradient(colors: const [RepTheme.ringGradientStart,
      RepTheme.ringGradientEnd], startAngle: 0, endAngle: 2 * math.pi,
      transform: const GradientRotation(-math.pi / 2)).createShader(rect)`.
      Keep `style = stroke`, `strokeWidth = strokeWidth`,
      `strokeCap = StrokeCap.round`, the `-π/2` arc `startAngle`, the
      `2π * progress` sweep, and the early `if (progress <= 0) return;`. Update
      `shouldRepaint` to drop the `old.color != color` comparison (keep progress,
      trackColor, strokeWidth comparisons). The track circle paint is unchanged.
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter test test/app_test.dart` — the "progress ring is active
      during contraction and idle otherwise" test still passes (reads
      `(painter as dynamic).progress`; progress/active/paused behavior unchanged).

- [x] 5. Format, analyze, and run the full test suite.
      Run `fvm dart format lib test` to normalize the edited files, then
      `fvm flutter analyze` (zero issues, including no unused-constant warnings for
      the removed `contractionFill`/`releaseFill`), then `fvm flutter test`.
      Files: (no edits beyond formatting of files touched above)
      Verify: `fvm flutter analyze` prints "No issues found!" and
      `fvm flutter test` reports all tests passing.

## Notes / assumptions

- No README/AGENTS/CONTRIBUTING steering rules beyond the standard pipeline
  (`fvm flutter pub get` / `dart format` / `analyze` / `test` / `run`), so
  verification uses those commands.
- Tests under `test/` do not assert ring color or diameter — only ring
  presence and the painter's `progress`. They need no edits for the color/size
  change; they are run as regression guards (steps 3–5). If a future reviewer
  wants an explicit color/gradient assertion it would be an additive test, out
  of this task's scope.
- `_RingPainter` reading the two gradient constants directly from `RepTheme`
  (rather than receiving them as params) is deliberate: the ring is now
  phase-independent, so threading colors through three widgets adds no value.
- The `SweepGradient` wraps the full circle but is clipped to the drawn arc by
  `drawArc`; the `GradientRotation(-π/2)` aligns the 0.0 color stop to the arc
  start so the brighter tone leads and the deeper tone trails toward the head.
