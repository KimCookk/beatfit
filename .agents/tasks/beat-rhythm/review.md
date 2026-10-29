# Beat-grid session timing and the reminder → transition → countdown → transition start flow

The change swaps per-phase seconds for a global 리듬 간격 (stored as integer tenths, 0.5–2.0 s) and per-exercise 동작 박자 (1–5, catalog defaults per spec §8). Native now computes `beatInterval × beatCount` itself. The iOS engine was rebuilt around a pure `SessionTimeline` (start-stage table, beat deadlines, drift-free anchoring, plan validation) driven by a one-shot segment clock. Phase advance and rep counting happen only when the clock ends a segment. The breathing cue is a one-shot at phase entry, the metronome ticks once per beat, and the only audio callback that can end a stage is the reminder's didFinish, bounded by a time cap. Flutter renders native snapshots (transition copy, beat indicator, ms ring) and calls `requestSnapshot` when the app returns to the foreground.

Watch for: a native `error` snapshot comes back on every foreground resume, so an error banner the user already cleared can reappear (likely, LOW). The engine's sequencing code (`start`/`enterStage`/`handlePhaseElapsed`/`stopEverything`) is checked only by reading the code and by pure-function tests, not by any automated test (confirmed, LOW). TC-6 and all on-device checks are correctly listed as MANUAL — NOT RUN.

**Verdict**: APPROVED

## High-level view

The settings model keeps the rhythm interval in tenths of a second, so ±0.1 steps never pick up float error. Beat counts are stored per exercise and fall back to the catalog defaults held in the exercise template. The countdown (0–15, default 5) and the toggles are global. Old `firstPhaseDuration`/`secondPhaseDuration` keys are ignored on Dart, iOS and Android, and Android removes them on save. The settings screen follows the spec §28 order and has no BPM wording and no per-phase seconds.

The start flow is a pure table (`SessionTimeline.startSequence`) that matches spec §14–16 exactly. The leading transition is skipped when the reminder is OFF. A countdown of 0 leaves exactly one transition and no number voice. The 1 s transition is a Dart constant shipped in the plan and validated or clamped natively. XCTests cover TC-1..5 and TC-7 against the production Swift code. The Dart tests cover the same table against a test-only mirror.

On the native time axis, every stage and phase is a `Segment` on a dispatch-queue timer. `due()` gives precedence to stale token, early, end, beat and heartbeat, in that order. Stage and phase ends anchor to the scheduled end unless main is more than 250 ms late, so 20 reps don't drift. Stop increments the generation and segment token and tears down all audio, which makes queued events inert. Pause and resume follow the design table: the reminder is re-spoken, a transition restarts its full gap, and the countdown or phase rewinds to the start of the current beat.

Foreground resync calls `requestSnapshot` on `resumed`. That's correct for a live session, but it also re-delivers a stale `error` state when no session is running.

<details>
<summary>Issues (4)</summary>

1. **Stale error re-surfaces on resume** (LOW, likely). Native keeps `state = .error` and its `message` after `fail()`, and `_onSnapshot` sets `_error` again from every error snapshot. A user who cleared the banner (by changing a setting) sees it again after the next background/foreground. Fix: set `_error` only on a transition *into* `error`, or reset native to `idle`/drop `message` after the error has been delivered.
2. **Engine sequencing has no automated test** (LOW, confirmed). Nothing automated checks `WorkoutEngine` wiring: that `start` derives `reminderPresent`, that stages advance, that `handlePhaseElapsed` adds exactly one rep, or that `stopEverything` cancels everything. The §41 rows "Rep Count 정상 작동" and "Stop 시 모든 세션 요소 즉시 종료" rest on reading the code plus pure-function tests. Fix: add a fake-clock/fake-audio engine XCTest, or relabel those rows "code review + MANUAL" in verification.md.
3. **Dart timeline tests target a mirror** (NIT, confirmed). `test/support/session_timeline.dart` copies the Swift `startSequence` logic, and no fixture keeps the two in step. Fix: drive both test suites from one shared table, or note in the Dart file that XCTest is authoritative.
4. **XCTest TC-1/TC-2 skip the rep total** (NIT, confirmed). The tests check each phase duration but not the spec's 1 Rep 3 s / 2.5 s. Fix: assert the sum of `phaseDurationMs` over both phases.

</details>

<details>
<summary>Details</summary>

### Native segment clock and the start-stage table

```
start() → validatePlan → activate + keep-alive
        → startSequence(R, C, 1000ms)
            [reminder(cap)] → [transition afterReminder] → [countdown N×1s] → transition beforeWorkout
        → enterPhase(0): arm(beats × interval) → emit → cue (one-shot) → tick(beat 1)
             clock .beat(k)      → tick + emit
             clock .segmentEnd   → handlePhaseElapsed: completesRep? rep+1, repCompleted, rep voice
                                   → enterPhase(next) anchored at scheduled end
```

The design choice that matters is that the only audio callback able to end a stage is the reminder's didFinish, and a `clamp(350 × chars + 1500, 3000, 15000)` ms cap bounds it, so a missing callback can't stall the session. The gap is that none of this sequencing (stage advance, rep increment, token-guarded teardown) is covered by an automated test. XCTests exercise `startSequence`, `due`, `nextAnchor`, `beatIndex` and `validatePlan`, not `WorkoutEngine` (Issue 2).

### Foreground resync and the lingering error state

`didChangeAppLifecycleState(resumed)` fires `requestSnapshot` unconditionally, and native answers with `emit()` of whatever state it holds. After `fail()`, native stays in `.error` with its `message` until the next start or stop. In `lib/main.dart:95` every `error` snapshot sets `_error`, while only `_perform`/`_load` clear it. So after an error, a settings change clears the banner, and the next screen-off/on brings it back with the same text, without a new failure (likely). The fix is small on either side. Dart can remember the last state and react only on entry to `error`, or native can drop to `idle` once the error has been delivered.

### Test coverage

`fvm flutter analyze` (No issues found) and `fvm flutter test` (+90, all passed) were re-run for this review. `./gradlew :app:compileDebugKotlin` was spot-checked and passed. The iOS build and XCTest evidence in verification.md is from `6e01975`. HEAD (`36d2d79`) touches only verification.md and the screenshot, so that evidence still applies to the current native source.

Not tested: `WorkoutEngine` end-to-end sequencing and teardown (Issue 2); the XCTest rep totals for TC-1/TC-2 (Issue 4); parity between the Dart mirror and Swift `startSequence` (Issue 3). Also not tested: TC-6 background/lock-screen continuity, on-device drift, reminder didFinish vs. cap, stop silence from each state, pause/resume and phone interruption, and upgrade install. verification.md correctly lists all of these as MANUAL — NOT RUN, and none of them is claimed as passed.

</details>

<details>
<summary>File map</summary>

- `lib/exercise.dart`: phase ids and catalog default beats, `PhaseBeats`, tenths-based config with per-exercise beat overrides and countdown.
- `lib/session_plan.dart`: `transition` state, `TransitionType`, `workoutTransitionInterval`, `WorkoutPhase`/`SessionPlan` beat wire shape, ms snapshot fields, bracing beats in `buildPlan`.
- `lib/workout.dart`: `requestSnapshot`.
- `lib/main.dart`: `transition` counted as a workout state; lifecycle observer for resync.
- `lib/ui/settings_screen.dart`: 운동 리듬 / 동작 박자 / 시작 카운트다운 steppers, section headers, stepper semantics.
- `lib/ui/session_screen.dart`: transition layout, beat indicator, ms ring with initial progress.
- `ios/Runner/AppDelegate.swift`: `SessionTimeline` + `validatePlan`, segment `PhaseClock`, rebuilt engine stages, pause/resume, settings validation.
- `ios/RunnerTests/RunnerTests.swift`: 31 timeline/validation XCTests.
- `android/.../WorkoutService.kt`, `MainActivity.kt`: new settings keys, old keys removed, `requestSnapshot`.
- `test/**`: migrated and new Dart unit/widget tests plus the test-only timeline mirror.

Full diff: `git diff d130c2a..HEAD`.

</details>
