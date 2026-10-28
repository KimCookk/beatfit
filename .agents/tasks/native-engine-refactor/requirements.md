# Native Engine Refactor — Requirements

## Summary

`rep_breath` is a Korean strength-training rhythm companion (Flutter UI + native audio
runtime). The guiding principle is **"explanation before the workout, only rhythm during
the workout."** During a set the user manages nothing — no rep counting, no tempo, no
breathing timing — so they can focus on form, muscle activation, and movement quality. The
app must be usable **eyes-free (screen OFF)**.

This refactor does two things at once (they are deliberately one work item):

1. **Behavioral redesign.** Replace the contraction/relaxation ("수축/이완") concept with a
   generic, data-driven two-phase model (active / returnMovement), surface each exercise's
   Korean *action language*, split the breathing sound from workout time into a short
   one-shot Cue, and own tempo with a 1-tick-per-second metronome. Korean voice throughout
   (rep count "하나/둘…", countdown "3,2,1"). **Remove the 0.5-second feature** — phase
   durations are integer seconds again.

2. **Architectural re-platforming.** Define a clean **Dart ↔ Native contract**
   (`SessionPlan`, `Phase`, `BreathingCue`, `SessionSnapshot`, control methods) and make the
   iOS native `WorkoutSessionEngine` the **single source of truth**, driven by a **native
   Phase Clock** (time axis) rather than by audio completion. Audio (breathing Cue +
   metronome) *follows* the Phase Clock. Dart converts `Exercise → SessionPlan`; native is a
   **generic executor** that knows nothing about specific exercises.

The design that follows these requirements must nail the contract concretely (fields, types,
channel message shapes, event-stream shape) before any implementation.

### Current state (grounding, as read from source)

- Channels today: `MethodChannel('rep_breath/control')` with `loadSettings / saveSettings /
  start / pause / resume / stop`; `EventChannel('rep_breath/events')` emitting
  `{status, preview, count, phase(String), remaining, message, phaseSeconds}`.
- Native (`ios/Runner/AppDelegate.swift`, `android/.../WorkoutService.kt`) advances phases
  **on audio completion** (`audioPlayerDidFinishPlaying` → next phase). This is exactly the
  mechanism being removed.
- Audio is **pre-rendered per-duration WAVs** (`contraction_2..10`, `release_2..16`,
  `preparation_tick/start`, `start_gap`) with **half-second filename keys**; rep numbers are
  **English TTS** ("one".."ten"); reminder guidance is Korean TTS.
- Settings today: `preparation`, `contractionHalf`, `releaseHalf` (×2 half-second encoding),
  `contractionFirst`, `mode` (preparation/reminder), `exerciseId`.
- iOS already declares `UIBackgroundModes: [audio]`, uses `AVAudioSession` category
  `.playback` with `.mixWithOthers`, activates/deactivates the session, and observes
  interruption / route-change / media-reset plus `MPRemoteCommandCenter`. These background
  foundations are **kept**; what changes is *what drives state*.

### Terminology (binding)

- **active phase / returnMovement phase** — internal phase types. **Never shown to the user.**
- **action language** — the per-exercise Korean words the user *does* see (e.g. ChestPress
  밀기 / 돌아오기).
- **Breathing Cue** — a short one-shot sound (스읍/후, ~0.5–1s) fired at phase entry.
- **Metronome** — 1 tick per second for the phase's integer duration.

### Scope boundaries (binding)

- **iOS first.** Native implementation and verification target iOS. Android
  (`WorkoutService.kt`) is **not a feature target this round** — see NFR-11 for exactly how
  it is kept compiling and non-crashing. Do **not** reimplement the full engine on Android.
- **Korean only, no i18n this round.** All voice and UI text stay Korean.

---

## (A) User-Facing Functional Requirements

### FR-1 — Remove contraction/relaxation; adopt generic two-phase model
A workout is modeled as two ordered phases of type `active` and `returnMovement`. The strings
"수축", "이완", "수축 시간", "이완 시간", `WorkoutMode.preparation/reminder` naming of phases, and
the internal `contraction/release` phase keys are removed from user-visible surfaces.

- AC-1.1 No user-visible string in the app contains "수축" or "이완" (settings, session
  screen, helper text, semantics labels, notification text).
- AC-1.2 The internal type names `active` / `returnMovement` are never rendered to the user;
  the user sees only action language (FR-2).
- AC-1.3 `grep` of `lib/` and iOS sources shows no exercise-name or phase branching on the
  old `contraction`/`release` string in view or timing logic (see NFR-3).

### FR-2 — Per-exercise action language
Each exercise shows its own action words for its two phases. The MVP catalog is exactly:

| Exercise | firstPhase (active) | secondPhase (returnMovement) |
|---|---|---|
| ChestPress | 밀기 | 돌아오기 |
| LatPulldown | 당기기 | 돌아오기 |
| ShoulderPress | 밀어올리기 | 내려오기 |
| LegPress | 밀기 | 돌아오기 |
| LegCurl | 다리 접기 | 다리 펴기 |
| BicepCurl | 팔 접기 | 팔 내리기 |
| Squat | *(bracing, see FR-5)* | |

- AC-2.1 Selecting an exercise shows its two action-language labels on the settings screen
  (e.g. ChestPress "밀기 2초" / "돌아오기 3초").
- AC-2.2 During the workout the session screen shows the *current phase's* action-language
  word, not "수축/이완" and not "active/returnMovement".
- AC-2.3 The seven exercises above exist as **data** in the Dart catalog; adding an eighth
  requires editing only that data (no new widget, no native change — NFR-2/NFR-3).

### FR-3 — Breathing sound is a short one-shot Cue, decoupled from time
The breathing sound is **not** a tone spanning the phase. It is a short Cue (스읍 inhale / 후
exhale, ~0.5–1s) played **once at phase entry**. Its length is **independent** of phase
duration and is **never** part of time math.

- AC-3.1 Short Cue assets `inhale.wav` / `exhale.wav` are produced by **trimming**
  `assets/audio/source/inhale.mp3` / `exhale.mp3` to a short clip (adjust `tool/render_audio.py`).
- AC-3.2 Changing a phase's duration does **not** change the Cue audio or its length.
- AC-3.3 One rep's time equals `firstPhaseDuration + secondPhaseDuration` exactly; no Cue
  length is added (see FR-11 / the time-math AC in section D).
- AC-3.4 The Cue and the metronome may sound **simultaneously**; the Cue does not gate,
  delay, or shorten the metronome or the phase timer (see FR-10).

### FR-4 — Metronome owns tempo (1 tick/second)
Workout tempo is a metronome that ticks **once per second** for the phase's integer duration
(returnMovement 3s → 3 ticks; active 2s → 2 ticks). The metronome runs independently of the
breathing Cue.

- AC-4.1 The tick source is the **existing** `contraction_beat.mp3` / `release_beat.mp3` —
  **no new tick asset is created**. A short tick WAV is trimmed/rendered from them and
  repeated once per second (render-time loop or native per-second scheduling).
- AC-4.2 An N-second phase produces exactly **N** audible ticks.
- AC-4.3 The metronome is driven by the native Phase Clock (NFR-1), not by audio completion.

### FR-5 — Squat bracing exception lives in data
Squat uses a bracing breathing pattern: **Breathing Preparation (inhale Cue) → Descending
(no Cue, metronome only) → Ascending (exhale Cue, metronome) → Rep+1.**

- AC-5.1 The squat exception is expressed entirely in `BreathingPattern` **data**, not in
  any `if (exercise == 'squat')` branch in view/timer/native code.
- AC-5.2 In the Descending phase no breathing Cue plays, but the metronome still ticks per
  second for the phase duration.
- AC-5.3 The Breathing Preparation phase plays an inhale Cue and is a real state in the
  machine (NFR state `breathingPreparation`), occurring once before each squat rep.

### FR-6 — Standard breathing pattern
For chest/lat/shoulder/legpress/legcurl/bicep: **active phase → exhale Cue; returnMovement
phase → inhale Cue.** A rep is `Phase1 → Phase2 → Rep+1`.

- AC-6.1 Entering the active phase fires the exhale Cue (후); entering the returnMovement
  phase fires the inhale Cue (스읍), when breathing guidance is ON.
- AC-6.2 Completing both phases increments the rep count by exactly 1.

### FR-7 — Audio role separation
Five distinct audio roles, each with a clear trigger:

| Role | When | Source |
|---|---|---|
| Reminder Voice | once **before** the workout, only if reminder ON | Korean TTS |
| Countdown Voice | "3,2,1" start-position prep, **always** (even if reminder OFF) | Korean TTS |
| Breathing Cue | at phase entry when direction changes (inhale/exhale/hold/none) | short WAV |
| Metronome | tempo, 1 tick/sec | trimmed beat WAV |
| Rep Count Voice | when one rep cycle completes | Korean TTS |

- AC-7.1 Reminder Voice plays **at most once**, before the countdown, and **never** repeats
  during the workout.
- AC-7.2 The "3,2,1" countdown plays on every start, independent of the reminder setting.
- AC-7.3 Rep Count Voice speaks Korean ordinals "하나","둘","셋",… replacing the current
  English "one".."ten".
- AC-7.4 The rep-completion criterion is decided by exercise **data** (which phase completes
  the cycle), not by hard-coded phase order in native.

### FR-8 — Remove the 0.5-second feature
Phase durations are **integer seconds**. Remove the 0.5s stepper, the half-second (`×2`)
integer encoding, and the half-second asset filename rules.

- AC-8.1 `WorkoutSettings.contractionHalf/releaseHalf`, `contractionSeconds/releaseSeconds`,
  and `_formatHalf` are replaced by integer-second durations.
- AC-8.2 The stepper increments/decrements by whole seconds; "1.5 초" is no longer
  representable or displayable.
- AC-8.3 Rendered-asset filenames no longer encode half-seconds (`contraction_2..10` /
  `release_2..16` scheme is removed or superseded). `render_audio.py`'s "27 cues / 0.5s
  resolution" output is updated accordingly.
- AC-8.4 The existing `workout_test.dart` and `app_test.dart` assertions that encode
  half-seconds (e.g. "contraction stepper advances in 0.5 second increments",
  `contractionHalfMax = 10 → 5.0초`) are updated to integer-second semantics; no test still
  asserts half-second behavior.

### FR-9 — Breathing settings collapse to a single ON/OFF
Remove `inhaleDuration`, `exhaleDuration`, `breathingSoundDuration`, and any Cue-length
setting. Breathing settings become one toggle: **breathing guidance ON/OFF**.

- AC-9.1 No setting controls Cue length anywhere (Dart model, UI, native, storage).
- AC-9.2 The settings UI shows a single ON/OFF toggle labeled for breathing guidance, with
  helper text exactly: **"동작이 바뀔 때 들이마시고 내쉬는 타이밍을 알려드려요."**
- AC-9.3 When OFF: no breathing Cue plays in any phase, but the metronome and rep counting
  behave normally (see section D test case).

### FR-10 — Phase execution rule
On phase entry the engine: (1) determines the needed Breathing Cue, (2) if
`breathingCueEnabled` plays the Cue, (3) starts the metronome, (4) runs the configured phase
duration on the Phase Clock, (5) transitions to the next phase. The engine **must not** wait
for the Cue to finish before running the phase timer.

- AC-10.1 Phase-timer start is **not** blocked by Cue playback; Cue and metronome can
  overlap.
- AC-10.2 Phase advance is triggered by the Phase Clock elapsing the configured duration —
  **never** by a Cue or metronome audio-completion callback.

### FR-11 — Time math
One rep time = `firstPhaseDuration + secondPhaseDuration`. Breathing Cue length is never
included.

- AC-11.1 For ChestPress 밀기 2s + 돌아오기 3s, one rep's phase time is exactly 5s regardless
  of Cue length.

### FR-12 — Eyes-free session UI
The workout screen is minimal and usable with the screen off/not looked at. It shows:
**exercise name / current rep count / current Phase (action language) / STOP.** Removed from
the UI: the "준비 모드 / 리마인더 모드" toggle, the "시작 순서(수축/이완 먼저)" toggle, and the
"수축 시간/이완 시간" terms. Flow is always exercise-selection-based. Reminder is a plain
ON/OFF.

- AC-12.1 The session screen renders exercise name, rep count, current action-language phase
  label, and a STOP control; it does not depend on the user looking at the screen to keep
  progressing (NFR-7).
- AC-12.2 The settings screen no longer contains a mode segment ("준비 모드/리마인더 모드") or a
  start-order segment ("수축 먼저/이완 먼저").
- AC-12.3 Reminder ON ⇒ Start → Reminder Voice → Countdown → Workout; Reminder OFF ⇒ Start →
  Countdown → Workout. Reminder Voice never repeats mid-workout.
- AC-12.4 The existing settings/session widget tests are updated to the new controls (the
  reminder_mode_test mode-toggle and app_test "수축 · 내쉬기"/"이완 · 들이쉬기"/"이완 먼저"/"시작 순서"
  assertions must be rewritten to the new UI, not left asserting removed widgets).

### FR-13 — Session config model
Session configuration is exactly:
`ExerciseSessionConfiguration { exerciseID, firstPhaseDuration, secondPhaseDuration,
reminderEnabled, breathingCueEnabled }`. No Cue-duration field.

- AC-13.1 Persisted settings contain only those five fields plus any migration bridge; the
  removed `contractionHalf/releaseHalf/contractionFirst/mode` keys are gone or migrated.
- AC-13.2 Durations are integer seconds with sane clamps (design fixes exact bounds).

### FR-14 — Common exercise model (no branching)
Every exercise runs on the same engine and differs only in data. Recommended Dart model
(design finalizes exact Dart shape):

- `Exercise { id, name, firstPhase, secondPhase, breathingPattern, reminderCues }`
- `ExercisePhase { type(active|returnMovement), displayName(actionLanguage), breathingCue }`
- `BreathingPattern { standard, bracing }`
- `BreathingCue { inhale, exhale, hold, none }`

- AC-14.1 No per-exercise `if`/`switch` and no exercise-name String branching in view, timer,
  or native code (NFR-3 enforces the native half).
- AC-14.2 Standard vs bracing differences are encoded in `BreathingPattern` data.

---

## (B) Dart ↔ Native Contract Requirements

The design **must** define the contract concretely before implementation: exact field names,
types, nullability, allowed values, channel method signatures, and the event-stream message
shape. The contract is: **Dart builds a `SessionPlan` and sends it; native runs it and emits
`SessionSnapshot` events.** Native never computes exercise semantics.

### CR-1 — SessionPlan (Dart → Native, generic)
The plan native receives must be a fully-resolved, exercise-agnostic execution script. The
design must specify at least:

- CR-1.1 An ordered list of `Phase` entries that the generic executor runs in order and then
  loops for the next rep. Each `Phase` carries: integer `durationSeconds`, an optional
  `breathingCue` reference, a `metronomeTickSource` (which trimmed beat asset), a
  `displayLabel` (action-language string to echo back in snapshots), and a
  `completesRep` flag (which phase boundary increments the rep — encodes the standard vs
  squat-bracing rep rule as data).
- CR-1.2 Session-level fields: `reminderEnabled`, optional `reminderVoiceText` (Korean,
  resolved in Dart), `breathingCueEnabled`, `countdownSeconds`, and the rep-count voice
  vocabulary or a flag telling native to speak Korean ordinals.
- CR-1.3 The plan must carry **no exercise id/type/name** that native branches on. A
  `displayLabel` string is data to echo, not a switch key. Native must be able to run a plan
  for an exercise it has never heard of.
- CR-1.4 The design must state the exact wire encoding (the `MethodChannel` argument map
  shape) for `SessionPlan`, including how nested `Phase` and `BreathingCue` entries are
  serialized across the platform channel (list of maps, enum-as-String, asset keys as
  Strings).

### CR-2 — Phase (contract type)
- CR-2.1 `Phase.type` ∈ {`active`, `returnMovement`} plus the squat `breathingPreparation`
  representation — the design must choose whether bracing-prep is a distinct phase type in
  the plan or an ordinary phase with `cue=inhale, cue-only, 0 ticks`-style data, and justify
  the choice. Native treats all phases uniformly regardless.
- CR-2.2 `durationSeconds` is an integer ≥ 1 (bracing-prep duration, if any, specified).

### CR-3 — BreathingCue (contract type)
- CR-3.1 `BreathingCue` ∈ {`inhale`, `exhale`, `hold`, `none`} mapped to concrete short
  asset keys (`inhale.wav`, `exhale.wav`, or silence/no-op for `hold`/`none`). The design
  states the mapping and what `hold`/`none` mean audibly (no sound).
- CR-3.2 Cue playback is fire-and-forget: native plays it and immediately proceeds; its
  completion is observed by nothing that changes state (NFR-1).

### CR-4 — SessionSnapshot (Native → Dart, the only source of progress)
Native emits snapshots on the event channel; Flutter renders them and computes nothing.
The design must specify the full field set, superseding today's
`{status, preview, count, phase, remaining, phaseSeconds, message}`:

- CR-4.1 At minimum: `state` (the state-machine state, NFR-4), `repCount`, `currentPhaseLabel`
  (action-language string to display), `currentPhaseType`, `remainingSecondsInPhase` (or a
  phase-progress value the ring can animate), `isPreview`, and optional `message` for errors.
- CR-4.2 Snapshot values are authoritative. Flutter must not recompute rep count, current
  phase, or remaining time from timers of its own.
- CR-4.3 The design specifies the snapshot emitted for each state transition (e.g. one on
  phase entry, one on rep completion) so the UI updates deterministically, and that the
  first snapshot after `onListen` reflects current engine state (parity with today's
  `emit()` on listen).

### CR-5 — Control methods
- CR-5.1 Control surface: `start(SessionPlan)`, `pause()`, `resume()`, `stop()`, plus
  settings persistence (`loadSettings`/`saveSettings`) as today. The design states whether
  `start` takes the full plan as its argument (preferred) and whether `preview` remains a
  flag on `start`.
- CR-5.2 `stop()` is immediate and total: Phase Clock, metronome, breathing Cue, all voices,
  and (on iOS) the audio-session deactivation all halt, and the engine emits `stopped`
  (see section D).
- CR-5.3 `pause()`/`resume()` semantics are defined concretely: what the Phase Clock does on
  pause (freeze vs restart-phase), what audio stops, and what state/snapshot is emitted. The
  design must decide and document the resume behavior (the current code restarts the phase /
  prefixes a countdown — the design chooses the new rule and justifies it).
- CR-5.4 Channel names may stay `rep_breath/control` and `rep_breath/events`; if the message
  shapes change (they do), the design documents the new shapes and the Android stub must
  match them (NFR-11).

---

## (C) Non-Functional / Architecture Constraints

### NFR-1 — Phase Clock drives state; audio follows
Native advances the state machine from a **time-based Phase Clock**, not from audio
completion. The existing `audioPlayerDidFinishPlaying → next phase` mechanism is removed.
Breathing Cue and metronome are scheduled *against* the clock and never feed back into state.

- AC-NFR-1.1 No code path advances a phase, increments a rep, or ends the session from an
  audio-player or speech-synth completion callback.
- AC-NFR-1.2 Killing/trimming/failing a Cue or tick sound does not alter phase timing (the
  clock still advances on schedule); a sound failure is handled per the error-handling rules
  below, not by stalling the clock.

### NFR-2 — Native is a generic executor
`WorkoutSessionEngine` runs an arbitrary `SessionPlan` and is the single source of truth.
Growing the catalog from 7 to 100 exercises must require **no** change to the native engine.

- AC-NFR-2.1 The native engine source contains zero references to specific exercise
  identifiers or names.
- AC-NFR-2.2 Adding a new exercise is a Dart-data-only change (new `Exercise` entry);
  verified by adding a throwaway exercise in a test/plan and confirming native runs it.

### NFR-3 — No exercise branching in native or view
No `if`/`switch` on exercise id/name/type-as-string in native code or in Flutter view/timer
code. Exercise differences live only in data.

- AC-NFR-3.1 A source scan of iOS native and `lib/ui` + `lib/workout.dart` finds no
  exercise-name string comparisons controlling behavior.

### NFR-4 — State machine
The engine implements the recommended state set:
`idle / reminder / countdown(n) / breathingPreparation / firstPhase / secondPhase /
repCompleted(n) / stopped / completed`.

- Standard flow: `idle → reminder → countdown → firstPhase → secondPhase → repCompleted →
  (repeat firstPhase…)`.
- Squat flow: `… → countdown → breathingPreparation → firstPhase → secondPhase →
  repCompleted → breathingPreparation → …`.
- AC-NFR-4.1 Each state maps to exactly one emitted `SessionSnapshot.state` value; the
  mapping is documented in the design.
- AC-NFR-4.2 `stop()` from any state transitions to `stopped` and halts everything (section D).

### NFR-5 — Clean replaceable runtime boundary
MVP keeps the native runtime, but the `SessionPlan → Runtime → SessionSnapshot` boundary must
be clean enough that a future **Dart-based background-audio runtime** could replace the
native one without changing the plan or snapshot contracts.

- AC-NFR-5.1 The `SessionPlan` and `SessionSnapshot` types are defined independently of
  iOS/AVFoundation specifics (no iOS-only field leaks into the contract).
- AC-NFR-5.2 Dart depends on an abstract `WorkoutPlatform`-style interface (as today), so a
  second implementation can be dropped in.

### NFR-6 — Background / screen-OFF continuation (top-priority test condition)
The workout must keep progressing with the **screen locked, app backgrounded**. The existing
iOS background-audio foundations are preserved: `UIBackgroundModes: [audio]`,
`AVAudioSession` `.playback` with `.mixWithOthers`, session activation on start and
deactivation on stop, and the lock-screen `MPRemoteCommandCenter` controls.

- AC-NFR-6.1 With the screen locked, phases advance, the metronome ticks, Cues fire, and rep
  count increments on schedule (verified on-device).
- AC-NFR-6.2 The Phase Clock must remain accurate while backgrounded; the design specifies
  the clock mechanism that survives backgrounding (e.g. an audio-render-thread tick,
  wall-clock anchoring, or a keep-alive sound) rather than relying on UI-thread timers that
  the OS throttles. **This is the primary risk of moving off audio-completion and the design
  must address it explicitly.**

### NFR-7 — Foreground-return snapshot restore
On returning to foreground, the UI must reflect the engine's current state exactly (rep
count, current phase, remaining) from the latest `SessionSnapshot` — never a recomputed or
stale value.

- AC-NFR-7.1 Re-subscribing to the event channel yields an immediate snapshot of current
  engine state (parity with today's emit-on-`onListen`).
- AC-NFR-7.2 The displayed rep count/phase after foreground return equals the native engine's
  values.

### NFR-8 — Interruption handling
Phone calls, other-audio interruptions, and headphone connect/disconnect are handled. The
current policy (interruption / `oldDeviceUnavailable` route change → pause; never
auto-resume; media-services-reset → error) is preserved unless the design deliberately
changes it with justification.

- AC-NFR-8.1 An interruption pauses the session (Phase Clock + metronome + Cue + voice) and
  does not silently continue counting.
- AC-NFR-8.2 Unplugging headphones pauses rather than blasting the speaker.
- AC-NFR-8.3 After an interruption ends, the app does **not** auto-resume; the user resumes
  explicitly (lock-screen or in-app control).

### NFR-9 — Audio assets / tooling
- AC-NFR-9.1 `tool/render_audio.py` is updated to (a) trim short `inhale.wav`/`exhale.wav`
  Cues from the source MP3s and (b) produce a short per-second tick WAV from the **existing**
  `contraction_beat.mp3`/`release_beat.mp3` — with **no new tick recording added**.
- AC-NFR-9.2 The half-second per-duration render scheme is removed/replaced; rendered assets
  committed so app builds don't require ffmpeg (preserve current no-ffmpeg-at-build property).
- AC-NFR-9.3 `pubspec.yaml` asset globs still cover the rendered output directory.

### NFR-10 — Korean voice only
All spoken output is Korean (reminder, 3-2-1 countdown, rep ordinals). The iOS voice-data
guard that currently requires `en-US` is replaced by a `ko-KR` guard; a missing Korean voice
produces a clear Korean error message (not a crash).

- AC-NFR-10.1 No English TTS utterance remains ("one".."ten" is gone).
- AC-NFR-10.2 Missing `ko-KR` voice data surfaces the existing-style Korean error through the
  snapshot `message`, and the session does not start.

### NFR-11 — Android kept compiling, not reimplemented
Android is not a feature target. `WorkoutService.kt`/`RepAudio` must still **compile** and
**not crash** against the new channel contract. The design must pick and document **one**
approach:
(a) a thin stub that acknowledges control calls and emits a single `unsupported`/`stopped`
snapshot with a Korean "iOS 전용" message; or
(b) keep the old behavior behind the old message shape while the Dart side sends the new one,
explicitly reconciling the mismatch; or
(c) minimal adaptation to the new snapshot/plan shape without the new audio behavior.
Approach (a) is recommended for a clean break; the design states the choice and why.

- AC-NFR-11.1 `flutter build`/Kotlin compilation of the Android module succeeds.
- AC-NFR-11.2 Invoking `start` on Android does not crash; it emits a defined snapshot the
  Dart layer can render without exceptions.
- AC-NFR-11.3 No time is spent porting the Phase Clock / metronome / Cue engine to Android.

### NFR-12 — Testability
- AC-NFR-12.1 Dart-side unit-testable in isolation: `Exercise → SessionPlan` conversion,
  the catalog, `ExerciseSessionConfiguration` persistence round-trip, and snapshot decoding
  are pure Dart and covered by `flutter test` (no device).
- AC-NFR-12.2 Widget tests cover the new settings UI (breathing ON/OFF + helper text, no
  mode/order toggles) and the eyes-free session screen (name / rep / action-language phase /
  STOP) using a fake platform emitting `SessionSnapshot`s.
- AC-NFR-12.3 Time-accuracy, screen-OFF continuation, and interruption behaviors are called
  out as **integration/on-device** tests (not unit-testable); the design notes this split.
- AC-NFR-12.4 The existing test suite is migrated: tests asserting removed concepts
  (half-second stepper, "수축/이완", mode toggle, English numbers, guidance phase) are rewritten
  to the new model rather than deleted wholesale, preserving coverage of settings
  persistence, preview/start/pause/resume/stop, count display, and error-retry.

---

## (D) Key Test Cases (from spec item 30 — each must be testable)

These are the acceptance scenarios the implementation must satisfy. On-device items are
flagged; the rest are automatable with a fake platform or native unit harness.

- TC-1 (ChestPress, breathing ON) — Start a ChestPress session with 밀기 = 2s,
  돌아오기 = 3s.
  - TC-1.1 Entering 밀기 (active): exhale Cue (후) fires once **and** exactly **2** metronome
    ticks occur over 2s.
  - TC-1.2 Entering 돌아오기 (returnMovement): inhale Cue (스읍) fires once **and** exactly
    **3** ticks occur over 3s.
  - TC-1.3 After 돌아오기 completes, rep count = **1**.
  - TC-1.4 Total phase time for the rep = **5s** (Cue length excluded).

- TC-2 (Breathing OFF) — Same exercise with breathing guidance OFF.
  - TC-2.1 **No** breathing Cue plays in either phase.
  - TC-2.2 The metronome ticks normally (2 then 3).
  - TC-2.3 Rep counting is unchanged (reaches 1 after both phases).

- TC-3 (Reminder OFF) — Start with reminder OFF.
  - TC-3.1 Flow is Start → Countdown("3,2,1") → Workout, with **no** Reminder Voice.
  - TC-3.2 With reminder ON, flow is Start → Reminder Voice → Countdown → Workout, Reminder
    Voice exactly once.

- TC-4 (Stop in any phase) — Issue `stop()` while in countdown, firstPhase, secondPhase,
  breathingPreparation, or repCompleted.
  - TC-4.1 Phase Clock, metronome, breathing Cue, and all voices halt immediately.
  - TC-4.2 Engine state becomes `stopped` and a corresponding `SessionSnapshot` is emitted.
  - TC-4.3 (iOS, on-device) the audio session is deactivated and lock-screen Now-Playing is
    cleared.

- TC-5 (Squat bracing) — Start a Squat session.
  - TC-5.1 Sequence per rep: Breathing Preparation plays **inhale** Cue → Descending plays
    **no** Cue but metronome ticks per second → Ascending plays **exhale** Cue with
    metronome → rep count increments.
  - TC-5.2 The bracing sequence is driven by Squat's `BreathingPattern` data; no squat-named
    branch exists in native/view (cross-check NFR-3).

- TC-6 (Screen OFF — on-device, top priority) — Lock the screen mid-set.
  - TC-6.1 Phases keep advancing, ticks keep firing, Cues keep playing, and rep count keeps
    incrementing on schedule while locked (NFR-6).
  - TC-6.2 On foreground return, the UI shows the engine's current rep/phase from the latest
    snapshot (NFR-7).

- TC-7 (Interruption — on-device) — Trigger a phone call / headphone unplug mid-set.
  - TC-7.1 The session pauses (no silent continued counting) and does not auto-resume
    (NFR-8).

---

## Out of Scope

- A full Android reimplementation of the Phase Clock / metronome / Cue engine (NFR-11).
- Internationalization / any non-Korean voice or UI (locked to Korean this round).
- A Dart-based background-audio runtime (only the clean boundary for a *future* swap is in
  scope — NFR-5).
- New exercise content beyond the seven listed, subscription/user-input exercise expansion,
  and any new tick/beat **recordings** (reuse existing sources only).
- Visual redesign of the session screen beyond making it the minimal eyes-free layout
  (name / rep / action-language phase / STOP); the existing ring/glow visuals may be kept,
  adapted, or dropped at the design's discretion as long as FR-12 holds.

---

## Assumptions (flagged for design review)

1. **One set, looping reps.** The current engine loops reps indefinitely until stop (no
   fixed rep target); `completed` in the state machine is assumed to be for future
   fixed-count support and is not reached in MVP unless the design adds a rep target.
   Flagged — confirm whether a rep/time target is in scope.
2. **Reminder Voice text source.** Assumed each `Exercise` carries its Korean `reminderCues`
   text in Dart data (resolved before `start`), mirroring today's guidance resolution. The
   design confirms the exact text per exercise.
3. **`hold`/`none` Cues are silence.** Assumed audibly no-op (used by squat Descending and
   as a default). Confirm no distinct "hold" sound is wanted.
4. **Preview retained.** The settings "한 번 미리 듣기" preview is assumed to carry over as a
   short non-counting preview of one rep; the design confirms whether preview survives the
   refactor and its exact behavior.
5. **Pause/resume rule is re-decided.** Today native restarts the phase (or prefixes a 3s
   countdown) on resume. Assumed the design will define a new, simpler rule
   (freeze-and-continue the Phase Clock is recommended for eyes-free use); flagged for the
   design to choose explicitly.
6. **Metronome tick timing within a phase.** Assumed ticks fire at second boundaries
   (t=0,1,2,… up to duration−1, or 1..N); the design fixes the exact offsets and whether a
   tick coincides with phase entry alongside the Cue.
7. **Settings migration.** Assumed old persisted keys (`contractionHalf`, etc.) are discarded
   or migrated to the new integer-second model on load; the design specifies which.
