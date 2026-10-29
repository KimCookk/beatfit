# Beat Rhythm (리듬 간격 + 동작 박자) — Implementation Plan

Source of truth: `spec.md` (user spec, §41 completion criteria mandatory) → `requirements.md` →
APPROVED `design.md` (round 5). This plan sequences the design; it does not re-decide it. Section
references (§x.y) are to `design.md` unless marked "spec".

## Ground rules (apply to every feature)

- Repo root: `/Users/kts/Desktop/TigerCompany/Project/rep_breath`. Work directly on `main`
  (no worktree). Use absolute paths or `cwd` = repo root.
- Always `fvm flutter` / `fvm dart`, never bare `flutter` (`.fvmrc` pins 3.44.4 / Dart 3.12.2).
- One local commit per feature, Conventional Commit subject ending in `(FEAT-00N)` (repo style,
  e.g. `refactor: ... (FEAT-004)`). Stage files **by name** only. Never push.
- **Never stage** the unrelated dirty files: `.agents/tasks/ring-review.*`, `.agents/tasks/i18n/`,
  `.agents/tasks/reminder-mode/review.*`, `.agents/tasks/ring-reverse-review.*`,
  `.agents/tasks/scroll-affordance-review.*`.
- Every feature appends its commands + literal outcomes (exit code, test counts, BUILD SUCCEEDED
  lines) to `.agents/tasks/beat-rhythm/verification.md` (create on first use).
- On-device checks (TC-6 background/lock screen, design §11.4 #3–#7) are listed in
  verification.md as **MANUAL — NOT RUN**. Never claim them passed.
- iOS simulator: `id=8E39496F-78DB-4BF8-9592-E3A4C56417D2` (iPhone 17 Pro, booted; a second
  iPhone 17 Pro is also booted, so always address by id).
- Baseline before FEAT-001: `fvm flutter analyze` clean, `fvm flutter test` green (50 tests at the
  end of native-engine-refactor).

## Why four features in this order

Dart model/contract first (everything else consumes it), then Dart UI, then the pure Swift timeline
(XCTest-provable without AVFoundation), then the native engine + Android stub that use it. Each
commit compiles and tests green. Between FEAT-001 and FEAT-004 the old iOS engine still compiles
but no longer understands the new plan wire shape; that intermediate state is never shipped.

---

- [ ] 1. **FEAT-001 — Dart contract and domain model (beats, countdown, transition, snapshot).**
      Rewrite `ExerciseSessionConfiguration` (§1.3: `beatIntervalTenths` canonical 5..20,
      `beatIntervalSeconds` getter, per-exercise `phaseBeatCounts: Map<String, PhaseBeats>`,
      `firstPhaseBeatCount`/`secondPhaseBeatCount` getters, `countdownSeconds` 0..15 default 5,
      `copyWith`, `withPhaseBeats`, tolerant `fromMap`/`toMap`, old `firstPhaseDuration`/
      `secondPhaseDuration` keys ignored §7). Add `PhaseBeats`, `ExercisePhase.id` +
      `defaultBeatCount`, beat args on `BreathingPattern.standard/bracing`, `Exercise.defaultBeats`,
      catalog defaults per spec §8 table in §1.4 (squat labels 내려가기 3 / 올라오기 1).
      In `session_plan.dart`: `SessionState.transition`, `TransitionType`, `PlanPhase` → `WorkoutPhase`
      (§1.6 fields + wire keys), `SessionPlan` new fields incl. `beatIntervalSeconds` and
      `transitionIntervalSeconds`, `workoutTransitionInterval = Duration(seconds: 1)`,
      `kBracingPrepMinTenthsOfSecond = 20` (delete `kCountdownSeconds`, `kBracingPrepSeconds`),
      beat-based `buildPlan` incl. bracing beats `(20 + tenths − 1) ~/ tenths`, and `SessionSnapshot`
      new fields per §1.7 (remove `remainingSecondsInPhase`/`phaseDurationSeconds`). Add
      `requestSnapshot()` to `WorkoutPlatform`/`NativeWorkoutPlatform` (§5.4). Add the test-only
      reference model `test/support/session_timeline.dart` (§3.1/§11.1). Make the minimum UI and
      fake changes needed to compile (settings steppers read/write beats and countdown via the new
      API; session screen reads `countdownRemaining` and ms ring duration; all four `FakeWorkout`s
      implement `requestSnapshot`). Full UI layout is FEAT-002.
      Files: `lib/exercise.dart`, `lib/session_plan.dart`, `lib/workout.dart`,
      `lib/ui/settings_screen.dart` (compile-level only), `lib/ui/session_screen.dart`
      (compile-level only), `test/support/session_timeline.dart` (new),
      `test/session_timeline_test.dart` (new), `test/build_plan_test.dart`, `test/exercise_test.dart`,
      `test/workout_test.dart`, `test/session_plan_test.dart`, fakes in `test/app_test.dart`,
      `test/settings_scroll_test.dart`, `test/reminder_mode_test.dart`, `test/ring_reverse_test.dart`.
      Tests to add (§11.1): TC-1 1.0 s × 1/2 → 1000/2000 ms, ticks [0]/[0,1000], rep 3000 ms;
      TC-2 0.5 s × 2/3 → 1000/1500 ms, rep 2500 ms; 0.8 s × 3 → 2400 ms ticks [0,800,1600];
      TC-11 ratio kept at 0.7 s; start sequences for (R ON,5), (R OFF,5), (R ON,0), (R OFF,0)
      exactly per the §3.1 table incl. `TransitionType` and 1000 ms, empty reminder text → OFF,
      preview → []; config defaults/clamps (NaN, 2.05, 0.44, −3, 99), tenths stepping 0.5→2.0 gives
      exactly '0.5'…'2.0', per-exercise beats survive switching, old-keys-only map → defaults;
      buildPlan bicep §23 shape and squat [bracing 2, active 3, return 1], bracing beats for tenths
      5/7/10/15/20 → 4/3/2/2/1; snapshot decode of all new fields incl. 64-bit epoch ms, the
      phase-timing rule cases, unknown state → idle; method-channel mock: `start` sends the §1.6
      shape, `requestSnapshot` invoked with no args.
      Verify: `fvm dart format --output=none --set-exit-if-changed lib test` exit 0;
      `fvm flutter analyze` → "No issues found!"; `fvm flutter test` → all pass.
      Commit: `refactor: beat-based session contract and config model (FEAT-001)`.

- [ ] 2. **FEAT-002 — Dart UI: settings layout, session transition/beat view, foreground resync.**
      Depends on 1. Settings per §8.1: exercise picker moved to the top, `운동 리듬` header +
      `리듬 간격` stepper (tenths, `'${(t/10).toStringAsFixed(1)}초'`, hint `1박의 길이`), `동작 박자`
      header + helper + two beat steppers labelled from `exercise.firstPhaseLabel/secondPhaseLabel`,
      `시작 카운트다운` stepper (`'$n초'`, 0..15), then 리마인더, then 호흡 안내, 미리 듣기, sticky 운동 시작.
      Generalize `_TimeSetting` → `_StepperSetting`, Semantics/tooltip strings per §8.1, headers in
      `Semantics(header: true)`, no "BPM"/"준비 시간"/transition setting. Session per §8.2: `_transition`
      getter in `_assetState`/`highCtx`, transition layout with helper copy by `TransitionType`, no
      ring; countdown shows `countdownRemaining`; ring duration from `phaseDurationMs` clamped
      [100, 80000] with `initialProgress = 1 − remaining/duration`, restart key adds `currentPhaseId`
      (not `currentBeat`); beat indicator `'$currentBeat / $beatTotal박'` (`ValueKey('beat-indicator')`).
      `main.dart`: `import 'dart:async'`, `_workoutStates` adds `transition`, `WidgetsBindingObserver`
      calling `requestSnapshot()` on `resumed` with errors swallowed (§5.4).
      Files: `lib/ui/settings_screen.dart`, `lib/ui/session_screen.dart`, `lib/main.dart`,
      `test/app_test.dart`, `test/settings_scroll_test.dart`, `test/reminder_mode_test.dart`,
      `test/ring_reverse_test.dart`.
      Tests to add (§11.3): bicep settings order and values (1.0초/1박/2박/5초); TC-10 loop over all
      7 exercises' default beats (squat 내려가기 3박 / 올라오기 1박); bound disabling (interval 0.5/2.0,
      beats 1/5, countdown 0/15); +×5 on 리듬 간격 shows `1.5초` and the started plan has
      `beatIntervalSeconds == 1.5`; no `BPM` text; Semantics labels; 320×568 @1.6× overflow test still
      passes; transition state renders both helper copies, no ring, preparation glow; countdown shows
      `countdownRemaining`; ring with `phaseDurationMs: 500`; `2 / 3박` indicator; resync at half
      remaining starts ring ≈0.5; lifecycle paused→resumed → `requestSnapshotCalls == 1` and the
      pushed snapshot (rep 8, 팔 내리기, 2 / 3박) is displayed; throwing `requestSnapshot` surfaces no
      exception.
      Verify: dart format check exit 0; `fvm flutter analyze` clean; `fvm flutter test` all pass.
      Commit: `feat: beat rhythm settings UI and transition/beat session view (FEAT-002)`.

- [ ] 3. **FEAT-003 — iOS pure timeline + plan validation + XCTests.**
      Independent of 2; depends on 1 only for the wire shape. In `ios/Runner/AppDelegate.swift` add
      `import os.log` and the file-scope **internal** contract/timeline types exactly as §3.1.1
      (`PhaseType`, `BreathingCue`, `TransitionType`, `WorkoutPhase`, `DecodedPlan`, `PlanRejection`,
      `StartStage`, `Segment`, `DueEvent`, `ClockCursor`, `DueResult`, `Anchor`, `SessionTimeline`
      with `startSequence`, `phaseDurationMs`, `beatDeadlines`, `deltaNs`, `due`, `nextAnchor`,
      `beatIndex`, `validatePlan` per §4.1/§4.2/§6.2 incl. bool-NSNumber and integral checks, clamps).
      The existing private engine keeps compiling: rename its private `PlanPhase`/`SessionPlan` usage
      so names don't clash (the engine is replaced in FEAT-004). Replace `RunnerTests.testExample`
      with the §11.2 cases (TC-1/2/3/4/5/7/11 tables, `due()` on-time/early/late/stall/past-end/
      beat-less/stale-token, round-3 cursor cases (a)–(e), `deltaNs` incl. saturation, `nextAnchor`,
      `beatIndex`, 20-rep anchor chain, TC-9 validation rejects and clamps).
      Files: `ios/Runner/AppDelegate.swift`, `ios/RunnerTests/RunnerTests.swift`.
      Verify: `fvm flutter build ios --simulator --debug --no-codesign` succeeds;
      `cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'id=8E39496F-78DB-4BF8-9592-E3A4C56417D2' -only-testing:RunnerTests`
      → `** TEST SUCCEEDED **`; `fvm flutter test` still all pass.
      Commit: `feat: native SessionTimeline and plan validation with XCTests (FEAT-003)`.

- [ ] 4. **FEAT-004 — iOS engine on the beat/segment clock + Android stub + screenshot.**
      Depends on 1 and 3. Replace the engine wiring in `AppDelegate.swift`: segment `PhaseClock`
      (queue-confined state, `queue.sync` main-only API, fresh never-suspended one-shot
      `DispatchSourceTimer` per `armSegment`, fire handler writes cursor back before rescheduling,
      §4.2/§4.2.1); start stages from `SessionTimeline.startSequence` with arm → emit → audio at every
      entry (§3.2, §1.7); reminder ends on `AVSpeechSynthesizerDelegate.didFinish` of that utterance
      (main hop, gen+seg+state guard) or the cap (§3.3); countdown 1 s beats speak N..1; timer-less
      cached `MetronomePlayer` ticked on phase entry and each beat (§4.4); one-shot cue; no-drift
      anchors via `nextAnchor` (§4.3); `handlePhaseElapsed` sole rep/advance site (§4.5); seg-token
      guards (§5.1); stop from any state (§5.2); pause/resume table (§5.3); `emit` new fields with the
      phase-timing rule, Now Playing on state change only, `emitCurrentSnapshot()`, `case
      "requestSnapshot"` (§5.4); `validatedSettings`/load/save new keys (§6.2, §7); validation
      rejection → `fail("운동 정보를 불러오지 못했어요. 다시 시작해주세요.")`. Android: `WorkoutService.kt`
      new settings keys/clamps, removes old keys, emit drops removed fields; `MainActivity.kt`
      `"requestSnapshot"` branch (§9). Then capture the settings-screen simulator screenshot.
      Files: `ios/Runner/AppDelegate.swift`,
      `android/app/src/main/kotlin/io/github/kimcookk/rep_breath/WorkoutService.kt`,
      `android/app/src/main/kotlin/io/github/kimcookk/rep_breath/MainActivity.kt`,
      `.agents/tasks/beat-rhythm/settings-screenshot.png` (new).
      Verify: `cd ios && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Debug -sdk iphonesimulator build CODE_SIGNING_ALLOWED=NO`
      → `** BUILD SUCCEEDED **`; XCTest command from item 3 → `** TEST SUCCEEDED **`;
      `cd android && ./gradlew :app:compileDebugKotlin` → `BUILD SUCCESSFUL`; `fvm flutter analyze`
      clean; `fvm flutter test` all pass; screenshot: `fvm flutter build ios --simulator --debug --no-codesign`,
      `xcrun simctl install 8E39496F-78DB-4BF8-9592-E3A4C56417D2 build/ios/iphonesimulator/Runner.app`,
      `xcrun simctl launch 8E39496F-78DB-4BF8-9592-E3A4C56417D2 io.github.kimcookk.repbreath`, wait ~8 s,
      `xcrun simctl io 8E39496F-78DB-4BF8-9592-E3A4C56417D2 screenshot .agents/tasks/beat-rhythm/settings-screenshot.png`
      (fallback if the debug bundle won't launch standalone: `fvm flutter run -d 8E39496F-78DB-4BF8-9592-E3A4C56417D2`
      in the background, then the same screenshot command); view the PNG and confirm it shows
      운동 리듬 / 리듬 간격 1.0초 / 동작 박자 / beat steppers / 시작 카운트다운 5초. Optional simulator
      audio sanity of TC-1..5 is recorded as "simulator, by ear" only if actually done.
      Commit: `feat: native beat-grid engine, start stages, requestSnapshot; Android stub keys (FEAT-004)`.

- [ ] 5. **Integration + review loop.** Fixer iteration 1 runs the full gate (format, analyze, test,
      iOS build, XCTest, Android compile), fixes cross-feature seams, completes verification.md with a
      §41 checklist mapping each criterion to evidence and listing TC-6 and §11.4 #3–#7 as MANUAL —
      NOT RUN. Reviewer writes `review.md` + `review.json`
      (`{"verdict": "APPROVED" | "CHANGES_REQUESTED", "findings", "reviewDoc"}`); loop until APPROVED.

- [ ] 6. **Finalize.** Re-run the gate once, mark task/FEAT statuses completed, commit the
      beat-rhythm task artifacts (`.agents/tasks/beat-rhythm/` files by name only), never push.

## Gaps and assumptions

- RunnerTests has never been run in this repo (only `testExample`). If `xcodebuild test` fails for
  target-configuration reasons, the FEAT-003 coder fixes it in the scheme/test target if that is
  local and minimal, and records it; design says no pbxproj change is expected, so any needed
  change must be stated in findings.
- `fvm dart format` is used as the format gate (`dart format --output=none --set-exit-if-changed lib test`, as in CI).
- The screenshot reflects default settings on a fresh simulator install (old seconds keys, if any,
  are discarded per §7).
