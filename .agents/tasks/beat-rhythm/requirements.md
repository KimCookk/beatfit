# Beat Rhythm (리듬 간격 + 동작 박자) & Start-Flow Redefinition — Requirements

Source of truth: `.agents/tasks/beat-rhythm/spec.md` (Korean, §1–§42). Builds on the APPROVED
`native-engine-refactor` task (Dart↔Native `SessionPlan`/`SessionSnapshot` contract, iOS
Phase-Clock engine, Android compile-only stub) and the `reminder-mode` task (Korean reminder voice).

## Summary

Replace the per-phase integer-seconds settings (`firstPhaseDuration` 1..10 / `secondPhaseDuration`
1..15) with a single **리듬 간격** (`beatIntervalSeconds`, 0.5–2.0 s, step 0.1, default 1.0) and a
per-phase **박자** (`beatCount`, 1–5, step 1, per-exercise defaults in the Exercise Definition).
The native runtime computes each phase's duration as `beatIntervalSeconds × beatCount`, ticks the
metronome once per beat at `beatIntervalSeconds`, and keeps the breathing cue a one-shot that is
independent of time. The user-facing **시작 카운트다운** (`countdownSeconds`, 0–15, default 5) becomes
a real setting (today it is the hard-coded `kCountdownSeconds = 5`). The start flow becomes
`Reminder → 1 s transition → Countdown → 1 s transition → first phase`, with exact rules when the
reminder is OFF or the countdown is 0. The transition interval is an internal app policy
(`workoutTransitionInterval = 1 s`), never user-exposed. Native stays the single source of truth for
the time axis, including in the background, and Stop from any stage tears everything down.

### Current state (grounding — read from source, 2026-10-29)

- `lib/exercise.dart`: `ExerciseSessionConfiguration{exerciseId, firstPhaseDuration (1..10, def 2),
  secondPhaseDuration (1..15, def 3), reminderEnabled (def false), breathingCueEnabled (def true)}`.
  Single config, not per-exercise. Squat labels are `숨 참기 준비 / 앉기 / 일어서기` (spec §8/§29 use
  `내려가기 / 올라오기`). No beat defaults exist in the catalog.
- `lib/session_plan.dart`: `PlanPhase.durationSeconds:int`; `SessionPlan.countdownSeconds` is filled
  from the constant `kCountdownSeconds = 5` (clamped 0..30); squat `breathingPreparation` uses the
  fixed constant `kBracingPrepSeconds = 2`. `SessionSnapshot` exposes integer
  `remainingSecondsInPhase` / `phaseDurationSeconds`; there is no `transition` state and no beat field.
- `ios/Runner/AppDelegate.swift`: `PhaseClock` (DispatchSourceTimer, fixed 1.0 s repeat, integer
  `secondsElapsed`), `MetronomePlayer` (own 1.0 s timer, N ticks for N seconds),
  `handlePhaseElapsed` is the only advance/rep site. `start()` speaks the reminder and **immediately**
  calls `beginCountdown()`; because `VoiceGuide.speak` calls `stopSpeaking(at: .immediate)`, the
  first countdown number currently cuts the reminder off. There is no transition gap anywhere.
  Native `validatedSettings` whitelists exactly five keys (new keys would be dropped on save).
  Native decode clamps `durationSeconds` to 1..60 and `countdownSeconds` to 0..30.
- Android (`MainActivity.kt`, `WorkoutService.kt`): compile-only stub; `start` emits `unsupported`;
  stores `firstPhaseDuration` / `secondPhaseDuration` in prefs.
- `lib/ui/settings_screen.dart`: two `_TimeSetting` steppers (`'$t 초'`), exercise dropdown,
  호흡 안내 / 리마인더 toggles, preview button ("한 번 미리 듣기"), sticky 운동 시작 button.
- `lib/ui/session_screen.dart`: ring animation duration = `phaseDurationSeconds * 1000` (clamped
  300..60000 ms); countdown view shows `remainingSecondsInPhase`.
- Rendered assets: `inhale.wav` / `exhale.wav` 0.9 s, `tick_active.wav` / `tick_return.wav` 0.2 s.

### Terminology (binding)

- **리듬 간격 / `beatIntervalSeconds`** — seconds per beat. The word "BPM" never appears in UI.
- **박자 / `beatCount`** — beats a phase lasts. "Phase duration" = `beatIntervalSeconds × beatCount`.
- **시작 카운트다운 / `countdownSeconds`** — user-set seconds counted down before the workout. No new
  identifier, key, field, or user string for this concept may be named `preparation*`
  (spec §11). The squat's per-rep `breathingPreparation` phase is a **different** concept and keeps
  its name (spec §19).
- **Transition / `workoutTransitionInterval`** — internal 1.0 s silent gap between stages.
- **Stage** — one of: reminder, transition, countdown, workout phase.

---

## Functional Requirements

### FR-1 — Remove per-phase direct seconds (spec §2.1, §3)
The user can no longer set a phase's duration in seconds.
- AC-1.1 The settings screen contains no stepper whose value is formatted in seconds for a phase
  (no `'N 초'` phase stepper); `firstPhaseDuration` / `secondPhaseDuration` no longer exist in
  `ExerciseSessionConfiguration`, its `toMap`/`fromMap`/`copyWith`, the iOS `validatedSettings`,
  or the Android stub prefs.
- AC-1.2 `PlanPhase` no longer carries a user-derived integer `durationSeconds` for workout phases;
  the duration of every beat-based phase is derived from `beatIntervalSeconds × beatCount`.

### FR-2 — 리듬 간격 setting (spec §4, §6, §7)
- AC-2.1 WHEN the settings screen is shown THEN it displays a "리듬 간격" stepper whose value is
  rendered with exactly one decimal and the unit 초 (e.g. `1.0초`, `0.7초`).
- AC-2.2 The value range is 0.5–2.0 inclusive, step 0.1, default 1.0. WHEN the value is 0.5 THEN
  the [-] control is disabled; WHEN 2.0 THEN [+] is disabled.
- AC-2.3 Repeated [+]/[-] presses never produce a value that is not an exact multiple of 0.1
  (e.g. no `0.30000000000000004`, no `1.0999999`), and the displayed text always matches the value
  used to build the plan.
- AC-2.4 Changing 리듬 간격 scales every phase's duration proportionally while the phase beat ratio
  is unchanged (spec §6: 1.0 s 1박/2박 → 1 s : 2 s; 0.7 s → 0.7 s : 1.4 s).
- AC-2.5 Changes persist via `saveSettings` and are restored by `loadSettings` across app restarts.

### FR-3 — Per-phase 박자 setting (spec §5, §7, §8)
- AC-3.1 The settings screen shows one "박자" stepper per user-adjustable workout phase, labelled
  with that exercise's action-language phase label (e.g. 팔 접기 / 팔 내리기), values rendered as
  `N박`.
- AC-3.2 Range 1–5 inclusive, step 1; [-] disabled at 1, [+] disabled at 5.
- AC-3.3 Default beat counts live in the Exercise Definition (Dart catalog data) and are exactly:

  | Exercise | First phase | Second phase |
  |---|---|---|
  | 체스트 프레스 | 밀기 1박 | 돌아오기 2박 |
  | 랫 풀다운 | 당기기 1박 | 돌아오기 2박 |
  | 숄더 프레스 | 밀어올리기 1박 | 내려오기 2박 |
  | 레그 프레스 | 밀기 1박 | 돌아오기 2박 |
  | 레그 컬 | 다리 접기 1박 | 다리 펴기 2박 |
  | 바이셉 컬 | 팔 접기 1박 | 팔 내리기 2박 |
  | 스쿼트 | 내려가기 3박 | 올라오기 1박 |

- AC-3.4 Squat's descend/ascend action labels are `내려가기` / `올라오기` as in spec §8/§29
  (replacing today's `앉기` / `일어서기`) — see Ambiguity (i).
- AC-3.5 WHEN the user selects a different exercise THEN the beat steppers show that exercise's
  labels and that exercise's beat values (its catalog defaults unless the user has customised them
  per the rule chosen in Ambiguity (j)). Selecting 스쿼트 on a fresh install shows 3박 / 1박.
- AC-3.6 The user can change any beat value; the change persists and is used by the next start.
- AC-3.7 Beat defaults are data only: no `if`/`switch` on exercise id anywhere in UI, plan builder,
  or native to pick them (AC-NFR-2.1 of the prior task remains satisfied).

### FR-4 — Automatic phase duration (spec §3, §25, test cases 1–2)
- AC-4.1 Native computes `phaseDuration = beatIntervalSeconds × beatCount` for every beat-based
  phase; Dart does not compute or send a workout-phase duration.
- AC-4.2 TC-1: 리듬 1.0 s, A 1박, B 2박 ⇒ A lasts 1.0 s, B 2.0 s, one rep 3.0 s.
- AC-4.3 TC-2: 리듬 0.5 s, A 2박, B 3박 ⇒ A 1.0 s, B 1.5 s, one rep 2.5 s.
- AC-4.4 Spec §25: 0.8 s × 3박 = 2.4 s; spec §3: 0.8 s, 1박/2박 ⇒ 0.8 s / 1.6 s.
- AC-4.5 Sub-second and non-integer durations (e.g. 0.5 s, 0.7 s, 1.4 s, 2.4 s) are honoured to
  millisecond-level scheduling precision — never rounded to whole seconds (see Ambiguity (e)).
- AC-4.6 No cumulative drift: over 20 uninterrupted reps the elapsed wall-clock time equals
  `20 × Σ phaseDurations` within ±150 ms total, because phase/beat times are anchored to the wall
  clock rather than accumulated from timer fires. The schedule math is unit-testable; the absolute
  bound is an on-device check.

### FR-5 — Metronome owns the rhythm (spec §10, §42)
- AC-5.1 Within a phase of `beatCount = N`, the metronome plays exactly N ticks: one at phase entry
  (t = 0) and one at each `k × beatIntervalSeconds` for k = 1..N-1; the phase ends (next phase
  entered) at `N × beatIntervalSeconds` (spec §10 example: 0.8 s × 3 ⇒ ticks at 0, 0.8, 1.6; next
  phase at 2.4).
- AC-5.2 Metronome ticks are scheduled from the same time anchor as the Phase Clock so tick k and
  the phase boundary never drift apart within a phase.
- AC-5.3 The metronome never advances a phase or increments a rep.
- AC-5.4 A missing/undecodable tick asset is a silent, non-fatal skip; timing is unaffected.
- AC-5.5 The metronome does not tick during reminder, transition, or countdown stages.

### FR-6 — Breathing cue independent of time (spec §9, §26)
- AC-6.1 The breathing cue fires once at phase entry (per the phase's `breathingCue`; `hold`/`none`
  silent) when 호흡 안내 is ON, and is never re-fired by a beat.
- AC-6.2 Cue audio is never time-stretched, trimmed, or looped to fit the phase; its length is
  independent of `beatIntervalSeconds`, `beatCount`, and phase duration.
- AC-6.3 Phase advance never waits on cue completion. WHEN a phase is shorter than the cue
  (e.g. 0.5 s phase vs 0.9 s cue) THEN the next phase still begins on time; the cue may overlap the
  next phase's audio (overlap behaviour per existing `BreathingCuePlayer` restart semantics).
- AC-6.4 WHEN 호흡 안내 is OFF THEN no cue plays, while metronome, phase timing, and rep counting
  are unchanged.
- AC-6.5 Standard exercises: first phase fires exhale (후), second fires inhale (스읍) (spec §23/§30).
  Squat keeps its bracing cues as data.

### FR-7 — 시작 카운트다운 setting (spec §11, §12)
- AC-7.1 The settings screen shows a "시작 카운트다운" stepper rendered as `N초`; range 0–15, step 1,
  default 5; 0 is selectable; [-] disabled at 0, [+] disabled at 15.
- AC-7.2 The value is stored as `countdownSeconds` in `ExerciseSessionConfiguration`, persisted
  by `saveSettings`/`loadSettings` (Dart model, iOS `validatedSettings`, Android stub prefs), and
  sent as `SessionPlan.countdownSeconds`. `kCountdownSeconds` as the source of the plan value is
  removed (it may survive only as the default constant).
- AC-7.3 WHEN `countdownSeconds = N > 0` THEN native speaks N, N-1, …, 1 (Korean, one number per
  second, 1.0 s apart), and the countdown stage lasts exactly N seconds.
- AC-7.4 WHEN `countdownSeconds = 0` THEN no countdown stage is entered and no number voice plays
  (spec §16).
- AC-7.5 No new code identifier, map key, or user-facing string introduced for this setting is
  named `preparation*` / `준비 시간`. (Existing `breathingPreparation` is unaffected.)

### FR-8 — Transition interval (spec §13)
- AC-8.1 A single internal constant `workoutTransitionInterval = 1.0 s` defines the gap.
- AC-8.2 The transition interval is not shown, editable, or persisted in user settings.
- AC-8.3 During a transition no voice, cue, or metronome tick is started; any reminder speech has
  already completed (see FR-9.2).
- AC-8.4 The transition stage is timed by the native clock (not by Dart, not by audio completion).

### FR-9 — Start flow sequencing (spec §14–§16, §18, §30, test cases 3–5)
Let R = reminder stage present (reminder ON, non-preview, non-empty reminder text), C =
`countdownSeconds > 0`. The stage sequence after Start is exactly:

| R | C | Sequence |
|---|---|---|
| ON | >0 | reminder → transition(1 s) → countdown(C s) → transition(1 s) → first phase |
| OFF | >0 | countdown(C s) → transition(1 s) → first phase |
| ON | 0 | reminder → transition(1 s) → first phase |
| OFF | 0 | transition(1 s) → first phase |

- AC-9.1 The table above is implemented exactly. In particular: WHEN reminder is OFF THEN no
  transition precedes the countdown (spec §15); WHEN countdown is 0 THEN exactly one 1 s transition
  separates the preceding stage (reminder or Start) from the first phase — never two back-to-back
  transitions (spec §16).
- AC-9.2 The reminder stage lasts until the reminder utterance has finished (it is no longer cut
  off by the first countdown number, fixing the current behaviour); the following transition
  begins only after that point. The mechanism for detecting the end is Ambiguity (g).
- AC-9.3 TC-3 (R ON, C 5): reminder voice → ~1 s silence → 오, 사, 삼, 이, 일 (1 s apart) → ~1 s
  silence → first phase cue + first tick.
- AC-9.4 TC-4 (R OFF, C 5): 오…일 → ~1 s → first phase.
- AC-9.5 TC-5 (R ON, C 0): reminder → ~1 s → first phase; no number voice.
- AC-9.6 R OFF, C 0: Start → ~1 s → first phase.
- AC-9.7 "~1 s" means 1.0 s ± 100 ms measured from the end of the previous stage to the start of
  the next on device; in deterministic unit tests of the stage-sequence logic it is exactly 1.0 s.
- AC-9.8 The squat flow follows the same table; its first phase is `breathingPreparation`, which is
  the per-rep bracing phase and is repeated at the start of every rep, unrelated to the start
  countdown (spec §19).
- AC-9.9 Every stage boundary emits a snapshot so the UI reflects reminder / transition /
  countdown / phase states as they happen.

### FR-10 — State machine (spec §17–§19)
- AC-10.1 Native reports, at minimum, the states `idle, reminder, transition, countdown,
  breathingPreparation, firstPhase, secondPhase, repCompleted, paused, stopped, error,
  unsupported` (`completed` may remain reserved). `transition` is a new wire value serialized as
  its lowercase name.
- AC-10.2 The general flow is `idle → [reminder → transition] → [countdown] → transition →
  firstPhase → secondPhase → repCompleted → firstPhase …`; squat is `… → transition →
  breathingPreparation → firstPhase(descend) → secondPhase(ascend) → repCompleted →
  breathingPreparation …` (spec §18–§19; spec's `descendingPhase`/`ascendingPhase` map onto the
  existing position-derived `firstPhase`/`secondPhase`).
- AC-10.3 Whether `transition` carries a purpose (`afterReminder` / `beforeWorkout`) is decided in
  Ambiguity (d); either way the observable timing/audio behaviour is identical for both purposes.
- AC-10.4 `SessionState.fromMap` tolerance remains: an unknown state string decodes to a defined
  fallback without throwing (forward compatibility).

### FR-11 — Rep counting (spec §27)
- AC-11.1 Rep count increments by exactly 1 when, and only when, a phase with `completesRep: true`
  finishes; one `repCompleted` snapshot is emitted and the 순우리말 ordinal ("하나", "둘", …) is
  spoken. Reminder, transition, and countdown never affect the count.
- AC-11.2 Rep count is 0 at the first phase of every new session.

### FR-12 — Session configuration model (spec §20)
- AC-12.1 `ExerciseSessionConfiguration` holds `exerciseId`, `beatIntervalSeconds`, the per-phase
  beat counts (`firstPhaseBeatCount`, `secondPhaseBeatCount`, or a per-exercise structure per
  Ambiguity (j)), `countdownSeconds`, `reminderEnabled`, `breathingCueEnabled`.
- AC-12.2 The constructor/`fromMap` clamps every numeric field to its range (FR-2/3/7) and
  substitutes defaults for missing or wrongly-typed values; it never throws on malformed input.
- AC-12.3 Migration of persisted old settings follows Ambiguity (b); loading a map that contains
  only the old keys (`firstPhaseDuration`, `secondPhaseDuration`) never crashes and yields valid
  beat settings.

### FR-13 — SessionPlan / WorkoutPhase contract (spec §21–§23)
- AC-13.1 `SessionPlan` carries `beatIntervalSeconds` (double), `countdownSeconds` (int),
  `breathingCueEnabled`, the ordered phases, plus the existing `reminderEnabled`,
  `reminderVoiceText`, `isPreview`.
- AC-13.2 Each beat-based phase carries `beatCount` (int), `breathingCue`, `completesRep`, a
  display label, and the existing generic `type` / `metronomeTickSource`. A stable phase `id`
  (spec §21) may be added if the design needs it; native must not branch on it.
- AC-13.3 `buildPlan(bicepCurl, {1.0 s, 1박, 2박, countdown 5, cue ON})` produces phases
  equivalent to spec §23 (팔 접기 1박 exhale completesRep=false; 팔 내리기 2박 inhale
  completesRep=true), `beatIntervalSeconds = 1.0`, `countdownSeconds = 5`.
- AC-13.4 `toMap`/`fromMap` round-trip every field losslessly (doubles included; 0.7 stays 0.7).
- AC-13.5 Transition interval delivery (SessionPlan field vs native constant) per Ambiguity (a);
  it is never sourced from user settings.

### FR-14 — Settings UI (spec §28–§29)
- AC-14.1 Settings show, in order (exact layout per Ambiguity (c)): a "운동 리듬" section with
  "리듬 간격" stepper; a "동작 박자" section with one stepper per phase using the selected exercise's
  action labels; "시작 카운트다운" stepper; "리마인더" toggle; "호흡 안내" toggle; and the
  "운동 시작" primary button. The exercise selector remains available.
- AC-14.2 Steppers have ≥44×44 pt tap targets and Semantics labels announcing label + value
  (e.g. "리듬 간격 1.0초", "팔 접기 1박", "시작 카운트다운 5초"), and announce disabled at bounds.
- AC-14.3 No user-visible string contains "BPM", and no setting exposes the transition interval.
- AC-14.4 Controls are disabled while `busy`, matching existing behaviour; changing a setting while
  a preview runs stops the preview first (existing `_change` behaviour).

### FR-15 — Session screen (spec §24, §32)
- AC-15.1 The session screen renders the `transition` state without overflow/exception, with a
  calm "get ready" presentation consistent with the reminder/countdown style (no rep-count ring
  animation running); exact copy is a design decision.
- AC-15.2 The progress ring animation for a phase spans the phase's actual duration with
  millisecond precision (e.g. 0.5 s, 1.4 s), derived from the snapshot, not from integer seconds.
- AC-15.3 The countdown view shows the native-reported remaining countdown seconds.
- AC-15.4 Flutter derives every displayed position (state, rep, phase label, beat, countdown) from
  the latest `SessionSnapshot`; no Dart timer estimates workout position.

### FR-16 — Stop from any stage (spec §33)
- AC-16.1 WHEN `stop()` is called during reminder, transition, countdown, or any workout phase
  (including breathingPreparation, repCompleted, paused) THEN, before `stop()` returns: the
  countdown timer, transition timer, phase clock, metronome timer and players, breathing-cue
  players, reminder/countdown/rep TTS, and keep-alive stream are all halted; the audio session is
  deactivated; Now Playing is cleared; and a `stopped` snapshot is emitted.
- AC-16.2 After stop, no pending callback (transition end, speech-finished, countdown second,
  beat tick, phase elapse) may fire any audio or state change — including callbacks already queued
  on the main queue at the moment of stop (session-generation guard or equivalent).
- AC-16.3 A new `start()` after stop begins cleanly from the first stage of the new plan.

### FR-17 — Pause / resume and interruptions (existing behaviour, extended to new stages)
Spec does not mention pause; existing pause/resume, interruption, route-change, and remote-command
behaviour is retained.
- AC-17.1 Pause/resume in countdown and workout phases keeps the existing freeze-and-continue
  semantics, now with sub-second precision: resuming a phase continues the remaining time and the
  remaining beats on the original beat grid (no re-fired cue, no extra tick beyond the frozen grid
  position per the design's resume rule).
- AC-17.2 Behaviour of pause (and audio interruption) during `reminder` and `transition` is
  defined explicitly by the design (Ambiguity (l)); whatever is chosen, it is deterministic,
  leaves no orphaned timer or speech, and resume never skips or duplicates a stage.

---

## Non-Functional Requirements

### NFR-1 — Native is the source of truth for the time axis (spec §24, §26, §42)
- AC-N1.1 Native owns and reports: current state, countdown remaining, current phase, current beat
  (1-based) and phase beat total, rep count, and phase start / scheduled end (at least in native
  bookkeeping; exposure in the snapshot per Ambiguity (d)).
- AC-N1.2 No phase advance, rep increment, transition end, or countdown step is triggered by an
  AVAudioPlayer / AVSpeechSynthesizer completion callback. The only exception allowed is the
  reminder-end detection decided in Ambiguity (g), which may end the *reminder* stage only, and
  must have a time-based upper bound so a missing callback can never stall the session.
- AC-N1.3 `handlePhaseElapsed` (or its successor) remains the single site for phase advance and
  rep increment.

### NFR-2 — Exercise-agnostic native engine
- AC-N2.1 Native source contains no exercise ids/names as branch keys; beat counts arrive in the
  plan. Adding an exercise or changing its default beats is a Dart-data-only change.

### NFR-3 — Validation on both sides (spec §34)
- AC-N3.1 Dart: `beatIntervalSeconds` clamped to [0.5, 2.0] at 0.1 granularity, each `beatCount`
  to [1, 5], `countdownSeconds` to [0, 15]; `buildPlan` never emits values outside these.
- AC-N3.2 Native: rejects or clamps (Ambiguity (n)) any plan with `beatIntervalSeconds ≤ 0` (or
  non-finite / missing), any `beatCount < 1` (or missing), or `countdownSeconds < 0`; under no input
  does native schedule a zero/negative/NaN-length phase, divide by zero, spin a tight loop, or
  crash. If rejecting, it emits `error` with a Korean message and leaves the audio session inactive.
- AC-N3.3 Native defensive outer bounds are documented (e.g. beat interval and beat count upper
  limits) so an out-of-range but positive value cannot produce an unbounded phase.

### NFR-4 — Background / screen-off continuation (spec §31, test case 6)  **[ON-DEVICE ONLY]**
- AC-N4.1 With the screen locked / app backgrounded on a real iOS device: reminder end,
  transitions, countdown, phase clock, metronome ticks at the beat interval (including 0.5 s),
  breathing cues, and rep counting continue on time.
- AC-N4.2 The existing near-silent keep-alive mechanism is retained and active from the start of the
  reminder stage through stop, so transitions/reminder are also covered in background.

### NFR-5 — Foreground resync (spec §32, test case 6)  **[ON-DEVICE ONLY for the backgrounded part]**
- AC-N5.1 On re-subscription / foreground return, native emits an immediate snapshot; the
  displayed rep, state, phase label, and beat equal native's values (spec example: rep 8,
  secondPhase, beat 2/3).
- AC-N5.2 `SessionSnapshot.fromMap` stays tolerant: missing new fields (beat, countdown, transition
  data) decode to defaults without throwing (e.g. from the Android stub).

### NFR-6 — Android compiles
- AC-N6.1 Android Kotlin compiles against the new contract; settings keys are updated in the stub;
  `start` still emits `unsupported`. No Android engine port.

### NFR-7 — Korean only; existing conventions
- AC-N7.1 All new UI/voice text is Korean; ko-KR voice guard still gates start.
- AC-N7.2 Lowercase `.name` enum serialization is kept for every new enum value on the wire.

### NFR-8 — Testability
- AC-N8.1 Unit-testable in Dart: config clamping/defaults/migration, 0.1-step arithmetic, catalog
  beat defaults (all 7), `buildPlan` output and round-trip, snapshot decode of new fields/states.
- AC-N8.2 The start-stage sequence (the FR-9 table) and the per-phase tick schedule (FR-5) are
  expressible as pure logic (inputs → ordered list of stages/ticks with offsets) and unit-tested
  for all four R/C combinations and TC-1/TC-2 durations. The design states where this logic lives
  and how it is tested (Dart mirror test vs extracted Swift + XCTest in `ios/RunnerTests`).
- AC-N8.3 Widget tests cover the new settings layout (§28 bicep / §29 squat values, bounds
  disabling, one-decimal formatting, exercise switch updates labels/beats) and the session screen
  `transition` state.
- AC-N8.4 Existing tests asserting removed concepts (phase-seconds steppers, `kCountdownSeconds` in
  plan, integer `durationSeconds`) are migrated, not deleted without replacement.
- AC-N8.5 `fvm flutter analyze` clean, `fvm flutter test` passes, `dart format` clean, iOS simulator
  build and Android `compileDebugKotlin` succeed.

---

## Acceptance Criteria — Test Cases (spec §35–§40)

1. **TC-1** 리듬 1.0 s, A 1박, B 2박 ⇒ A 1.0 s (1 tick), B 2.0 s (2 ticks), rep = 3.0 s.
   Unit (plan + schedule logic) + on-device listening check.
2. **TC-2** 리듬 0.5 s, A 2박, B 3박 ⇒ A 1.0 s (2 ticks at 0, 0.5), B 1.5 s (3 ticks at 0, 0.5,
   1.0), rep = 2.5 s. Unit + on-device.
3. **TC-3** Reminder ON, countdown 5 ⇒ reminder (fully spoken) → 1 s → 오 사 삼 이 일 → 1 s →
   workout. Unit (stage sequence) + on-device.
4. **TC-4** Reminder OFF, countdown 5 ⇒ 오…일 → 1 s → workout; no leading transition. Unit + on-device.
5. **TC-5** Reminder ON, countdown 0 ⇒ reminder → 1 s → workout; no number voice. Unit + on-device.
6. **TC-6 [ON-DEVICE ONLY, manual]** Start a session, lock the screen: rhythm, phase transitions,
   breathing cues, and rep counting continue; unlock/foreground: displayed state equals native
   state (rep, phase, beat). Cannot be verified in the sandbox/simulator CI; must be recorded as a
   manual device check.
7. **TC-7 (derived, spec §16)** Reminder OFF, countdown 0 ⇒ Start → 1 s → workout. Unit + on-device.
8. **TC-8 (derived, spec §33)** Stop during each of reminder, transition, countdown, and a workout
   phase ⇒ silence immediately, `stopped` snapshot, no late audio. Unit where the engine logic is
   testable; on-device for audible confirmation.
9. **TC-9 (derived, spec §34)** Plans with beatInterval 0 / -1 / NaN, beatCount 0, countdown -1
   sent to native ⇒ no crash, no zero-length loop, behaviour per Ambiguity (n). Native-logic test or
   documented manual check.
10. **TC-10 (derived, spec §8/§29)** Fresh install, select each of the 7 exercises ⇒ beat steppers
    show the AC-3.3 defaults and labels. Widget test.
11. **TC-11 (derived, spec §6)** Bicep 1박/2박, change 리듬 간격 1.0 → 0.7 ⇒ plan/native durations
    0.7 s / 1.4 s. Unit.

## Acceptance Criteria — §41 Completion Criteria Traceability

| §41 criterion | Covered by |
|---|---|
| 리듬 간격 설정 가능 | FR-2, AC-14.1 |
| Phase별 박자 설정 가능 | FR-3 |
| Phase 직접 초 설정 제거 | FR-1 |
| 실제 Phase 시간 자동 계산 | FR-4, TC-1, TC-2, TC-11 |
| 사용자 시작 카운트다운 설정 가능 | FR-7 |
| Reminder → Countdown 사이 약 1초 텀 | FR-8, AC-9.1, AC-9.3, TC-3 |
| Countdown → Workout 사이 약 1초 텀 | FR-8, AC-9.1, TC-3, TC-4 |
| Reminder OFF 정상 처리 | AC-9.4, AC-9.6, TC-4, TC-7 |
| Countdown 0초 정상 처리 | AC-7.4, AC-9.5, AC-9.6, TC-5, TC-7 |
| 호흡 Cue와 Phase Duration 독립 | FR-6 |
| 메트로놈이 리듬 시간 담당 | FR-5 |
| Native Runtime이 시간축 관리 | NFR-1, AC-4.1, AC-8.4 |
| 백그라운드에서도 운동 정상 진행 | NFR-4, TC-6 **[on-device only]** |
| Rep Count 정상 작동 | FR-11 |
| Stop 시 모든 세션 요소 즉시 종료 | FR-16, TC-8 |

## Spec Section Traceability

§1–2 → all FRs · §3 → FR-1, FR-4 · §4 → FR-2 · §5 → FR-3 · §6 → AC-2.4, TC-11 · §7 → AC-2.2,
AC-3.2 · §8 → AC-3.3/3.4, TC-10 · §9 → FR-6 · §10 → FR-5 · §11–12 → FR-7 · §13 → FR-8 · §14–16 →
FR-9 · §17–19 → FR-10, AC-9.8 · §20 → FR-12 · §21–23 → FR-13 · §24 → NFR-1, FR-15 · §25 → FR-4 ·
§26 → NFR-1, AC-6.3 · §27 → FR-11 · §28–29 → FR-14 · §30 → AC-9.3, AC-6.5 · §31 → NFR-4 · §32 →
NFR-5, AC-15.4 · §33 → FR-16 · §34 → NFR-3 · §35–40 → TC-1..6 · §41 → table above · §42 → FR-5,
FR-6, NFR-1.

---

## Ambiguities the design must decide

(a) **Transition interval delivery.** Spec §22 allows passing it to native. Options: a
`transitionIntervalSeconds` field in `SessionPlan` filled from the Dart constant, or a native-only
constant. Constraint: one authoritative value, not user-settable, testable in the stage-sequence
logic. (Requirements lean: Dart constant `workoutTransitionInterval` sent in the plan, native
defensively clamps — keeps native generic and the value unit-testable from Dart.)

(b) **Migration of persisted settings.** Old keys `firstPhaseDuration`/`secondPhaseDuration`
(integer seconds). Options: discard to the selected exercise's beat defaults (precedent from the
prior task, which discarded half-second keys), or derive beats (e.g. keep beatInterval 1.0 and
`beatCount = clamp(seconds, 1, 5)`). Must also decide whether old keys are removed from
UserDefaults/Android prefs on next save. Native `validatedSettings` must whitelist the new keys.

(c) **Settings UI layout (spec §28).** Section headers "운동 리듬" and "동작 박자"; where the exercise
dropdown sits relative to them (spec mock shows the exercise name as a title); stepper widget reuse
(`_TimeSetting` generalised with a formatter, one-decimal format `'1.0초'`, `'N박'`, `'N초'`);
whether hint lines ("힘을 주는 구간"…) remain; ordering of 리마인더 vs 호흡 안내 (spec: 리마인더
then 호흡 안내; current code: 호흡 안내 then 리마인더); placement of the preview button; squat's
`breathingPreparation` has no stepper.

(d) **State/model reconciliation (spec §17–23 vs existing contract).** Decide: a single
`transition` state vs `TransitionType {afterReminder, beforeWorkout}` exposed in the snapshot;
whether to rename `PlanPhase`→`WorkoutPhase` or keep the existing name with spec fields; whether
to add phase `id`; how `SessionSnapshot` exposes current beat (1-based), beat total, beat interval,
countdown remaining, and a fractional/millisecond phase duration & remaining (today: integer
`remainingSecondsInPhase`/`phaseDurationSeconds`); whether a beat-tick snapshot is emitted per beat
(event-channel traffic at 0.5 s) or only on stage/phase change; behaviour of
`remainingSecondsInPhase` for sub-second phases.

(e) **Sub-second scheduling on the PhaseClock.** Today the clock repeats every 1.0 s and counts
integer seconds; the metronome has its own independent 1.0 s timer. Decide: clock repeat cadence
(per beat vs fixed fine tick), single shared anchor for ticks and phase end, leeway value, how
remaining time is frozen/resumed with sub-second precision, how countdown (1 s steps) and
transitions (1 s) share the same clock, and the keep-alive watchdog cadence.

(f) **Mapping the existing reminder mode to the new Reminder stage.** Reminder text, `reminderEnabled`,
preview suppression and the `reminder` state already exist; decide what changes: the reminder now
completes before the transition (fixes the current cut-off by the first countdown number), whether
pause is allowed in `reminder`, and the UI copy for the reminder stage.

(g) **Detecting the end of the reminder utterance.** AVSpeechSynthesizer duration is unknown up
front. Options: `AVSpeechSynthesizerDelegate.didFinish` (an audio-completion callback — allowed
only for ending the reminder stage, spec §26 restricts *phase* transitions) with a time-based
safety cap; or a native-estimated duration from text length. Decide the cap value and behaviour if
`didCancel`/no callback occurs, and how this interacts with background mode.

(h) **Squat `breathingPreparation` duration.** Today fixed `kBracingPrepSeconds = 2`, not
user-settable. Options: keep fixed seconds (ignoring beat interval) with a defined tick rule, or
express it as a fixed beat count in data (so it scales with 리듬 간격 — at 0.5 s it might be too short
to inhale). The contract must still allow one phase to carry a fixed duration if the former is chosen.

(i) **Squat labels.** Spec §8/§29 use `내려가기 / 올라오기`; code has `앉기 / 일어서기`. Requirement
AC-3.4 adopts spec labels; design confirms and updates tests. Preparation label `숨 참기 준비`
unchanged.

(j) **Per-exercise vs shared beat settings.** The config is one record with `exerciseId`. Decide
whether beat counts are stored per exercise (map keyed by id, defaults from catalog) or reset to the
new exercise's defaults on exercise switch; and whether `beatIntervalSeconds` / `countdownSeconds`
are global (requirement lean: global).

(k) **Preview ("한 번 미리 듣기").** Today preview skips reminder and countdown and runs the phases
once. Decide whether preview also skips transitions (lean: yes — preview runs phases only) and
confirm it uses the beat model.

(l) **Pause/interruption during `reminder` and `transition`.** Today pause in `reminder` is a no-op.
Decide pause semantics for both (no-op, freeze remaining transition, or restart the stage) and
interruption-began handling in these stages.

(m) **Session-screen presentation** of `transition` and of very short phases (ring animation at
0.5 s), and whether the current beat (e.g. "2/3") is displayed.

(n) **Native validation policy.** Reject the plan with an `error` snapshot vs clamp to defensive
bounds for invalid `beatIntervalSeconds`/`beatCount`/`countdownSeconds`; define native outer bounds.

(o) **0.1-step arithmetic representation.** Store `beatIntervalSeconds` as double rounded to one
decimal on every mutation, or internally as integer tenths (or ms) with a double on the wire.

(p) **Countdown voice wording.** Current Sino-Korean digits (오, 사, 삼, 이, 일) are kept unless
the design chooses otherwise; spec §14 shows numerals only. Also confirm countdown upper clamp
moves from native 0..30 to the 0..15 user range (Dart) with a defensive native bound.

## Out of Scope

- BPM terminology, tempo presets, or a BPM-based setting.
- User-adjustable transition interval.
- Android native engine implementation (stub only).
- i18n / non-Korean voice or UI.
- New audio assets or re-rendering cues/ticks (existing 0.9 s cues and 0.2 s ticks are reused);
  time-stretching cues.
- Fixed-rep-count / auto-complete sessions (`completed` stays reserved).
- More than two user-adjustable phases per exercise; per-phase beat interval.
- Changes to interruption policy (no auto-resume) beyond extending it to the new stages.

## Assumptions (flagged for design review)

1. `countdownSeconds` default 5 applies globally (not per exercise).
2. Reminder default remains OFF and 호흡 안내 default remains ON (current defaults; spec §28 mock
   shows both ON as an example, not as defaults).
3. The 1 s transition is silent (no tone/voice) — spec only calls it a gap.
4. "~1초" tolerance on device is ±100 ms; deterministic logic tests use exact values.
5. Rep ordinal voice timing (spoken at completion, overlapping the next phase's start) is unchanged.
6. Spec's `descendingPhase` / `ascendingPhase` names are descriptive; the wire keeps the
   position-derived `firstPhase` / `secondPhase` states.
