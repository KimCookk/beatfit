# Implementation Plan — Native Engine Refactor

Derived from the APPROVED `design.md` and `requirements.md`. Follows the spec's strategy ORDER
and migrates incrementally: Timer, Audio, Rep counting, Start/Stop, Reminder, Exercise selection
stay working and move over in order. The Dart↔Native contract (`SessionPlan` / `PlanPhase` /
`BreathingCue` / `SessionSnapshot` + `start/pause/resume/stop`) is implemented FIRST and exactly as
`design.md` §1 pins it, because every later step depends on it.

Baseline (verified before planning): `fvm flutter test` → 26 tests pass; `fvm flutter analyze` →
no issues. All verification below uses these real commands. Flutter 3.44.4 / Dart 3.12.2 via `fvm`.

Absolute root: `/Users/kts/Desktop/TigerCompany/Project/rep_breath`

---

## Phase A — Dart contract + domain (strategy 1 + the contract; data for strategy 5)

- [ ] 1. Create the Dart↔Native contract types in a new file: `SessionPlan`, `PlanPhase`,
      `SessionState`, `SessionSnapshot` with `fromMap`/`toMap` (wire shapes) and a `buildPlan`
      conversion entry point stub. Enums serialize as lowercase `name` Strings. `PlanPhase` carries
      `type` (active|returnMovement|breathingPreparation), `durationSeconds` (int), `breathingCue`
      (inhale|exhale|hold|none), `metronomeTickSource` (String), `displayLabel` (String),
      `completesRep` (bool). `SessionPlan` carries `phases`, `reminderEnabled`, `reminderVoiceText?`,
      `breathingCueEnabled`, `countdownSeconds`, `isPreview`. `SessionSnapshot` mirrors design §1.3:
      `state`, `repCount`, `currentPhaseLabel`, `currentPhaseType`, `remainingSecondsInPhase`,
      `phaseDurationSeconds`, `isPreview`, `message?`. Shapes must match design §1.2/§1.3 exactly.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/session_plan.dart`
      Verify: add unit tests in `test/session_plan_test.dart` for `SessionSnapshot.fromMap` decoding
      every field (incl. `state="unsupported"`/`"completed"`, missing optionals) and `SessionPlan`
      wire encoding matching the §1.2 ChestPress example; `fvm flutter test test/session_plan_test.dart`
      passes.

- [ ] 2. Create the exercise domain model and 7-exercise repository: `PhaseType`, `BreathingCue`
      enums, `ExercisePhase`, `BreathingPattern` (`.standard` / `.bracing` templates), `Exercise`
      (with `firstPhaseLabel`/`secondPhaseLabel` as DERIVED getters over the template — single
      source of truth, finding #12), and `ExerciseRepository` holding exactly the 7 MVP exercises
      from the FR-2 table (ChestPress 밀기/돌아오기, LatPulldown 당기기/돌아오기, ShoulderPress
      밀어올리기/내려오기, LegPress 밀기/돌아오기, LegCurl 다리 접기/다리 펴기, BicepCurl 팔 접기/
      팔 내리기, Squat bracing 숨 참기 준비/앉기/일어서기). No `if (id==...)` branch anywhere.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/exercise.dart`
      Verify: `test/exercise_test.dart` asserts repository holds the 7 exercises with the FR-2
      labels and that `firstPhaseLabel`/`secondPhaseLabel` equal the template phase `displayName`;
      `fvm flutter test test/exercise_test.dart` passes.

- [ ] 3. Implement `buildPlan(Exercise, ExerciseSessionConfiguration)` and
      `ExerciseSessionConfiguration` (five fields: `exerciseId`, `firstPhaseDuration` clamp 1..10,
      `secondPhaseDuration` clamp 1..15, `reminderEnabled`, `breathingCueEnabled`; `toMap`/`fromMap`,
      old keys discarded to defaults per §3.4). `buildPlan` expands the pattern template into
      `PlanPhase`s, assigns durations from cfg (bracing-prep from `const kBracingPrepSeconds = 2`),
      sets `metronomeTickSource` from phase type (active/breathingPreparation→`tick_active`,
      returnMovement→`tick_return`), `completesRep` on the final returnMovement/ascending phase, and
      resolves `reminderVoiceText` only when `reminderEnabled && !isPreview`.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/session_plan.dart` (buildPlan),
      `/Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/exercise.dart` (ExerciseSessionConfiguration
      may live here or in session_plan.dart — keep one home, referenced by both)
      Verify: `test/build_plan_test.dart` asserts ChestPress 2s/3s yields the exact §1.2 `phases`
      list (total rep time 5s, Cue length never added), Squat yields
      `[breathingPreparation(inhale), active(none), returnMovement(exhale)]` with `completesRep` on
      the last, a throwaway 8th exercise builds/serializes with no native change, config round-trips
      and discards old keys, preview nulls `reminderVoiceText`; `fvm flutter test test/build_plan_test.dart`
      passes.

- [ ] 4. Rewrite `WorkoutPlatform` + `NativeWorkoutPlatform` to the new contract (§3.5): expose
      `ValueListenable<SessionSnapshot> snapshot`, `loadSettings()`/`saveSettings(cfg)` with the new
      five-field shape, `start(SessionPlan)` (serializing per §1.2 under key `"plan"`), `pause`,
      `resume`, `stop`. Remove `WorkoutSettings`, `WorkoutMode`, `WorkoutState`, `ExerciseCatalog`
      and the old `start(settings, {preview})` signature from `lib/workout.dart`. Decode snapshots
      via `SessionSnapshot.fromMap`.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/workout.dart`
      Verify: `fvm flutter analyze` compiles `lib/` (UI/main will be fixed in Phase B — if analyze
      must stay green here, do step 4 together with Phase B edits in one build; the implementer runs
      `fvm flutter analyze` and resolves errors before marking done). Add a `test/workout_test.dart`
      case mocking the `rep_breath/control` channel asserting `start` sends `{plan: {...}}` with the
      §1.2 shape.

## Phase B — ViewModel wiring + UI terminology + reminder + test migration (strategies 6, 7, 8)

- [ ] 5. Rewire `lib/main.dart` (`WorkoutHome`) to hold `ExerciseSessionConfiguration` +
      `SessionSnapshot`, build a `SessionPlan` via `buildPlan` on start, and derive the workout-view
      boolean from `snapshot.state ∈ {reminder, countdown, breathingPreparation, firstPhase,
      secondPhase, repCompleted, paused}` (§5.4). `exerciseName` from `ExerciseRepository`.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/main.dart`
      Verify: part of the Phase B build; `fvm flutter analyze` clean after step 6.

- [ ] 6. Rebuild the UI on `SessionSnapshot` (§5.1–5.3): settings screen removes the "시작 순서" and
      "모드" segments and `_formatHalf`; adds whole-second action-language steppers (labels from the
      selected exercise's template phases), a repository-driven always-active exercise dropdown, a
      breathing ON/OFF toggle with verbatim helper "동작이 바뀔 때 들이마시고 내쉬는 타이밍을
      알려드려요.", and a plain reminder ON/OFF toggle; keeps "한 번 미리 듣기". Session screen becomes
      the eyes-free layout (exercise name / rep count / action-language phase label / STOP +
      pause/resume), renders snapshot states, maps `completed`→`stopped`, `error`→retry card,
      `unsupported`→terminal no-retry card; ring rebinds to `currentPhaseType`/`state` with a legacy-
      key comment on the retained glow asset names (finding #13). No "수축"/"이완" string remains.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/ui/settings_screen.dart`,
      `/Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/ui/session_screen.dart`
      Verify: `fvm flutter analyze` → no issues (whole `lib/` builds).

- [ ] 7. Migrate the test suite to the new model/UI (NFR-12.4): rewrite `workout_test.dart`
      (drop half-second asserts; add config + buildPlan + snapshot coverage), `app_test.dart`
      (rewrite "수축 · 내쉬기"/"이완 · 들이쉬기"/"이완 먼저"/"시작 순서"/"0.5 second increments" to the
      action-language + whole-second UI; keep preview/start/pause/resume/stop, count display,
      error-retry, system-back; add an `unsupported` no-retry case), `reminder_mode_test.dart` (mode
      segment → plain reminder ON/OFF), `settings_scroll_test.dart` and `ring_reverse_test.dart`
      (adapt selectors; ring `reversed` now from `currentPhaseType=="returnMovement"`). Update the
      fakes to the new `WorkoutPlatform` interface.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/test/workout_test.dart`,
      `/Users/kts/Desktop/TigerCompany/Project/rep_breath/test/app_test.dart`,
      `/Users/kts/Desktop/TigerCompany/Project/rep_breath/test/reminder_mode_test.dart`,
      `/Users/kts/Desktop/TigerCompany/Project/rep_breath/test/settings_scroll_test.dart`,
      `/Users/kts/Desktop/TigerCompany/Project/rep_breath/test/ring_reverse_test.dart`
      Verify: `fvm flutter test` → all tests pass; `fvm flutter analyze` → no issues.

## Phase C — Audio assets / tooling (strategies 3, 4 assets; NFR-9)

- [ ] 8. Rework `tool/render_audio.py`: remove the half-second per-duration render loop and the
      `phase(...)`/`half` machinery; add short one-shot Cue renders (`source/inhale.mp3`→
      `rendered/inhale.wav`, `source/exhale.mp3`→`rendered/exhale.wav`, ~0.6–0.9s with fades) and two
      single short tick renders from the EXISTING beats (`source/contraction_beat.mp3`→
      `rendered/tick_active.wav`, `source/release_beat.mp3`→`rendered/tick_return.wav`, ~0.1–0.2s; no
      new recording). Delete obsolete rendered WAVs (`contraction_*`, `release_*`, `preparation_*`,
      `start_gap`). Keep rendered output committed (no ffmpeg at build).
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/tool/render_audio.py`,
      `/Users/kts/Desktop/TigerCompany/Project/rep_breath/assets/audio/rendered/*`
      Verify: `python3 tool/render_audio.py` (ffmpeg present) produces exactly `inhale.wav`,
      `exhale.wav`, `tick_active.wav`, `tick_return.wav`; `fvm flutter test` still passes
      (asset glob unchanged). If ffmpeg is unavailable, hand-produce/commit the four WAVs and note it.

## Phase D — iOS native engine (strategies 2, 3, 4 — the runtime)

- [ ] 9. Replace `RepAudio` in `AppDelegate.swift` with the generic executor and collaborators
      (same file to minimize Xcode churn): `WorkoutEngine` (decoded `[PlanPhase]`, `repCount`,
      `SessionState`, source of truth, emits the new `SessionSnapshot`), `PhaseClock` (wall-clock-
      anchored `DispatchSourceTimer` on a serial queue + continuously-playing silent keep-alive
      stream per §2.2, with start/pause/resume/stop keep-alive lifecycle and the per-second watchdog),
      `MetronomePlayer` (per-second ticks t=0..N−1, driven by the clock), `BreathingCuePlayer`
      (fire-and-forget inhale/exhale; hold/none no-op), `VoiceGuide` (ko-KR guard, Reminder/Countdown/
      Rep-count voices; 순우리말 1..20 ordinals + Sino-Korean >20 fallback; rep number at completion).
      Decode the new `{plan:...}` start arg and defensively validate per §2.8 (outer clamp 1..60).
      Implement §2.1 per-phase execution, §2.1a preview, §1.3 two-layer state + `repCompleted`
      emission, §1.4 control semantics incl. freeze-and-continue pause/resume (§2.3/CR-5.3 guard
      table), §2.6 interruption/route/foreground routing into the engine, §2.7 error handling. Keep
      `AVAudioSession .playback/.mixWithOthers`, activate/deactivate, `MPRemoteCommandCenter`,
      `UIBackgroundModes:[audio]`. NO exercise identifiers anywhere; phase advance NEVER from an
      audio/speech completion callback.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/ios/Runner/AppDelegate.swift`
      Verify: Swift typecheck/compile of the Runner target (e.g. `cd ios && xcodebuild -workspace
      Runner.xcworkspace -scheme Runner -configuration Debug -sdk iphonesimulator build
      CODE_SIGNING_ALLOWED=NO` or, if full build is blocked, `swiftc -typecheck` of the file against
      the SDK). If device/Xcode build is blocked in this environment, state that and confirm the
      source typechecks. On-device TC-4/TC-5/TC-6/TC-7 behaviors are integration-only (AC-NFR-12.3) —
      note them as manual device checks, not automated here.

## Phase E — Android kept compiling (NFR-11, approach (a) thin stub)

- [ ] 10. Reduce `WorkoutService.kt` / `RepAudio` to a thin stub (§Part 6): accept
      `loadSettings`/`saveSettings` in the new five-field shape (persist to SharedPreferences); on
      `start({plan:...})` emit exactly one new-shape snapshot with `state="unsupported"` and
      `message="iOS 전용 기능이에요. iOS 기기에서 사용해주세요."` (no foreground service, no audio
      focus); `pause`/`resume`/`stop` emit a `stopped` snapshot. Delete the old phase/metronome/Cue/
      TTS/wake-lock/media-playback/per-duration-asset code. Keep the `WorkoutService`/`EventChannel`
      wiring so Kotlin compiles. No engine port.
      Files: `/Users/kts/Desktop/TigerCompany/Project/rep_breath/android/app/src/main/kotlin/io/github/kimcookk/rep_breath/WorkoutService.kt`
      (and `MainActivity.kt` only if the start-arg wiring requires it)
      Verify: Kotlin/Gradle compile of the Android module (`cd android && ./gradlew
      compileDebugKotlin` or `fvm flutter build apk --debug`). If Gradle is blocked in this
      environment, state that and confirm the Kotlin source is consistent with the new contract.

## Cross-cutting final verification

- [ ] 11. Integration pass: run the full gate `fvm dart format lib test tool/*.py` (format only
      Dart; Python via the repo's convention), `fvm flutter analyze` (no issues), `fvm flutter test`
      (all pass). Confirm no user-visible "수축"/"이완" string and no exercise-name branching in
      `lib/` or iOS native (grep cross-check for AC-1.3/NFR-3, as a sanity check, not as the
      verification of a feature). Fix any seams between Dart, assets, iOS, and Android.
      Verify: `fvm flutter analyze` → no issues AND `fvm flutter test` → all tests pass.

## Notes / assumptions carried from the design (no stalling)

- Squat Korean action labels ("숨 참기 준비"/"앉기"/"일어서기") and descend→active/ascend→
  returnMovement mapping are design best-guess (design assumption #8); data-only, single-sourced in
  the squat template, trivially editable. Implement as-is; flag for product confirmation.
- Clamp bounds (first 1..10, second 1..15, bracing-prep fixed 2s, countdown 0..30, native outer
  1..60) are design-chosen; implement as pinned.
- Silent keep-alive + dispatch-timer background mechanism is the highest-risk item and is on-device
  verified only; unit tests cannot cover TC-6/TC-7.
- The old `preparation`/`contractionFirst`/`mode` persisted keys are discarded to defaults on load,
  not migrated (§3.4).
