# Session dial redesign — neon lime glow + neumorphic depth

The contraction/release progress ring was re-implemented as a thick (16pt) rounded lime arc with a `SweepGradient` flowing from the 12 o'clock start, a `MaskFilter.blur` glow halo, a recessed groove track, and a neumorphic dark inner disc (radial bowl + inner-shadow ring + top-biased edge-highlight lip). The ring host box and the number slot were widened by the glow padding so the bloom is not hard-clipped. All color/dimension tokens live in `rep_theme.dart`, and the timing/phase-gating/restart rules, the painter's `progress` field, the `phase-progress-ring` key, and the shared layout are preserved. The code is committed at HEAD `338937d`.

Watch for: the rendered visual evidence for this redesign does not survive on disk (confirmed). The plan's Verification section states the preferred widget-test `toImage` capture was blocked by the `MaskFilter.blur` layer and the fallback simulator screenshot (`/tmp/ring-sim.png`) was deleted in plan step 6. No PNG of the neon-glow dial exists anywhere in the tree or `/tmp`; the only session-related sim shot present (`/tmp/rep_breath_sim.png`, 10:57) predates this commit (13:09) and shows the **setup screen**, not the dial (confirmed by opening it). The task requires judging (a)/(b)/(c) on a rendered capture and explicitly says a missing/irreproducible capture asserted from code-reading alone must be rejected.

**Verdict**: CHANGES_REQUESTED

## High-level view

The painter matches the plan: a neumorphic disc (radial bowl + inner-shadow ring + top-biased edge-highlight lip), a recessed groove track, and — only when `progress>0` — a blurred lime glow arc under the crisp `SweepGradient` core arc at 16pt, round cap, 12 o'clock start. The per-element breakdown is in the details below.

The timing, gating, and restart contract is untouched: `ringActive` still zeros `progress` when inactive, the controller restarts from 0% on a new `ringPhaseKey='${phase}-${count}'`, `ringDuration` is derived from `phaseSeconds`, preparation/prep-pause omit the ring via `showRing`, and the `progress<=0` early-out keeps paused/idle at track+disc only. Only `lib/ui/rep_theme.dart` and `lib/ui/session_screen.dart` changed — no native, settings, routing, or 0.5s-step code. Every new token is consumed (no unused constants) and no temporary debug/capture harness survives in `lib/` or `test/`.

The geometry for non-clipping is arithmetically plausible: `radius = (296 − 22)/2 − 27 = 110`, so the glow outer extent `110 + 11 + 27 ≈ 148` reaches the 148pt half-box edge, which is why the host box was widened to `260 + 18·2 = 296`; centered in a ~402pt column that leaves ~53pt per side. Plausible, but plausibility is not the standard here.

The blocking problem is evidentiary, not logical. The task is explicit that the verdict must rest on the rendered result, and that if the capture is absent or its visual claims can only be re-derived by reading code, the review must reject. That is exactly the current state: the neon-glow dial's thickness, glow bloom, gradient contrast, disc depth, number contrast, and non-clipping (a, b, c) are described in prose in the plan but cannot be confirmed against any surviving image. The coder also recorded that `toImage` capture was *blocked*, so there is no deterministic widget render either — only a since-deleted manual sim shot. Per criterion (f) that combination is a reject regardless of how clean the code reads.

<details>
<summary>Issues (1)</summary>

1. **Rendered dial capture missing (f, gating a/b/c)** — No PNG of the neon-glow dial exists in the repo or `/tmp`; the one present sim shot is the setup screen and predates the commit. Re-capture the running contraction/release dial (iPhone 17 Pro sim screenshot, or a widget-render that works around the `MaskFilter.blur` `toImage` hang — e.g. capture without the blur layer plus a separate confirmation, or use a real device/sim shot) and leave the image at a reviewable path under `.agents/tasks/` so (a) thick rounded lime arc + glow, (b) neumorphic disc depth + number contrast, and (c) no clipping at ~402pt can be verified against pixels rather than prose. The code (d/e) is otherwise sound and need not change.

</details>

<details>
<summary>Details</summary>

## Capture evidence is gone — the one blocking concern

The task frames the whole review around rendered output: "판단은 '코드가 맞아 보인다'가 아니라 렌더된 결과(캡처)를 근거로 하세요" and criterion (f) "캡처가 없거나 재현 불가 주장을 코드 읽기만으로 하면 reject." I searched the repo and `/tmp` for any `*ring*.png` and found none (confirmed). The plan's Verification section itself records that the preferred widget-test `toImage` capture *hung* in the headless rasterizer because of the `MaskFilter.blur` glow layer (0-byte PNG), and that the fallback — a temporary `lib/main_ring_debug.dart` entrypoint screenshotted to `/tmp/ring-sim.png` — was deleted in step 6 along with the harness. So the dial was, by the coder's own account, only ever seen through a now-deleted manual screenshot; there is no deterministic, reproducible render artifact.

The only session-adjacent image still on disk is `/tmp/rep_breath_sim.png`. I opened it (my one allowed spot-check): it is the **설정/셋업 화면** (준비·수축·이완 시간 스테퍼 + 운동 시작 버튼), timestamped 10:57 — before the 13:09 neon-glow commit. It contains no dial. Nothing renders the (a)/(b)/(c) visual claims for a reviewer to check.

This is not a code defect. It is the specific failure mode the task says to reject on: the visual criteria can presently be supported only by re-reading the painter, which the instructions forbid as a basis for approval. The fix is to produce a reviewable render of the running dial and leave it at a stable path. If `toImage` keeps hanging on the blur layer, a simulator screenshot of an actual running contraction (as the coder did once) is acceptable — it just has to still exist for the reviewer.

## Painter structure matches the plan (code read, not visually confirmed)

`_RingPainter.paint` draws the disc first: a `RadialGradient` fill `ringDiscColorCenter(0xFF24292A)`→`ringDiscColorEdge(0xFF07090A)`, then a transparent→`0x40000000` inner-shadow `RadialGradient` with stops `[0.72, 1.0]` kept inside the disc, then a 1.5pt sweep edge-highlight lip (`ringDiscHighlight 0x26FFFFFF` at top/bottom, transparent on the sides via `GradientRotation(-π/2)`). Then the groove (`ringGrooveColor 0x1A000000` at `strokeWidth+4`) under the `ringTrack` light stroke. Then, guarded by `progress>0`, the glow arc (`ringGlowColor` at alpha 0.55, `strokeWidth 22`, `StrokeCap.round`, `MaskFilter.blur(normal, 9)`) and the crisp core arc (`SweepGradient(ringGradientStart 0xFFEDFFB0 → ringGradientEnd 0xFF5E7D12)`, `GradientRotation(-π/2)`, `strokeWidth 16`, round cap, start `-π/2`, sweep `2π·progress`). Every element the design asked for is present in code. Whether the disc reads as depth, the number stays legible over it, and the glow reads as a bloom rather than a smear are visual questions the missing capture can't answer.

## Geometry / non-clipping (c) — arithmetic sound, unverified visually

`ringBox = ringDiameter + ringGlowPadding*2 = 260 + 36 = 296`; the host `SizedBox` and the number-slot height both use it (confirmed), so the Stack isn't widened asymmetrically. In the painter `radius = (shortestSide − ringGlowStrokeWidth)/2 − ringGlowSigma*3 = (296 − 22)/2 − 27 = 110`, so the glow's outer visual extent ≈ `radius + glowStroke/2 + 3·sigma = 110 + 11 + 27 = 148 = shortestSide/2` — it lands right at the box edge, which the padding-widened box then centers with ~53pt of slack per side at ~402pt width. The math supports "no clipping," but blur spread beyond `3·sigma` and the round-cap bulge are exactly the kind of thing that only a pixel check settles.

## Timing / gating / restart (d) — preserved

`ringActive` is computed upstream and passed through; the painter zeros `progress` when inactive. `ringPhaseKey='${state.phase}-${state.count}'` drives the 0%-restart on a new phase/count, `ringDuration` comes from `state.phaseSeconds` (clamped 300–60000ms), `showRing` gates the whole ring out for preparation/prep-pause, and `if (progress <= 0) return;` keeps paused/운동 멈춤 at track+disc only. None of this logic was edited by the diff (confirmed) — the changes are confined to painter internals, the removed `trackColor`/`strokeWidth` painter params (now read from `RepTheme`), and the `shouldRepaint` reduced to `old.progress != progress`, which is correct now that the other inputs are compile-time constants.

## Scope, tokens, and leftovers (e) — clean

`git show 338937d --name-only` touches only `lib/ui/rep_theme.dart`, `lib/ui/session_screen.dart`, and the plan doc — no native, settings, routing, or 0.5s files. Each new token (`ringGlowColor`, `ringGlowSigma`, `ringGlowStrokeWidth`, `ringGlowPadding`, `ringDiscColorCenter`, `ringDiscColorEdge`, `ringDiscHighlight`, `ringGrooveColor`) is referenced in `session_screen.dart` (confirmed by grep), so the coder's `analyze → No issues found!` is consistent with no unused-constant warnings. No `main_ring_debug`, `ring_capture`, or `ring-sim` references remain in `lib/` or `test/`; `git status` shows only `.agents/tasks/ring-review.md` modified. The temporary harness was removed as planned.

## Test evidence (read, not re-run)

Per the plan's recorded run: `dart format` clean, `flutter analyze → No issues found!`, `flutter test → +9 -2` with the two failures being the documented pre-existing env-driven hit-test/viewport tests (`audio failure…`, `preview, start, interruption…`) that fail identically on clean base `126cc94`. The ring-active test (asserts painter `progress>0` mid-contraction, absent in preparation, `0` while paused via the preserved key+field) and the 320×568 / 1.6× small-screen overflow test (now against the 296pt slot) pass. I did not re-run the suite, per instruction. These confirm structural/regression health but say nothing about the visual criteria — the tests assert no stroke width, color, glow, or disc.

</details>

<details>
<summary>File map</summary>

- `lib/ui/rep_theme.dart` — `ringStrokeWidth` 5→16; gradient tokens → `0xFFEDFFB0`/`0xFF5E7D12`; added glow/disc/groove tokens.
- `lib/ui/session_screen.dart` — widened ring host + number slot to `296`; removed `trackColor`/`strokeWidth` painter params; re-implemented `_RingPainter.paint` as the neumorphic disc + groove + glow + core arc dial.

Full diff: `git show 338937d -- lib/ui/rep_theme.dart lib/ui/session_screen.dart`
