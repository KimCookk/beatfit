# Beat Rhythm (리듬 간격 + 동작 박자) & Start-Flow Redefinition — Technical Design

Inputs: `spec.md` (authoritative, Korean §1–§42), `requirements.md` (FR-1..17, NFR-1..8, TC-1..11,
ambiguities (a)–(p)). Builds on the APPROVED `native-engine-refactor` design (Dart↔Native
`SessionPlan`/`SessionSnapshot` contract, iOS `WorkoutEngine` + `PhaseClock`, Android compile-only
stub) and `reminder-mode`. Code read for this design (2026-10-29): `lib/exercise.dart`,
`lib/session_plan.dart`, `lib/workout.dart`, `lib/main.dart`, `lib/ui/settings_screen.dart`,
`lib/ui/session_screen.dart`, `ios/Runner/AppDelegate.swift` (all 904 lines),
`ios/RunnerTests/RunnerTests.swift`, the Xcode scheme (RunnerTests is a testable target with
`TEST_HOST = Runner.app`), `android/.../MainActivity.kt`, `WorkoutService.kt`, and every file in
`test/`.

## Overview

The per-phase integer-seconds model is replaced by a beat grid. Dart sends native one
`beatIntervalSeconds` (double, 0.5–2.0 in 0.1 steps) and, per phase, an integer `beatCount`. Native
computes `phaseDuration = beatIntervalSeconds × beatCount` and runs everything — reminder,
transitions, countdown, phases, metronome ticks — on a single rewritten `PhaseClock` that schedules
**one-shot DispatchSourceTimer deadlines computed from a monotonic anchor chain**: each beat
deadline is `segmentStart + k × interval`, and each segment (phase, countdown, transition) starts
exactly at the previous segment's *scheduled* end, so error never accumulates across beats, phases,
or reps. The metronome loses its private timer; it becomes a dumb player that the engine triggers
on clock beat events, so ticks and phase boundaries share one anchor by construction. The start
flow becomes a precomputed list of *start stages* (`reminder`, `transition(afterReminder)`,
`countdown`, `transition(beforeWorkout)`) derived by one pure function from
`(reminderPresent, countdownSeconds)`, which encodes the four spec §14–16 sequences exactly. The
reminder stage ends on the speech synthesizer's `didFinish` for *that* utterance (the only audio
callback allowed to end a stage — never a phase), bounded by a time cap. `handlePhaseElapsed`
remains the single site of phase advance and rep increment. The transition interval is a Dart
constant `workoutTransitionInterval` (1 s) sent in the plan as an app-policy field, never sourced
from user settings. The settings model gains `beatIntervalSeconds`, per-exercise beat counts with
catalog defaults, and `countdownSeconds` (0–15, default 5); old seconds keys are discarded.

Technology stack (locked): Flutter 3.44.4 / Dart 3.12.2 via `fvm`; existing method channel
`rep_breath/control` + event channel `rep_breath/events`; iOS Swift 5 in
`ios/Runner/AppDelegate.swift` (AVFoundation `AVAudioPlayer`, `AVSpeechSynthesizer` + its delegate,
`DispatchSourceTimer`, `DispatchTime` monotonic clock, `os_log`), XCTest in `ios/RunnerTests`
(`@testable import Runner`); Android Kotlin compile-only stub (`SharedPreferences`, `org.json`).
No new packages, no new audio assets, no pbxproj changes.

---

## 1. Data model and wire contract

### 1.1 Naming reconciliation with spec §17–23 (decision)

| Spec name | Decision | Reason |
|---|---|---|
| `ExerciseSessionConfiguration` (§20) | Kept; fields per §1.3 below | Same class already exists |
| `firstPhaseBeatCount` / `secondPhaseBeatCount` (§20) | Exposed as **getters** resolving the selected exercise's beats; storage is per exercise (§1.3) | Spec fields preserved as API; per-exercise storage required by AC-3.5 |
| `WorkoutPhase` (§21) | Dart `PlanPhase` is **renamed to `WorkoutPhase`** | Class is rewritten anyway (seconds→beats); adopting the spec name removes a translation layer |
| `WorkoutPhase.id`, `displayName`, `beatCount`, `breathingCue`, `completesRep` | All adopted as Dart fields **and** wire keys; `type` and `metronomeTickSource` retained | `displayLabel`→`displayName` rename keeps one vocabulary; native never branches on `id` |
| `SessionPlan` (§22) | Adds `beatIntervalSeconds`, keeps `countdownSeconds`, `breathingCueEnabled`, `phases`, `reminderEnabled`, `reminderVoiceText`, `isPreview`, adds `transitionIntervalSeconds` | §2 |
| States (§17) | Add one `transition` state; `TransitionType {afterReminder, beforeWorkout}` carried as a snapshot field, not as two states | Behaviour is identical (silent timed gap); one state keeps `main.dart`/UI switches small, while the type still lets tests and UI distinguish the two |
| `descendingPhase` / `ascendingPhase` (§19) | Not new wire states; squat keeps position-derived `firstPhase`/`secondPhase` | Engine stays exercise-agnostic (NFR-2); state is derived from phase position only |
| `phaseBeatCount` (§5) | Named `beatCount` on `WorkoutPhase` | Spec allows either |

`TransitionType` semantics are defined by **what follows** the transition: a transition followed by
the countdown is `afterReminder`; a transition followed by the first workout phase is
`beforeWorkout`. So reminder ON + countdown 0 produces exactly one transition, of type
`beforeWorkout`.

### 1.2 Enums (all serialized as lowercase `.name`, NFR-7)

```dart
enum SessionState {
  idle, reminder, transition, countdown, breathingPreparation,
  firstPhase, secondPhase, repCompleted, paused, stopped, completed, error, unsupported,
}
enum TransitionType { afterReminder, beforeWorkout }
// PhaseType, BreathingCue unchanged.
```

`SessionState.fromMap` keeps the `orElse: () => SessionState.idle` fallback (AC-10.4);
`TransitionType` decodes unknown/missing to `null`.

### 1.3 `ExerciseSessionConfiguration` (lib/exercise.dart)

```dart
@immutable
class ExerciseSessionConfiguration {
  ExerciseSessionConfiguration({
    String? exerciseId,
    double beatIntervalSeconds = defaultBeatIntervalSeconds, // fromMap / tests / spec-style callers
    int? beatIntervalTenths,          // takes precedence when non-null (copyWith, stepper)
    Map<String, PhaseBeats> phaseBeatCounts = const {},
    int countdownSeconds = defaultCountdownSeconds,
    this.reminderEnabled = false,
    this.breathingCueEnabled = true,
  });

  final String exerciseId;               // resolved via ExerciseRepository.resolveId
  final int beatIntervalTenths;          // canonical storage: 5..20
  final Map<String, PhaseBeats> phaseBeatCounts; // unmodifiable; only known ids; values clamped
  final int countdownSeconds;            // 0..15
  final bool reminderEnabled;            // default false (unchanged)
  final bool breathingCueEnabled;        // default true (unchanged)

  double get beatIntervalSeconds => beatIntervalTenths / 10;
  PhaseBeats get phaseBeats =>           // selected exercise: override ?? catalog default
      phaseBeatCounts[exerciseId] ?? ExerciseRepository.byId(exerciseId).defaultBeats;
  int get firstPhaseBeatCount => phaseBeats.first;   // spec §20 accessor
  int get secondPhaseBeatCount => phaseBeats.second; // spec §20 accessor

  static const beatIntervalMinTenths = 5, beatIntervalMaxTenths = 20;
  static const defaultBeatIntervalSeconds = 1.0;
  static const beatCountMin = 1, beatCountMax = 5;
  static const countdownMin = 0, countdownMax = 15, defaultCountdownSeconds = 5;

  ExerciseSessionConfiguration copyWith({String? exerciseId, int? beatIntervalTenths,
      int? countdownSeconds, bool? reminderEnabled, bool? breathingCueEnabled});
  /// Sets the beat counts of the CURRENTLY SELECTED exercise only.
  ExerciseSessionConfiguration withPhaseBeats({int? first, int? second});
}

@immutable
class PhaseBeats { const PhaseBeats(this.first, this.second); final int first, second; /* ==, hashCode */ }
```

Decisions:

- **0.1-step arithmetic (ambiguity (o)).** The canonical value is the integer
  `beatIntervalTenths`. The constructor resolves it as
  `tenths = (beatIntervalTenths ?? (v.isFinite ? (v * 10).round() : 10)).clamp(5, 20)` where
  `v = beatIntervalSeconds`: a non-null `beatIntervalTenths` wins and is only clamped (no double
  round-trip); otherwise the double is rounded once. `copyWith(beatIntervalTenths: t)` passes
  `t ?? this.beatIntervalTenths` straight into the `beatIntervalTenths` constructor parameter, and
  the stepper calls `copyWith(beatIntervalTenths: c.beatIntervalTenths ± 1)`, so repeated presses
  never touch a double and never accumulate float error (AC-2.3). `fromMap` keeps the double path
  (`beatIntervalSeconds` from storage). The getter
  `tenths / 10` yields the closest double to the decimal (0.7 → `0.7`), whose
  `toStringAsFixed(1)` is exact, and it is exactly what goes into the plan, so displayed text ==
  sent value. Wire value is a double (`beatIntervalSeconds`), per spec §4.
- **Per-exercise vs shared beats (ambiguity (j)).** Beat counts are stored **per exercise**
  (`phaseBeatCounts: {exerciseId: PhaseBeats}`), with catalog defaults when an exercise has no
  entry. `beatIntervalSeconds`, `countdownSeconds`, and both toggles are global. Rejected
  alternative: reset beats to the new exercise's defaults on switch — simpler, but a gym user who
  set chest press to 1/3 would lose it the moment they look at squat. Per-exercise storage costs one
  nested map; the spec §20 flat fields survive as getters, so call sites read like the spec.
- Entries are written only by `withPhaseBeats` (i.e., only for exercises the user actually touched).
  An entry equal to the catalog default is kept (harmless; no special-casing).
- **Clamping (AC-12.2).** Constructor clamps beats to 1..5, countdown to 0..15, tenths to 5..20;
  unknown exercise ids in `phaseBeatCounts` are dropped; it never throws.

`fromMap` (decoding persisted settings, tolerant):

| Key | Type | Missing / wrong type | Out of range |
|---|---|---|---|
| `exerciseId` | String | first catalog id | unknown → first catalog id |
| `beatIntervalSeconds` | num | 1.0 | round to tenths, clamp 0.5–2.0; NaN/∞ → 1.0 |
| `phaseBeatCounts` | Map<String, List<num>> (`[first, second]`) | `{}` | entry not a 2-element num list → entry dropped; values clamp 1..5; unknown id → dropped |
| `countdownSeconds` | num → int | 5 | clamp 0..15 |
| `reminderEnabled` / `breathingCueEnabled` | bool | false / true | — |
| `firstPhaseDuration`, `secondPhaseDuration` (old) | — | **ignored** (§7) | — |

`toMap()` emits exactly: `exerciseId`, `beatIntervalSeconds` (double), `phaseBeatCounts`
(`{id: [first, second]}`), `countdownSeconds`, `reminderEnabled`, `breathingCueEnabled`.

### 1.4 Exercise Definition: default beats (spec §8, ambiguity (i))

`ExercisePhase` gains `id` (String) and `defaultBeatCount` (int?, null for the non-adjustable
bracing phase). `BreathingPattern.standard` gains required `firstPhaseBeats`, `secondPhaseBeats`;
`BreathingPattern.bracing` gains `descendBeats`, `ascendBeats`. `Exercise` gains
`PhaseBeats get defaultBeats` (derived from the template's two non-prep phases — single source of
truth, same pattern as the existing `firstPhaseLabel` getter). Phase ids are generic per position:
`'active'`, `'return'`, `'bracing'` (unique within a plan; native only echoes them).

| id | name | first (active) | second (returnMovement) |
|---|---|---|---|
| chestPress | 체스트 프레스 | 밀기 1 | 돌아오기 2 |
| latPulldown | 랫 풀다운 | 당기기 1 | 돌아오기 2 |
| shoulderPress | 숄더 프레스 | 밀어올리기 1 | 내려오기 2 |
| legPress | 레그 프레스 | 밀기 1 | 돌아오기 2 |
| legCurl | 레그 컬 | 다리 접기 1 | 다리 펴기 2 |
| bicepCurl | 바이셉 컬 | 팔 접기 1 | 팔 내리기 2 |
| squat | 스쿼트 | 내려가기 3 | 올라오기 1 (prep `숨 참기 준비`, not adjustable) |

Squat labels change `앉기`→`내려가기`, `일어서기`→`올라오기` (spec §8/§29). Display names stay as
today (`바이셉 컬` etc.); the spec's unspaced names are not a requirement. Reminder text unchanged.
These are data only; nothing in UI, `buildPlan`, or native switches on exercise id (AC-3.7, NFR-2).

### 1.5 Squat `breathingPreparation` duration (ambiguity (h))

The bracing phase stays non-user-settable but becomes **beat-based** so the metronome grid is
continuous across the whole rep: `buildPlan` sets its `beatCount = ceil(20 / tenths)`, computed in
integer arithmetic as `(kBracingPrepMinTenthsOfSecond + tenths - 1) ~/ tenths` with
`kBracingPrepMinTenthsOfSecond = 20` (≥ 2.0 s, the current fixed value). Results: 0.5 s → 4 beats
(2.0 s), 0.7 → 3 (2.1 s), 1.0 → 2 (2.0 s), 1.5 → 2 (3.0 s), 2.0 → 1 (2.0 s). Max is 4, inside the
1..5 contract range. Rejected alternative: a fixed-seconds phase — it would need a second duration
mode in the contract and would break the beat grid at non-integer intervals (e.g. 0.7 s ticks
around a 2.0 s phase). `kBracingPrepSeconds` is replaced by `kBracingPrepMinTenthsOfSecond`.
Dart computes a beat *count*, not a duration; native still owns the duration math (AC-4.1).

### 1.6 `WorkoutPhase` and `SessionPlan` (lib/session_plan.dart)

```dart
const Duration workoutTransitionInterval = Duration(seconds: 1); // app policy, never user-exposed
const int kBracingPrepMinTenthsOfSecond = 20;
// kCountdownSeconds and kBracingPrepSeconds are deleted.

@immutable
class WorkoutPhase {
  final String id;                    // 'active' | 'return' | 'bracing'
  final PhaseType type;
  final String displayName;           // action-language label, echoed back by native
  final int beatCount;                // 1..5 (bracing: 1..4)
  final BreathingCue breathingCue;
  final String metronomeTickSource;   // 'tick_active' | 'tick_return'
  final bool completesRep;
}

@immutable
class SessionPlan {
  final double beatIntervalSeconds;        // 0.5..2.0, one decimal
  final int countdownSeconds;              // 0..15
  final List<WorkoutPhase> phases;
  final bool breathingCueEnabled;
  final bool reminderEnabled;
  final String? reminderVoiceText;         // null when reminder OFF or preview
  final bool isPreview;
  final double transitionIntervalSeconds;  // always workoutTransitionInterval (1.0)
}
```

Wire shape (bicep curl, spec §23 equivalent; `toMap`/`fromMap` round-trip losslessly, AC-13.4):

```json
{ "plan": {
  "beatIntervalSeconds": 1.0, "countdownSeconds": 5, "transitionIntervalSeconds": 1.0,
  "breathingCueEnabled": true, "reminderEnabled": true,
  "reminderVoiceText": "팔을 내리고 들어올릴 준비를 하세요", "isPreview": false,
  "phases": [
    {"id":"active","type":"active","displayName":"팔 접기","beatCount":1,
     "breathingCue":"exhale","metronomeTickSource":"tick_active","completesRep":false},
    {"id":"return","type":"returnMovement","displayName":"팔 내리기","beatCount":2,
     "breathingCue":"inhale","metronomeTickSource":"tick_return","completesRep":true}]}}
```

`buildPlan(exercise, cfg, {isPreview})`: active → `cfg.firstPhaseBeatCount`, returnMovement →
`cfg.secondPhaseBeatCount`, breathingPreparation → §1.5 formula; `completesRep` on
returnMovement (unchanged); `beatIntervalSeconds = cfg.beatIntervalSeconds`;
`countdownSeconds = cfg.countdownSeconds`; `transitionIntervalSeconds =
workoutTransitionInterval.inMilliseconds / 1000`; `reminderVoiceText` only when
`reminderEnabled && !isPreview` (unchanged). `fromMap` is tolerant (missing `beatCount` → 1,
missing interval → 1.0) — it exists for tests; native performs the authoritative validation.

### 1.7 `SessionSnapshot` (Native → Dart)

Integer `remainingSecondsInPhase` / `phaseDurationSeconds` are **removed** and replaced by
millisecond and beat fields. All new fields are optional on decode (missing → default), so the
Android stub and older payloads decode without throwing (AC-N5.2).

| Field | Type | Meaning / when set | Default |
|---|---|---|---|
| `state` | SessionState | as today + `transition` | idle |
| `repCount` | int | reps completed | 0 |
| `isPreview`, `message` | bool, String? | unchanged | false, null |
| `currentPhaseId` | String | workout/paused-in-phase states | '' |
| `currentPhaseLabel` | String | unchanged | '' |
| `currentPhaseType` | PhaseType? | unchanged | null |
| `transitionType` | TransitionType? | `transition` state, and `paused` when paused in a transition | null |
| `countdownRemaining` | int | `countdown` (N..1), `paused` in countdown | 0 |
| `currentBeat` | int (1-based) | **only** in workout phase states (`breathingPreparation`, `firstPhase`, `secondPhase`) and `paused` when paused in a phase; 0 in every other state (countdown position is `countdownRemaining` only) | 0 |
| `beatTotal` | int | phase `beatCount`; same non-zero rule as `currentBeat` | 0 |
| `beatIntervalMs` | int | plan interval in ms | 0 |
| `phaseDurationMs` | int | phase duration (`beatIntervalMs × beatTotal`); phase-timing rule below | 0 |
| `phaseRemainingMs` | int | `max(0, deltaNs(endNs, now) / 1e6)` at emit time (frozen value when paused in a phase); 0 if main emits after the scheduled end but before the queued `segmentEnd` is handled; phase-timing rule below | 0 |
| `phaseStartedAtMs` / `phaseEndsAtMs` | int (Unix epoch ms) | spec §24 "Phase 시작 시각 / 종료 예정 시각"; converted from the monotonic anchor at emit time with **signed** arithmetic (formula below); phase-timing rule below | 0 |

**Phase-timing rule (review round 4, Finding 4).** `phaseDurationMs`, `phaseRemainingMs`,
`phaseStartedAtMs` and `phaseEndsAtMs` are non-zero only in the workout phase states
(`breathingPreparation`, `firstPhase`, `secondPhase`) and in `paused` when `pausedFrom` is a phase
(there `phaseDurationMs` and `phaseRemainingMs` come from the frozen position and the epoch fields are
0, see below). In every other state (`idle`, `reminder`, `transition`, `countdown`, `repCompleted`,
`stopped`, `error`, and `paused` in a start stage) all four are **0**: start-stage timing is not on
the wire (the countdown position is `countdownRemaining`). `emit()` enforces this with a single
`isPhaseState` check before it reads `clock.position(nowNs:)`, so a reminder-cap, transition or
countdown segment can never leak into these fields.

**Segment-entry ordering (review round 4, Finding 1).** Every segment-entry emit happens **after**
`armSegment`, so the timing fields always describe the segment of the reported state. The fixed
order for every segment entry is **arm → emit → audio**: `enterPhase` (§4.4), every `enterStage`
kind (§3.2, §3.3), and resume (§5.3). The only emit that is not a segment entry, the
`repCompleted` snapshot in `handlePhaseElapsed`, keeps its 0 overrides (and is a non-phase state
under the rule above anyway).

Epoch conversion (review round 2, Finding 2; every subtraction via `SessionTimeline.deltaNs`,
§4.1 — `startNs < now` on every emit, so a plain `UInt64` `startNs − now` would trap):

```swift
let nowNs = DispatchTime.now().uptimeNanoseconds
let epochNowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
phaseStartedAtMs = epochNowMs + SessionTimeline.deltaNs(seg.startNs, nowNs) / 1_000_000 // ≤ now
phaseEndsAtMs    = epochNowMs + SessionTimeline.deltaNs(seg.endNs,   nowNs) / 1_000_000
phaseRemainingMs = max(0, SessionTimeline.deltaNs(seg.endNs, nowNs) / 1_000_000)
```

When paused in a phase, these come from the frozen position: `phaseRemainingMs = frozenRemainingMs`,
and the epoch fields are 0 (there is no scheduled end while paused). When paused in a start stage,
all four timing fields are 0 (phase-timing rule below). Native sends them as `Int64`
(`NSNumber`); Dart decodes them as `int` (64-bit, no loss).

`repCompleted` snapshots carry the finished phase's label with `phaseDurationMs = 0`,
`phaseRemainingMs = 0` (same as today's overrides). Emission cadence (ambiguity (d)): a snapshot is
emitted on every stage entry, every phase entry, **every beat** inside a phase (so `currentBeat`
is live; 2 events/s at 0.5 s is negligible on the event channel), every countdown second, pause,
resume, stop, error, on `onListen`, and on the explicit `requestSnapshot` control call (§5.4).
There is no other periodic emit.

Now Playing (review NIT 7): `emit()` calls `updateNowPlaying()` **only when `state` differs from
`lastNowPlayingState`** (a private `SessionState?` on the engine, reset to `nil` on stop), so
per-beat emits never rewrite `MPNowPlayingInfoCenter`. Rep-count changes always coincide with a
`repCompleted` state change, so the rep shown in Now Playing still updates.

`emitCurrentSnapshot()` (engine, main thread) is the public wrapper used by `onListen` and
`requestSnapshot`: it calls `emit()` with the same field rules as every other emit —
`phaseRemainingMs` and the epoch times are computed live from the current segment's scheduled
end (`clock.position(nowNs:) -> SegmentPosition?`, §3.1.1/§4.2; `seg` and `nowNs` in the block above
are `position.segment` / `position.nowNs`), or the frozen values when `paused` in a phase, always
subject to the phase-timing rule above. A `nil` position outside `paused` yields 0 for every timing
field.

---

## 2. Transition interval delivery (ambiguity (a))

Decision: the Dart constant `workoutTransitionInterval = Duration(seconds: 1)` in
`lib/session_plan.dart` is the single authoritative value. `buildPlan` writes it into
`SessionPlan.transitionIntervalSeconds` from the constant — never from
`ExerciseSessionConfiguration`, never persisted, never in `toMap()` of settings, never in UI
(AC-8.2, AC-13.5). Native reads it defensively: missing → 1.0; non-finite or ≤ 0 → plan rejected
(§6.2); else clamped to [0.2, 3.0]. Rationale: spec §22 explicitly allows passing it as a runtime
setting; keeping the value in Dart lets the Dart start-sequence tests use the same constant, and
keeps native policy-free. The native fallback (1.0) only covers a missing key, so there is one
source of truth in practice.

---

## 3. Start flow and state machine

### 3.1 Pure start-sequence function (single place encoding spec §14–16)

Swift (`SessionTimeline` in `AppDelegate.swift`, `internal`, §3.1.1) is the runtime
implementation; Dart (`test/support/session_timeline.dart`, test-only reference model, §11.1)
mirrors it so Dart tests pin the same table:

```dart
enum StartStageKind { reminder, transition, countdown }
class StartStage { final StartStageKind kind; final TransitionType? transitionType; final int? durationMs; }

List<StartStage> startSequence({
  required bool reminderPresent,   // reminderEnabled && !isPreview && text non-empty
  required int countdownSeconds,   // already validated >= 0
  required int transitionMs,
  required bool isPreview,
}) {
  if (isPreview) return const [];                        // preview: phases only (ambiguity (k))
  final s = <StartStage>[];
  if (reminderPresent) s.add(StartStage.reminder());     // duration = speech, capped (§3.3)
  if (countdownSeconds > 0) {
    if (reminderPresent) s.add(StartStage.transition(TransitionType.afterReminder, transitionMs));
    s.add(StartStage.countdown(countdownSeconds * 1000));
  }
  s.add(StartStage.transition(TransitionType.beforeWorkout, transitionMs));
  return s;                                              // then: phases[0]
}
```

Resulting sequences (verbatim AC-9.1 table; R = reminder present, C = countdown):

| R | C | Stages, then first phase |
|---|---|---|
| ON | 5 | reminder → transition(afterReminder, 1 s) → countdown(5 s: 오 사 삼 이 일) → transition(beforeWorkout, 1 s) → phase 0 |
| OFF | 5 | countdown(5 s) → transition(beforeWorkout, 1 s) → phase 0 (no leading transition, spec §15) |
| ON | 0 | reminder → transition(beforeWorkout, 1 s) → phase 0 (one transition, no number voice) |
| OFF | 0 | transition(beforeWorkout, 1 s) → phase 0 |

Preview skips all start stages including transitions; runs phases once (unchanged semantics,
now on the beat model).

### 3.1.1 Swift testable surface (review Finding 3)

Swift's access rules forbid an `internal` function whose signature mentions a `private` type, and
today every contract type in `AppDelegate.swift` (`PhaseType`, `BreathingCue`, `SessionState`,
`PlanPhase`, `SessionPlan`) is `private`. Decision: the **pure contract and timeline types become
`internal`** (module-visible, reachable from `RunnerTests` via `@testable import Runner`, which the
target already supports with `ENABLE_TESTABILITY = YES`). The Swift plan struct is renamed
`DecodedPlan` so it is not confused with the Dart `SessionPlan`; `PlanPhase` becomes
`WorkoutPhase`. `SessionState`, `WorkoutEngine`, `PhaseClock`, `MetronomePlayer`,
`BreathingCuePlayer`, `VoiceGuide`, `AssetLoader` stay `private` (none of them appear in an
internal signature). Exact declarations, all placed at file scope in `AppDelegate.swift`:

```swift
// internal (module-visible) so RunnerTests can `@testable import Runner`.
enum PhaseType: String { case active, returnMovement, breathingPreparation }
enum BreathingCue: String { case inhale, exhale, hold, none }
enum TransitionType: String { case afterReminder, beforeWorkout }

struct WorkoutPhase: Equatable {
  let id: String; let type: PhaseType; let displayName: String
  let beatCount: Int; let breathingCue: BreathingCue
  let metronomeTickSource: String; let completesRep: Bool
}
struct DecodedPlan: Equatable {
  let beatIntervalMs: Int; let countdownSeconds: Int; let transitionMs: Int
  let phases: [WorkoutPhase]; let breathingCueEnabled: Bool
  let reminderEnabled: Bool; let reminderVoiceText: String?; let isPreview: Bool
}
/// Associated value = offending wire key, e.g. .invalid("beatIntervalSeconds").
enum PlanRejection: Error, Equatable { case missing(String), invalid(String) }

enum StartStage: Equatable {
  case reminder
  case transition(TransitionType, durationMs: Int)
  case countdown(seconds: Int)
}
/// All times are DispatchTime uptime nanoseconds.
/// Beat-less segments (transition, reminder cap): beats == 0 and intervalNs == endNs − startNs
/// (never 0: transitionMs ≥ 200 and capMs ≥ 3000 after validation). Beat segments: intervalNs > 0.
struct Segment: Equatable {
  let token: UInt64                      // segmentToken at arm time (§4.2)
  let startNs: UInt64; let intervalNs: UInt64; let beats: Int; let endNs: UInt64; let capOnly: Bool
}
enum DueEvent: Equatable { case none, beat(Int), segmentEnd(scheduledEndNs: UInt64), heartbeat }

/// Per-segment clock bookkeeping (review round 3, Finding 1). Owned by the clock queue (§4.2.1).
/// lastBeatFired: 0-based index of the last beat delivered (beat 0 is played by the engine at entry).
/// lastHeartbeatNs: uptime of the last heartbeat (or of armSegment).
struct ClockCursor: Equatable { var lastBeatFired: Int; var lastHeartbeatNs: UInt64 }

/// Result of one `due()` evaluation. `cursor` is the bookkeeping AFTER applying `event`;
/// `nextDeadlineNs` is computed from that updated cursor (nil = do not reschedule).
struct DueResult: Equatable { let event: DueEvent; let cursor: ClockCursor; let nextDeadlineNs: UInt64? }

/// Anchor decision for the segment that follows a scheduled end.
struct Anchor: Equatable { let anchorNs: UInt64; let reanchored: Bool }

enum SessionTimeline {
  static let heartbeatNs: UInt64 = 1_000_000_000
  static let reanchorThresholdNs: UInt64 = 250_000_000

  static func startSequence(reminderPresent: Bool, countdownSeconds: Int,
                            transitionMs: Int, isPreview: Bool) -> [StartStage]
  static func phaseDurationMs(beatIntervalMs: Int, beatCount: Int) -> Int
  static func beatDeadlines(startNs: UInt64, intervalNs: UInt64, beats: Int) -> [UInt64]
  /// Signed delta a − b in ns; never traps. EVERY subtraction of two clock times (UInt64)
  /// in the clock, engine, snapshot and freeze code goes through this (§4.1).
  /// Saturating (`Int64(clamping:)`), so even |a − b| > Int64.max cannot trap.
  @inline(__always) static func deltaNs(_ a: UInt64, _ b: UInt64) -> Int64 {
    a >= b ? Int64(clamping: a - b) : -Int64(clamping: b - a)
  }
  /// Pure. The single event to deliver now, the cursor after applying it, and the next
  /// absolute deadline computed from that updated cursor (nil = stay idle). Precedence:
  ///   stale token → end → beat → heartbeat → none.
  /// - stale (segment.token != currentToken): DueResult(.none, cursor unchanged, nil).
  /// - .beat(k)   → cursor.lastBeatFired = k.
  /// - .heartbeat → cursor.lastHeartbeatNs = nowNs (not += 1 s: after a stall, no heartbeat burst).
  /// - .segmentEnd → cursor unchanged, nextDeadlineNs = nil.
  /// beats == 0: beat computation is skipped entirely; only .segmentEnd / .heartbeat / .none.
  /// now < startNs (early / out-of-order): .none, cursor unchanged, next deadline, never traps.
  /// Every delivered event moves its own deadline strictly past nowNs, so nextDeadlineNs ≤ nowNs
  /// only when a *different* event kind is already overdue; the very next fire delivers it.
  /// At most one extra immediate fire per wake (beat then heartbeat), never a loop (§4.2).
  static func due(nowNs: UInt64, segment: Segment, currentToken: UInt64,
                  cursor: ClockCursor) -> DueResult
  /// Anchor for the segment that follows `endNs`: scheduled end when
  /// deltaNs(now, end) ≤ threshold (including now < end → Anchor(end, false)); else Anchor(now, true).
  static func nextAnchor(scheduledEndNs: UInt64, nowNs: UInt64) -> Anchor
  /// 0-based beat index containing `elapsedNs`. Returns 0 when beats == 0 or intervalNs == 0;
  /// otherwise min(Int(elapsedNs / intervalNs), beats − 1) (§5.3).
  static func beatIndex(elapsedNs: UInt64, intervalNs: UInt64, beats: Int) -> Int
  static func validatePlan(_ map: [String: Any]) -> Result<DecodedPlan, PlanRejection>
}
```

`startSequence` returns `[]` for preview; its body is the Dart function above line-for-line.
`validatePlan` implements §6.2 (reject → `.failure`, clamps applied in the success value) and
contains no `os_log` or AVFoundation calls; the engine logs the rejection. `due()` also performs the
stale-segment check (token mismatch → `.none`, cursor unchanged, `nextDeadlineNs == nil`), so that
rule is XCTest-covered (§11.2).

Clock-private position types (review round 3, Finding 2). They appear in no `internal`
signature, so they stay `private` inside `AppDelegate.swift` next to `PhaseClock`:

```swift
/// Snapshot of the armed segment taken by freeze() (§5.3 formulas), before the timer is cancelled.
private struct FrozenPosition {
  let segment: Segment
  let elapsedNs: UInt64     // clamped to [0, len − 1] (§5.3)
  let beatIndex: Int        // 0-based; 0 for beat-less segments
  let remainingMs: Int64    // ≥ 0
}
/// Live read for emit(): the armed segment plus the uptime at which it was read.
/// emit derives the §1.7 fields (phaseRemainingMs, phaseStartedAtMs, phaseEndsAtMs) via deltaNs.
private struct SegmentPosition { let segment: Segment; let nowNs: UInt64 }
```

**Armed (review round 4, Finding 3).** The clock is *armed* ⇔ `currentToken != 0`. `armSegment`
sets `currentToken = segment.token` (tokens start at 1, so never 0); `cancel()` sets
`currentToken = 0` **and** `segment = nil`. A delivered `segmentEnd` changes neither, so the
finished segment stays armed (its token is still current) until main arms the next one. Since every
segment entry arms before it emits (§1.7), no segment-entry emit ever observes that window.
`PhaseClock.freeze() -> FrozenPosition?` and `PhaseClock.position(nowNs:) -> SegmentPosition?`
return `nil` **iff** `currentToken == 0` (idle, stopped, paused, or after `cancel()`). The engine
handles `nil` as follows: `pause()` with a `nil` freeze (only possible if the clock was already
cancelled) pauses with `frozenBeatIndex = 0`, `frozenRemainingMs = 0`; `emit()` with a `nil`
position uses the frozen values when `paused` and 0 for the timing fields otherwise.

### 3.2 Engine flow

`WorkoutEngine` holds `startStages: [StartStage]` and `stageIndex`. `start()` → validates and
decodes the plan (§6.2), guards ko-KR voice, activates session + keep-alive (unchanged order), sets
`generation += 1`, computes the sequence, and calls `enterStage(0)` (or `enterPhase(0, at: now)`
if the list is empty). `enterStage(i)`:

Every entry follows the **arm → emit → audio** order (§1.7, review round 4, Finding 1):

- `reminder` → `state = .reminder`, arm the cap segment, capture `(gen, seg)`, emit, then
  `voice.speakReminder(text, onFinish:)` — exactly this order (§3.3). Ends via
  `reminderDidFinish()` or the cap, whichever is first → `advanceStage(at: now)`.
- `transition(type)` → `state = .transition`, `transitionType = type`; arm a segment of 0 inner
  beats and length `transitionMs` starting at the given anchor; emit; **no** audio. End →
  `advanceStage(at: scheduledEnd)`.
- `countdown` → `state = .countdown`, `countdownRemaining = N`; arm a segment of N beats × 1000 ms;
  emit; speak N. Each beat k (1..N-1) → `countdownRemaining = N−k`, emit, speak. End →
  `advanceStage(at: scheduledEnd)`.
- `advanceStage(at:)` → `stageIndex += 1`; if past the end, `enterPhase(0, at: anchor)`.

Squat (spec §19): phase 0 of a bracing plan is `breathingPreparation`; the start stages are
identical to every other exercise. The bracing phase is part of the phase list and repeats at the
start of every rep via the existing `(index + 1) % count` loop; it is never conflated with the
countdown (the countdown is a start stage, not a phase).

General state flow (spec §18) and squat flow (§19) as reported on the wire:

```
idle → [reminder → transition(afterReminder)]? → [countdown]? → transition(beforeWorkout)
     → firstPhase → secondPhase → repCompleted → firstPhase …
idle → … → transition(beforeWorkout) → breathingPreparation → firstPhase → secondPhase
     → repCompleted → breathingPreparation …
```

`main.dart` `_workoutStates` adds `SessionState.transition` so the session view is shown.

### 3.3 Reminder end detection (ambiguities (f), (g))

`VoiceGuide` becomes an `NSObject` conforming to `AVSpeechSynthesizerDelegate`.
`speakReminder(_:onFinish:)` stores the created utterance as `reminderUtterance` and the closure.
`speechSynthesizer(_:didFinish:)` invokes the closure **only if `utterance === reminderUtterance`**
(so rep/countdown utterances never end a stage), then clears both. `didCancel` is ignored (it only
happens because we called `stopSpeaking` on stop/pause, which already handled state).
Threading (review Finding 2): `AVSpeechSynthesizer` does not guarantee the delegate thread, so the
delegate method does nothing but `DispatchQueue.main.async { closure() }`; `utterance ===
reminderUtterance` comparison and clearing happen inside that main-queue block, so
`reminderUtterance` is main-confined. Order inside `enterStage(.reminder)` is fixed (review round 2, NIT 6), because every
`armSegment` bumps `segmentToken` and a token captured earlier would always be stale (every
reminder would then silently run to the cap):

1. `state = .reminder`;
2. `segmentToken += 1; clock.armSegment(<cap segment>)` (§4.4 form, anchor = now);
3. capture `let gen = generation, seg = segmentToken` (**after** step 2);
4. emit (after the arm, §1.7; the reminder is a non-phase state, so its timing fields are 0);
5. `voice.speakReminder(text, onFinish: closure)`.

The engine's closure, with the captured `gen` and `seg`, is
`{ [weak self] in guard let self, gen == self.generation, seg == self.segmentToken,
self.state == .reminder else { return }; self.reminderDidFinish() }`. `reminderDidFinish()` calls
`clock.cancel()` (dropping the cap) and then `advanceStage(at: now)`. Safety cap:
`capMs = clamp(350 × text.count + 1500, 3000, 15000)` (≈2.3× the measured Korean rate at
`rate = 0.5`); when the cap fires first, it is logged at `.info` and the stage ends as if finished,
calling `voice.stopSpeaking()` first so the transition is truly silent. This is the only audio
callback that can end a stage, it can only end the *reminder* stage, and the cap guarantees a
missing callback cannot stall the session (AC-N1.2). Delegate callbacks are delivered while the app
is backgrounded because the audio session is active and the keep-alive is playing (same mechanism
that already keeps the clock alive); the cap timer is on the clock queue and covers the case if not.
This also fixes the current bug where the first countdown number cut the reminder off.

Reminder UI copy is unchanged (exercise name + "자세를 준비하세요").

---

## 4. PhaseClock: sub-second beat scheduling (ambiguity (e))

### 4.1 Model

The clock is rewritten as a **segment clock**. A segment is
`(startNs: UInt64, intervalNs: UInt64, beats: Int, endNs: UInt64, capOnly: Bool)` in
`DispatchTime.now().uptimeNanoseconds` (monotonic, unaffected by wall-clock changes; it advances
while the device is locked because the active audio session keeps the system from sleeping).

- Workout phase: `intervalNs = beatIntervalMs × 1_000_000`, `beats = beatCount`,
  `endNs = startNs + beats × intervalNs`.
- Countdown: `intervalNs = 1_000_000_000`, `beats = N`.
- Transition: `beats = 0` (no inner beat events), `endNs = startNs + UInt64(transitionMs) ×
  1_000_000`, **`intervalNs = endNs − startNs`** (= transitionMs × 1e6, ≥ 200 ms after §6.2 clamp).
- Reminder cap: `capOnly = true`, `beats = 0`, `endNs = startNs + UInt64(capMs) × 1_000_000`,
  **`intervalNs = endNs − startNs`** (≥ 3000 ms by the cap clamp, §3.3).

So `intervalNs` is never 0 for any segment (beat segments: `beatIntervalMs ≥ 200` after the §6.2
clamp; countdown: 1 s; beat-less: the segment length). Beat-less segments are nevertheless
identified by `beats == 0`, and every beat computation (`due()`, `beatIndex`, freeze) is guarded
by `beats > 0` first, so even a hypothetical `intervalNs == 0` cannot reach a division.

`beatIntervalMs = Int((beatIntervalSeconds × 1000).rounded())` — integer milliseconds computed once
at decode, so 0.8 s → 800 ms and 0.8 × 3 → exactly 2400 ms (no float multiplication per beat).
All deadline math is integer nanoseconds: `beatDeadline(k) = startNs + UInt64(k) × intervalNs`
(additions only; no underflow possible).

**Signed-delta rule (review round 2, Finding 2).** All clock times are `UInt64`, and Swift traps
on unsigned underflow. Therefore no code subtracts two clock times with `−` directly; every
"a − b" goes through `SessionTimeline.deltaNs(a, b) -> Int64` (§3.1.1), and any value that must be
non-negative is clamped with `max(0, …)` *after* the signed delta. This applies to `due()`
(`elapsed = deltaNs(now, startNs)`; if `elapsed < 0` → `.none`, next deadline unchanged),
`nextAnchor` (`late = deltaNs(now, endNs)`; `late ≤ 250 ms`, including negative → scheduled end),
the snapshot fields (§1.7), and `freeze()` (§5.3). The only unsigned subtraction allowed is
`endNs − startNs` on a `Segment`, which is ≥ 0 by construction (`endNs = startNs + …`).

### 4.2 Scheduling

**Timer lifecycle (review round 2, Finding 3 — decision: fresh source per segment).** The clock
owns **at most one live** `DispatchSourceTimer` (`timer: DispatchSourceTimer?`, queue-confined),
on the serial `rep_breath.phaseclock` queue. This keeps today's `PhaseClock` pattern
(`cancelTimer()` = `timer?.cancel(); timer = nil`, `scheduleTimer()` = new source).

- `armSegment(_:lastBeatFired:)` (inside `queue.sync`): `timer?.cancel(); timer = nil` → store
  segment, `currentToken = segment.token`, `cursor = ClockCursor(lastBeatFired: lastBeatFired
  /* parameter, default 0 */, lastHeartbeatNs: DispatchTime.now().uptimeNanoseconds)` (arm time,
  not `startNs`: a resume rewinds `startNs` into the past, and seeding the heartbeat from it
  would make the first fire an immediate heartbeat), `first` = the "next" formula below evaluated
  on that fresh cursor → create a
  **new** `DispatchSource.makeTimerSource(queue: queue)`, `setEventHandler { [weak self] in
  self?.fire() }`, `schedule(deadline: first, repeating: .never, leeway: .milliseconds(2))`,
  `resume()` **exactly once** → `timer = newTimer`.
- Within a segment, the same source is re-`schedule`d as a one-shot after each non-terminal fire
  (`beat`, `heartbeat`, or an early `.none`); `schedule` on a resumed source is legal and replaces
  the pending deadline.
- After delivering `segmentEnd` (or when `due()` returns `nextDeadlineNs == nil`, including a stale
  token) the handler does **not** call `schedule` again: a resumed `.never` one-shot simply never
  fires again, and stays harmlessly resumed until the next `armSegment` cancels and replaces it.
- `cancel()` (inside `queue.sync`): `timer?.cancel(); timer = nil; currentToken = 0; segment = nil`
  (after this the clock is not armed, §3.1.1).
- The timer is **never suspended**: no `suspend()` call exists in the clock, so there is no
  unbalanced suspend/resume and no release of a suspended source. `freeze()` is `cancel()` plus
  reading the position; resume arms a fresh segment.
- Rejected alternative: one long-lived timer disarmed with `schedule(deadline: .distantFuture)`.
  It works too, but it diverges from the existing code and makes "cancelled vs. disarmed" a
  second state to reason about.

Deadline for the next one-shot:

```
// always evaluated on the cursor AFTER the delivered event has been applied
nextBeatDeadline = (beats > 0 && cursor.lastBeatFired + 1 < beats)
                   ? startNs + UInt64(cursor.lastBeatFired + 1) × intervalNs : +∞
next             = min(nextBeatDeadline, endNs, cursor.lastHeartbeatNs + 1 s)
```

So transition and reminder-cap segments (`beats = 0`) and the tail of a phase after its last inner
beat only wake for the heartbeat and the end. Beat indices are **0-based** on the clock: beat 0
(t = start) is played by the engine itself at segment entry, so `armSegment` initializes
`cursor.lastBeatFired = 0` (resume passes the frozen index, §5.3) and `cursor.lastHeartbeatNs` =
arm time; the snapshot's `currentBeat` is `index + 1`. On each fire, the handler evaluates the pure
function `SessionTimeline.due(nowNs:segment:currentToken:cursor:) -> DueResult` (unit-tested).
The rules are checked **in this precedence order**, and the first match is the single event
delivered:

1. **stale**: token mismatch → `.none`, cursor unchanged, `nextDeadlineNs = nil`;
2. **early**: `elapsed = deltaNs(now, startNs)`; if `elapsed < 0` (out-of-order `now`) → `.none`,
   cursor unchanged, next deadline from the formula;
3. **end**: if `now ≥ endNs` → `.segmentEnd(scheduledEndNs: endNs)` (beats are not played after the
   end, even if one is also overdue), cursor unchanged, `nextDeadlineNs = nil`;
4. **beat** (**only if `beats > 0`**): the highest beat index `k = Int(UInt64(elapsed) / intervalNs)`
   with `cursor.lastBeatFired < k < beats` → `.beat(k)`, **`cursor.lastBeatFired = k`**. If more than
   one beat was missed after a stall, intermediate beats are skipped, not burst-played. Because
   `k = ⌊elapsed / interval⌋`, the next beat deadline `start + (k+1)·interval` is strictly
   `> now`. When `beats == 0` this step is skipped entirely, so no division is evaluated;
5. **heartbeat**: if `now ≥ cursor.lastHeartbeatNs + 1 s` → `.heartbeat`,
   **`cursor.lastHeartbeatNs = now`** (not `+= 1 s`, so a stall yields one heartbeat, not a burst).
   The next heartbeat deadline `now + 1 s` is strictly `> now`. `onHeartbeat` drives the keep-alive
   watchdog only (no emit), and guarantees it runs at ≥1 Hz even during a long reminder or a
   2.0 s × 5 = 10 s phase;
6. otherwise (a fire slightly before its deadline, within leeway) → `.none`, cursor unchanged,
   next deadline from the formula (which is then `> now`).

`nextDeadlineNs` is always computed from the **returned** (post-event) cursor. **Fire handler**
(queue-local, private), in this exact order:

```swift
let r = SessionTimeline.due(nowNs: DispatchTime.now().uptimeNanoseconds,
                            segment: segment, currentToken: currentToken, cursor: cursor)
cursor = r.cursor                                   // 1. write bookkeeping back FIRST
if r.event != .none { post(r.event, seg: currentToken) }   // 2. main.async (§4.2.1); queue-owned value only
if let d = r.nextDeadlineNs {                       // 3. then reschedule the one-shot
  timer?.schedule(deadline: DispatchTime(uptimeNanoseconds: d), repeating: .never,
                  leeway: .milliseconds(2))
}
```

Progress argument (why this cannot spin): each delivered `beat`/`heartbeat` moves its own deadline
strictly past `now`, and `segmentEnd` and stale stop rescheduling. So `nextDeadlineNs ≤ now` happens
only when a *different* kind is already overdue. The immediate re-fire then delivers that kind and
moves it past `now` too. With two non-terminal kinds, a wake produces at most two events (beat,
then heartbeat). Example at 0.5 s × N, where beat 2 and the first heartbeat are both due at
t = 1.0 s: fire 1 → `.beat(2)`, next deadline = heartbeat (1.0 s, overdue); fire 2 → `.heartbeat`,
next deadline = `min(1.5 s beat, end, 2.0 s)` = 1.5 s. That order is deterministic and is asserted
in XCTest (§11.2).

After delivering `segmentEnd` the clock **does not reschedule** (see the lifecycle rules above:
the resumed one-shot never fires again and is replaced by the next `armSegment`). Only `beat`,
`heartbeat`, and an early `.none` reschedule.

#### 4.2.1 Thread ownership (review Finding 2)

Two threads touch the clock, so ownership is fixed as follows:

- **Clock queue owns all mutable clock state**: `segment`, `cursor: ClockCursor` (`lastBeatFired`, `lastHeartbeatNs`), the
  `DispatchSourceTimer`, `currentToken`, and the frozen position. These fields are read/written
  only on `rep_breath.phaseclock`.
- **Main owns all engine state**: `state`, `generation`, `segmentToken`, `stageIndex`,
  `currentPhaseIndex`, `currentBeat`, `countdownRemaining`, `repCount`, `reminderUtterance`, and all
  players. Every engine entry point (method channel, remote commands, interruption/route
  notifications, clock events, speech delegate) runs on main; notification/remote-command handlers
  already hop to main today and keep doing so.
- **Clock public API** — `armSegment(_ segment: Segment, lastBeatFired: Int = 0)`, `cancel()`, `freeze() ->
  FrozenPosition?`, `position(nowNs:) -> SegmentPosition?` (read for emit; both types and the
  `nil` rule in §3.1.1) — is called **only from
  main**, and each body runs inside `queue.sync { }`. Nothing ever calls these from the clock queue
  (the fire handler uses private queue-local helpers), so `queue.sync` cannot deadlock. The
  keep-alive player methods are unchanged (main-only, not part of the queue-owned state).
- **Segment token**: the engine owns `segmentToken: UInt64`, incremented on **every**
  `armSegment`, every `clock.cancel()`, and with every `generation` bump. The engine builds each
  `Segment` with `token: segmentToken`, and `armSegment` stores it as the clock's `currentToken`;
  `cancel()` sets `currentToken = 0` (tokens start at 1), `segment = nil`, and does `timer?.cancel(); timer = nil`
(the next `armSegment` creates a fresh source, §4.2 lifecycle; the timer is never suspended). The fire handler
  passes `currentToken` into `due()`, which returns `.none` with `nextDeadlineNs == nil` for a mismatched segment, so a
  handler mid-flight on the queue while main re-arms cannot reschedule or emit for the old segment.
- **Event delivery (review round 4, Finding 2; reviewer's preferred option)**: clock events carry
  **no generation**. Every event posted to main is `DispatchQueue.main.async { engine.handle(event,
  seg: s) }`, where `s` is the clock's queue-owned `currentToken` at the moment `due()` produced the
  event. `handle(_:seg:)` starts with `guard seg == segmentToken else { return }`. This subsumes a
  generation check: `segmentToken` is bumped on every `armSegment`, every `cancel()` **and with
  every `generation` bump** (§5.1), so any event from an earlier generation also carries an older
  token. Because main bumps `segmentToken` *before* calling `armSegment` for the next segment, any
  event already queued for the previous segment is dropped on main even if it was produced before
  the re-arm. This makes a double `segmentEnd` → double advance / double rep impossible within one
  session. **The clock queue never reads any engine property** (no `generation`, `segmentToken`,
  `state`, or plan access from the fire handler); it reads only its own queue-owned fields and
  the immutable `Segment` it was given. The reminder-finish closure is captured on main, so it keeps
  both `gen` and `seg` (§3.3).

### 4.3 No drift (AC-4.6)

The next segment's `startNs` is the finished segment's **scheduled** `endNs`, not the time the
handler ran: `enterPhase(next, at: endNs)`, `advanceStage(at: endNs)`. Lateness of an individual
fire (timer slop, main-queue latency) therefore never accumulates; over 20 reps the expected end
is exactly `start + 20 × Σ phaseDurationMs`. Exception (catch-up guard): if the handler observes
`deltaNs(now, endNs) > 250 ms` (signed; a negative value — main running before the scheduled end —
counts as on time) (e.g. a long main-thread stall; computed on main by
`SessionTimeline.nextAnchor(scheduledEndNs:nowNs:)`), the next segment is anchored at `now` and
the event is logged at `.error` ("clock re-anchored, late by X ms") — this prevents a cascade of
instantly-elapsing phases. Stages that start from an event with no scheduled time (reminder end
via speech callback, resume) anchor at `now`.

### 4.4 Metronome, cue, and phase entry (FR-5, FR-6)

`MetronomePlayer` loses its timer. It preloads one `AVAudioPlayer` per tick source on first use
(cache keyed by source; `currentTime = 0; play()` per tick). `enterPhase(i, at: startNs)`:

Order is **arm → emit → audio** (review round 4, Finding 1). In the `handlePhaseElapsed` →
`enterPhase(next, at: scheduledEndNs)` path the previous phase's segment is still armed, so emitting
before step 2 would report the old segment (`phaseRemainingMs = 0`, old start/end) and the ring
would start complete.

1. `currentPhaseIndex = i`, `currentBeat = 1`, state from position (unchanged `runningState`).
2. Arm the segment (the only `armSegment` form; §3.1.1 / §4.2.1):

   ```swift
   let intervalNs = UInt64(plan.beatIntervalMs) * 1_000_000
   segmentToken += 1
   clock.armSegment(Segment(token: segmentToken, startNs: startNs, intervalNs: intervalNs,
                            beats: phase.beatCount,
                            endNs: startNs + UInt64(phase.beatCount) * intervalNs, capOnly: false))
   ```
3. `emit()` — now reads the **new** segment, so `phaseRemainingMs ≈ phaseDurationMs` (minus any
   lateness of `now` past `startNs`) and the epoch fields are this phase's start/end.
4. If `breathingCueEnabled` and cue ∉ {hold, none}: `cuePlayer.fire(cue)` — one-shot, never
   restarted by beats, never stretched/trimmed/looped (AC-6.1/6.2). If the phase is shorter than
   the 0.9 s cue (0.5 s × 1), the next phase's cue restarts the player per existing
   `BreathingCuePlayer` semantics; phase timing never waits on it (AC-6.3).
5. `metronome.tick(phase.metronomeTickSource)` — tick for beat 1 at t = 0.

The start stages use the same form:

```swift
// countdown (N > 0)
segmentToken += 1
clock.armSegment(Segment(token: segmentToken, startNs: anchor, intervalNs: 1_000_000_000,
                         beats: N, endNs: anchor + UInt64(N) * 1_000_000_000, capOnly: false))
// transition
let lenNs = UInt64(plan.transitionMs) * 1_000_000
segmentToken += 1
clock.armSegment(Segment(token: segmentToken, startNs: anchor, intervalNs: lenNs,
                         beats: 0, endNs: anchor + lenNs, capOnly: false))
// reminder cap (anchor = now)
let capNs = UInt64(capMs) * 1_000_000
segmentToken += 1
clock.armSegment(Segment(token: segmentToken, startNs: anchor, intervalNs: capNs,
                         beats: 0, endNs: anchor + capNs, capOnly: true))
```

Resume (§5.3) builds its segment the same way with the rewound `startNs` and then seeds the clock's
`cursor.lastBeatFired` through `armSegment(_:lastBeatFired:)`'s default-0 parameter (the only overload;
`armSegment(seg)` ≡ `armSegment(seg, lastBeatFired: 0)`).

`onBeat(k)` in a phase → `currentBeat = k + 1`, `metronome.tick(source)`, emit. So a phase of N
beats plays exactly N ticks at `0, I, …, (N−1)·I` and ends at `N·I` (spec §10: 0.8 s × 3 → ticks at
0, 0.8, 1.6; next phase at 2.4). The metronome never ticks in reminder/transition/countdown (only
`enterPhase` and phase-beat events call it, AC-5.5) and can never advance a phase (AC-5.3). A
missing tick asset is a silent skip (unchanged).

### 4.5 `handlePhaseElapsed` remains the single advance/rep site (NFR-1.3)

`onSegmentEnd` in a workout phase calls `handlePhaseElapsed(scheduledEndNs:)`, whose body is the
existing logic plus the anchor: preview → `enterPhase(next, at:)` or `stop()` after the last phase;
otherwise if `completesRep` → `repCount += 1`, `state = .repCompleted`, emit (one snapshot),
`voice.speakRepCount`, then `enterPhase((i + 1) % count, at: scheduledEndNs)`. No other code path
increments `repCount` or changes `currentPhaseIndex` (except `start()` resetting to 0). Start-stage
segment ends go to `advanceStage`, never to `handlePhaseElapsed`. No audio completion callback is
wired to either (the reminder `didFinish` only reaches `advanceStage` while in the reminder stage).

---

## 5. Stop, pause/resume, background, foreground

### 5.1 Session generation guard (AC-16.2)

Two main-owned counters guard every asynchronous callback (§4.2.1):

- `generation: UInt64` increments on `start`, `stop`, `pause`, `resume`, and `fail` (session
  boundaries).
- `segmentToken: UInt64` increments on every `armSegment`, every `clock.cancel()`, and with every
  `generation` bump (segment boundaries **within** a session: stage → stage, phase → phase).

Clock events carry only `seg` (the clock's queue-owned `currentToken`, §4.2.1) and their handler
guards `seg == segmentToken`; because `segmentToken` is bumped with every `generation` bump, this
also rejects events from an earlier generation. The reminder-finish closure, captured on main,
carries `(gen, seg)` and guards `gen == generation, seg == segmentToken`, and additionally requires
`state == .reminder`. `PhaseClock.cancel()` (via
`queue.sync`) cancels the timer and clears `currentToken`, so a handler already executing on the
clock queue sees a token mismatch in `due()` and neither reschedules nor emits; anything it already
posted is dropped on main by the `seg` guard.

### 5.2 Stop from any state (FR-16, spec §33)

`stopEverything(emitState:)` (valid from idle, reminder, transition, countdown, any phase,
repCompleted, paused, error): `generation += 1` → `clock.cancel()` (covers reminder cap,
transition, countdown, phase clock) → `metronome.stopAll()` → `cuePlayer.stopAll()` →
`voice.stopSpeaking()` (reminder, countdown, rep TTS; delegate `didCancel` ignored) →
`clock.stopKeepAlive()` → deactivate session (`notifyOthersOnDeactivation`) → clear
`startStages`, `transitionType`, `countdownRemaining`, beat fields → `state = .stopped`, emit →
Now Playing cleared by `updateNowPlaying`. All synchronous on main before `stop()` returns. A new
`start()` begins from stage 0 of the new plan (AC-16.3).

### 5.3 Pause / resume (FR-17, ambiguity (l))

`pause()` is now allowed in `reminder`, `transition`, `countdown`, `breathingPreparation`,
`firstPhase`, `secondPhase`, `repCompleted` (no-op elsewhere). It records `pausedFrom` (stage kind
or phase), freezes the clock via `clock.freeze() -> FrozenPosition?` (type in §3.1.1) — inside
`queue.sync`: if no segment is armed return `nil`; otherwise compute the position below into
`FrozenPosition(segment:elapsedNs:beatIndex:remainingMs:)`, then `cancel()` (§4.2 lifecycle). The
engine stores the result as `frozen` and reads `frozen.beatIndex` / `frozen.remainingMs` /
`frozen.segment` (written below as `frozenBeatIndex`, etc.). Freeze arithmetic is signed (§4.1 rule; `pause()` can land between
the clock's end fire and main handling it, so `now > endNs` is possible, as is `now < startNs`
for an out-of-order read):

```swift
let nowNs = DispatchTime.now().uptimeNanoseconds
let lenNs = Int64(seg.endNs - seg.startNs)                 // ≥ 0 by construction
frozenElapsedNs   = UInt64(max(0, min(SessionTimeline.deltaNs(nowNs, seg.startNs), lenNs - 1)))
frozenBeatIndex   = SessionTimeline.beatIndex(elapsedNs: frozenElapsedNs,
                                              intervalNs: seg.intervalNs, beats: seg.beats)
                    // 0-based; 0 for beat-less segments (beats == 0), never −1, never ÷0
frozenRemainingMs = max(0, SessionTimeline.deltaNs(seg.endNs, nowNs) / 1_000_000)
```

For beat-less segments (transition, reminder cap) `frozenBeatIndex` is therefore always 0 and is
not used by resume (those stages restart, table below). Then the engine performs the
existing teardown (keep-alive off, metronome/cue/voice stopped, session deactivated),
`generation += 1`, `state = .paused`, emit (snapshot keeps the phase/countdown/transition fields of
the frozen position). Resume rules (deterministic; no stage skipped or duplicated):

| Paused in | Resume behaviour | Reason |
|---|---|---|
| reminder | Re-speak the reminder from the start, new cap | Utterances can't be resumed across a deactivated session; a cut-off reminder is useless |
| transition | Restart a full `transitionMs` gap anchored at now | A fresh gap gives the user a beat to re-orient before the next voice |
| countdown | Same rule as a phase with `intervalNs = 1 s`, `beats = N`: `startNs = rewound(now, frozenBeatIndex × 1 s)`, `armSegment(seg, lastBeatFired: frozenBeatIndex)`, `countdownRemaining = N − frozenBeatIndex`; speak that number immediately; continue | Matches today's "2 → 2, 1" behaviour |
| workout phase | Rewind to the start of the current beat: `startNs = rewound(now, frozenBeatIndex × intervalNs)`, `armSegment(seg, lastBeatFired: frozenBeatIndex)`, `currentBeat = frozenBeatIndex + 1`; play that beat's tick once immediately; **no cue re-fire**; continue on the original grid (`endNs = startNs + beats × intervalNs`) | Immediate audible confirmation, beat grid and remaining beat count preserved |
| repCompleted | Treated as the entry of the next phase (it is instantaneous) | `repCompleted` is followed synchronously by `enterPhase`, so in practice `pausedFrom` is the next phase |

`rewound(nowNs, offsetNs) = nowNs - min(nowNs, offsetNs)` (a duration subtracted from a clock
time, saturating at 0 so it cannot trap even on a just-booted device; in practice uptime ≫ the
80 s maximum offset). Paused-in-transition and paused-in-reminder resume through the normal
`enterStage` path (fresh segment anchored at now, §4.4 form).

Resume order (review round 4, Finding 1) is the same **arm → emit → audio** rule as every other
segment entry (§1.7): for a phase or countdown, (1) restore `state`, `currentBeat` /
`countdownRemaining`; (2) `segmentToken += 1; clock.armSegment(seg, lastBeatFired:
frozenBeatIndex)` with the rewound `startNs`; (3) emit (so `phaseRemainingMs` is the live remainder
of the re-armed segment); (4) play the beat's tick (phase) or speak the number (countdown). The
reminder and transition resume via `enterStage`, which already follows this order (§3.2, §3.3).

Interruption-began and old-device-unavailable route change call `pause()` in every one of these
states (no auto-resume, unchanged).

### 5.4 Background (spec §31, NFR-4) and foreground (spec §32, NFR-5)

The keep-alive starts before stage 0 (i.e., before the reminder) and runs through stop, so
reminder, transitions, countdown, phases, ticks, cues, and rep voice all run under
`UIBackgroundModes: audio` exactly like the current phase clock. The watchdog runs on the ≥1 Hz
heartbeat (§4.2).

Foreground (review Finding 1): `NativeWorkoutPlatform` subscribes to the event channel once, in its
constructor, so `onListen` is **not** re-invoked when the app returns to the foreground. Spec §32
requires Flutter to *query* native on reactivation, so an explicit query is added to the contract:

- Control channel method **`requestSnapshot`** (no arguments, returns `null`).
  - iOS `AppDelegate` switch: `case "requestSnapshot": self.engine.emitCurrentSnapshot();
    result(nil)`. `emitCurrentSnapshot()` (§1.7) emits with the live field rules (or frozen when
    paused). Valid in every state, including `idle`/`stopped` (it just re-emits them).
  - Android `MainActivity`: `"requestSnapshot" -> { RepAudio.emit(); result.success(null) }`.
- Dart `WorkoutPlatform` gains `Future<void> requestSnapshot();`;
  `NativeWorkoutPlatform.requestSnapshot() => _channel.invokeMethod<void>('requestSnapshot')`.
- `lib/main.dart` adds `import 'dart:async';` (for `unawaited`; `package:flutter/material.dart`
  does not export it — verified by the reviewer with `dart analyze`).
- `_WorkoutHomeState` (`lib/main.dart`) adds `with WidgetsBindingObserver`:
  `WidgetsBinding.instance.addObserver(this)` in `initState`, `removeObserver(this)` in `dispose`,
  and

  ```dart
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Native is the source of truth (spec §32); errors are ignored — the next event corrects UI.
      unawaited(widget.platform.requestSnapshot().catchError((Object _) {}));
    }
  }
  ```

The snapshot that comes back includes `currentBeat/beatTotal`, `phaseRemainingMs`, and the epoch
times, so Flutter shows native's rep, state, phase and beat (spec example rep 8, secondPhase,
beat 2/3) without estimating. The ring starts from `1 − phaseRemainingMs / phaseDurationMs` (§8.2)
so it is in sync after resync. `onListen` keeps emitting immediately on (re)subscription as today.
Background event delivery to Dart (which also keeps `snapshot.value` fresh) is not relied on.

---

## 6. Validation

### 6.1 Dart (owner of the user-facing ranges, spec §7/§12)

Enforced in `ExerciseSessionConfiguration` (constructor + `fromMap`), so every value that reaches
`buildPlan` is already in range: interval tenths 5..20 (0.5–2.0 s, step 0.1), beats 1..5,
countdown 0..15; UI steppers disable [-]/[+] at bounds (AC-2.2/3.2/7.1). `buildPlan` produces
bracing beats in 1..4. Dart is the owner because it is where user input enters; native validation
is defensive.

### 6.2 Native (defensive, spec §34; ambiguity (n))

In `decodePlan`, **before** session activation:

| Field | Reject (→ `fail("운동 정보를 불러오지 못했어요. 다시 시작해주세요.")`, `.error` snapshot, session stays inactive, logged `.error`) | Clamp (logged `.info`) |
|---|---|---|
| `beatIntervalSeconds` | missing, non-number, NaN/∞, ≤ 0 | to [0.2, 5.0] s |
| `phases` | missing or empty | — |
| each `beatCount` | missing, non-number, < 1 | to ≤ 16 |
| `countdownSeconds` | non-number or < 0 | to ≤ 60 (missing → 0) |
| `transitionIntervalSeconds` | NaN/∞, ≤ 0 | to [0.2, 3.0] (missing → 1.0) |

Numeric decoding rules (review NIT 8), applied to every numeric field above: the value must be an
`NSNumber` whose `CFGetTypeID(n) != CFBooleanGetTypeID()` (a JSON/Dart `bool` bridged to
`NSNumber` is rejected as `.invalid(key)`, never read as 1/0). `beatCount` and
`countdownSeconds` must additionally be integral (`n.doubleValue.isFinite &&
n.doubleValue == n.doubleValue.rounded()`), else `.invalid(key)`; they are then read with
`n.intValue`. `beatIntervalSeconds` / `transitionIntervalSeconds` use `n.doubleValue`.
String fields (`id`, `type`, `displayName`, `breathingCue`, `metronomeTickSource`) must be
`String`; unknown `type`/`breathingCue` raw values → `.invalid(key)`. `completesRep`,
`breathingCueEnabled`, `reminderEnabled`, `isPreview` must be `Bool` (missing → false, except
`breathingCueEnabled` missing → true).

Rejecting is chosen over clamping for the spec's three invariants because a violation means a
contract bug, and silently running a different workout would hide it; an `error` snapshot is
visible and recoverable (user taps 다시 시도). The outer clamps bound the longest phase at
5.0 s × 16 = 80 s, so no input can create a zero/negative/NaN-length segment, divide by zero
(interval > 0 is guaranteed before `intervalNs` is computed), or spin a timer (minimum deadline
step 200 ms). Settings (`validatedSettings`, persistence path) clamp only — they never reject:
`beatIntervalSeconds` rounded to tenths and clamped 0.5–2.0 (default 1.0, NaN → 1.0),
`countdownSeconds` 0..15 (default 5), `phaseBeatCounts` sanitized (keys: non-empty String ≤ 64
chars, at most 32 entries; values: arrays of exactly 2 numbers, each clamped 1..5; anything else
dropped). Native treats the keys as opaque strings, never as branch keys.

---

## 7. Migration of persisted settings (ambiguity (b))

Old keys `firstPhaseDuration` / `secondPhaseDuration` are **discarded**: on first load after
upgrade the user gets `beatIntervalSeconds = 1.0`, catalog default beats for every exercise,
`countdownSeconds = 5`, and their existing `exerciseId`, `reminderEnabled`, `breathingCueEnabled`
untouched. Rejected alternative: deriving beats from seconds (2 s → 2박) — the previous defaults
2 s/3 s would become 2/3 beats instead of the new spec defaults 1/2, and squat's phase meaning
changed, so derivation would preserve the least-intended values for the most users (most never
changed the defaults). This matches the prior task's precedent of discarding half-second keys.
Key removal: iOS `saveSettings` already replaces the whole `workoutConfig` dictionary with the
validated (new-keys-only) map, so old keys disappear on the first save; `loadSettings` ignores them
before that. Android `saveSettings` explicitly `remove("firstPhaseDuration")` and
`remove("secondPhaseDuration")`. Loading a map with only old keys never throws (AC-12.3).

---

## 8. UI

### 8.1 Settings screen (spec §28/§29, ambiguity (c))

Order inside the existing scroll view (hero headline and fades kept, sticky `운동 시작` kept):

```
나만의 템포를 / 만들어 보세요.          (hero, unchanged)
운동 선택  [바이셉 컬 ▾]                (moved to the top: it determines the labels below; it is
                                         the spec mock's exercise title)
운동 리듬                                (section header)
  리듬 간격        1박의 길이            [−] 1.0초 [＋]
동작 박자                                (section header, helper: "각 동작을 몇 박 동안 할지 정해요")
  팔 접기                                [−] 1박 [＋]
  팔 내리기                              [−] 2박 [＋]
시작 카운트다운    운동 전에 숫자를 세어 드려요   [−] 5초 [＋]
리마인더  (toggle, existing helper)
호흡 안내 (toggle, existing helper)      (order swapped to match spec: 리마인더 then 호흡 안내)
한 번 미리 듣기                          (unchanged)
[ 운동 시작 ]                            (sticky, unchanged)
```

- `_TimeSetting` is generalized to `_StepperSetting({label, hint?, value, min, max, enabled,
  format, onChange})` (int domain). Formats: 리듬 간격 value is tenths,
  `format: (t) => '${(t / 10).toStringAsFixed(1)}초'`; beats `'$n박'`; countdown `'$n초'` (no
  space, matching spec). The old per-phase hints ("힘을 주는 구간") are dropped (they would be
  wrong for squat's descend phase); the section helper replaces them.
- Section headers reuse the existing `운동 선택` caption style (12 pt, w700, muted) and are wrapped
  in `Semantics(header: true)`.
- Beat stepper labels are `exercise.firstPhaseLabel` / `secondPhaseLabel` (squat → 내려가기 3박 /
  올라오기 1박 on a fresh install). The bracing phase has no stepper. Values read
  `config.firstPhaseBeatCount/secondPhaseBeatCount`; changes call `config.withPhaseBeats(...)`.
- Accessibility (AC-14.2): buttons stay 44×44; tooltips become `'리듬 간격 줄이기/늘리기'`,
  `'$label 박자 줄이기/늘리기'`, `'시작 카운트다운 줄이기/늘리기'`; the row is wrapped in
  `Semantics(label: '$label ${format(value)}')` (e.g. "리듬 간격 1.0초", "팔 접기 1박",
  "시작 카운트다운 5초"); disabled `IconButton`s (onPressed null) are announced as disabled by
  Flutter. `FittedBox` keeps the value legible at 1.6× text scale (existing overflow test).
- No "BPM", no transition setting, no `준비 시간` string (AC-14.3, AC-7.5). Busy/preview behaviour
  of `_change` unchanged (AC-14.4).

### 8.2 Session screen (ambiguity (m), FR-15)

- State checks (review NIT 5): add `bool get _transition => _state == SessionState.transition;`
  and include it in both existing checks — `_assetState` becomes
  `if (_countdown || _reminder || _transition) return 'preparation';` and
  `highCtx = _countdown || _reminder || _transition || _paused`.
- `transition`: `_PhaseLayout` with `showNumber: false`, glow `'preparation'`, label =
  exercise name, helper `afterReminder → '곧 카운트다운을 시작해요'`, `beforeWorkout → '곧 시작해요'`
  (null → '곧 시작해요'), Semantics label = helper. No ring.
- `countdown`: value = `snapshot.countdownRemaining` (replaces `remainingSecondsInPhase`); copy
  unchanged.
- Phases: ring duration = `phaseDurationMs` clamped to [100, 80000] ms (was 300..60000 from
  integer seconds; 100 ms floor keeps 0.5 s phases animating). `_PhaseProgressRing` gains
  `initialProgress = 1 − phaseRemainingMs / phaseDurationMs` (clamped 0..1) and calls
  `forward(from: initialProgress)` with `duration = phaseDurationMs` (a phase-entry snapshot is
  emitted after the new segment is armed, §1.7/§4.4, so `initialProgress ≈ 0` at entry; with
  `phaseDurationMs == 0` the ring is not shown), so a foreground resync
  starts mid-phase. The ring restart key adds `currentPhaseId` and keeps rep/state; it does **not**
  include `currentBeat`, so per-beat snapshots don't restart the ring.
- Beat indicator: a small muted line `'$currentBeat / $beatTotal박'` above the helper in phase
  states (key `ValueKey('beat-indicator')`, Semantics "N박 중 M박째"); hidden when `beatTotal == 0`.
  This makes the displayed beat equal native's (NFR-5).
- `paused` shows the existing paused card; if paused in reminder/transition/countdown the number is
  the rep count (0) as today.
- All values come from the latest snapshot; no Dart timers estimate position (AC-15.4).

---

## 9. Android stub (NFR-6)

`WorkoutService.kt` (`RepAudio`): `loadSettings` returns `exerciseId`, `beatIntervalSeconds`
(stored as Int `beatIntervalTenths`, default 10, returned as `tenths / 10.0`), `phaseBeatCounts`
(stored as a JSON string via `org.json.JSONObject`, decoded to `Map<String, List<Int>>`; parse
failure → empty map), `countdownSeconds` (default 5), `reminderEnabled`, `breathingCueEnabled`.
`saveSettings` writes those keys with the same clamps as iOS and removes the two old keys.
`emit()` sends `state`, `repCount`, `currentPhaseLabel`, `isPreview`, `message` and drops the two
removed integer fields (Dart defaults the rest). `start` still emits `unsupported`.
`MainActivity.kt` gains one `when` branch: `"requestSnapshot" -> { RepAudio.emit();
result.success(null) }` (§5.4); nothing else changes. Verified by
`./gradlew :app:compileDebugKotlin`.

---

## 10. Error handling (per operation)

| Operation | Failure | Recoverable? | Caller receives | Log |
|---|---|---|---|---|
| `start` decode/validate | §6.2 reject conditions | Yes (retry) | method result `nil`; `error` snapshot with Korean message; session inactive | `os_log .error` with field name |
| `start` voice guard | no ko-KR voice | Yes (after installing) | `error` snapshot "기기 설정에서 한국어 음성 데이터를 확인해주세요." (unchanged) | `.error` |
| `start` activate / keep-alive | AVAudioSession / player throws | Yes | `error` snapshot (unchanged strings) | `.error` |
| reminder speech | no `didFinish` | Auto | stage ends at cap; session continues | `.info` |
| clock fire late > 250 ms | main/queue stall | Auto | re-anchor at now; session continues | `.error` with lateness |
| tick / cue asset missing | `AssetLoader` nil or decode error | Auto, silent | nothing; timing unaffected | none (unchanged, per tick would spam) |
| keep-alive evicted | watchdog restart fails | Fatal for session | `error` snapshot "백그라운드 재생을 준비하지 못했어요." | `.error` |
| resume activation | throws | Yes | `error` snapshot "오디오를 재개하지 못했어요." | `.error` |
| `saveSettings` | invalid values | n/a | silently clamped/sanitized | none |
| Dart `requestSnapshot` on resume | channel throws / `MissingPluginException` | Yes | error swallowed; UI keeps last snapshot; next native event corrects it | none |
| stale clock event / reminder callback | `gen`/`seg` mismatch or `state != .reminder` | n/a | dropped silently | none (expected on every stop/re-arm) |
| Dart `loadSettings` | channel throws | Yes | existing "설정을 불러오지 못했어요" + reload button | none (UI) |
| Dart `fromMap` (settings/snapshot) | malformed | n/a | defaults, never throws | none |

`os_log` (iOS 13 deployment target — `Logger` is iOS 14+) with
`OSLog(subsystem: "rep_breath", category: "engine")`; `AppDelegate.swift` adds `import os.log`
(it imports only Flutter/UIKit/AVFoundation/MediaPlayer today).

---

## 11. Testability and test strategy

### 11.1 Dart unit tests (`fvm flutter test`)

The Dart reference model of the native timing contract lives in **`test/support/session_timeline.dart`**
(review NIT 9: moved out of `lib/` so it cannot be called from UI/runtime to estimate position,
AC-15.4). Pure functions: `startSequence(...)` from §3.1; `phaseDurationMs(intervalSeconds, beats)`
= `round(interval×1000) × beats`; `tickOffsetsMs(...)`; `repDurationMs(plan)`. Its library doc
comment states "Test reference model of native timing — never import from lib/". It holds no
runtime state; native's `SessionTimeline` mirrors it and is tested against the same table in
XCTest (§11.2), which is what proves native behaviour. `StartStage`/`StartStageKind` (Dart, §3.1)
live in the same test-support file; `TransitionType` stays in `lib/session_plan.dart` (wire enum).

- `test/session_timeline_test.dart` (new):
  - TC-1: plan(1.0 s, 1/2) → durations 1000/2000 ms, ticks `[0]` / `[0, 1000]`, rep 3000 ms.
  - TC-2: plan(0.5 s, 2/3) → 1000/1500 ms, ticks `[0,500]`/`[0,500,1000]`, rep 2500 ms.
  - spec §3/§25/§10: 0.8 s × 1/2 → 800/1600; 0.8 s × 3 → 2400 ms, ticks `[0,800,1600]`.
  - TC-11: bicep 1/2, interval 1.0 → 0.7 → 700/1400 ms (ratio preserved).
  - TC-3/4/5/7: `startSequence` for (R ON, 5), (R OFF, 5), (R ON, 0), (R OFF, 0) equals the §3.1
    table exactly, including `transitionType`s and `durationMs == 1000`; reminder present but
    text empty → treated as OFF; preview → `[]`.
- `test/build_plan_test.dart` (migrated): spec §23 bicep plan (ids, displayNames, beats, cues,
  completesRep, interval 1.0, countdown 5, transition 1.0); squat → `[bracing(2 beats @1.0, inhale),
  active 3 (none), return 1 (exhale, completesRep)]`; bracing beats for tenths 5/7/10/15/20 →
  4/3/2/2/1; 8th throwaway exercise still builds; preview nulls reminder text; plan never contains
  out-of-range values for clamped extreme configs.
- `test/exercise_test.dart` (migrated): all 7 catalog default beats + labels (AC-3.3), squat
  `내려가기/올라오기`, `defaultBeats` derived from template.
- `test/workout_test.dart` / config tests (migrated): defaults (1.0, catalog beats, 5, false,
  true); clamping of tenths/beats/countdown incl. NaN, 2.05, 0.44, -3, 99; 0.1-step stepping
  0.5→2.0 by +1 tenth produces exactly `['0.5', …, '2.0']` via `toStringAsFixed(1)` and
  `beatIntervalSeconds * 10 == tenths`; per-exercise beats survive exercise switch; round-trip
  `toMap/fromMap`; old-keys-only map → defaults (migration); unknown ids in `phaseBeatCounts`
  dropped; method-channel mock asserts `start` sends the §1.6 shape.
- `test/session_plan_test.dart` (migrated): snapshot decode of all new fields, `transition` state
  and `transitionType`, missing-field defaults, unknown state → idle; phase-timing rule (review
  round 4, Finding 4, §1.7): a `firstPhase` map with `phaseDurationMs: 2000, phaseRemainingMs: 2000,
  phaseStartedAtMs: 1_700_000_000_000, phaseEndsAtMs: 1_700_000_002_000` decodes all four values
  exactly (64-bit epoch ms, no loss); `countdown`, `transition` and `reminder` maps that omit the four
  fields or send them as 0 decode to `0` for each; a `paused` map with `phaseRemainingMs: 1200` and
  epoch fields 0 decodes `phaseRemainingMs == 1200` and both epoch fields `== 0`; `SessionPlan`/`WorkoutPhase`
  round-trip (0.7 stays 0.7).

### 11.2 Native logic tests (XCTest, simulator)

`SessionTimeline` (Swift, `internal`, exact signatures in §3.1.1) contains all decision logic of
§3–§6 with no AVFoundation dependency. `ios/RunnerTests/RunnerTests.swift` (`@testable import
Runner`) covers: the same TC-1/2/3/4/5/7/11 table via `startSequence` / `phaseDurationMs` /
`beatDeadlines`; `due()` for on-time, early, one-beat-late, multi-beat stall (single beat
delivered), past-end (end delivered, no beat, `nextDeadlineNs == nil`), beat-less segment
(`beats = 0`: next deadline = min(end, heartbeat)), and **segment token mismatch → `.none`, cursor
unchanged, `nextDeadlineNs == nil`**;
round-3 cursor cases (Finding 1): (a) **no duplicate beat**: `let r1 = due(now: t, …, cursor: c)`
returns `.beat(k)` with `r1.cursor.lastBeatFired == k`; `let r2 = due(now: t, …, cursor:
r1.cursor)` returns `.none` or `.heartbeat`, never `.beat(k)`; (b) **beat-less heartbeat**: on a
`beats = 0` segment, after `.heartbeat` at `t`, `r.cursor.lastHeartbeatNs == t` and
`r.nextDeadlineNs == min(endNs, t + 1_000_000_000)`; (c) **precedence at a shared deadline**:
0.5 s × 4 segment, cursor `(lastBeatFired: 1, lastHeartbeatNs: start)`, `now = start + 1.0 s` →
`.beat(2)` with `nextDeadlineNs == start + 1.0 s`; feeding the cursor back at the same `now` →
`.heartbeat` with `nextDeadlineNs == start + 1.5 s`; a third call → `.none`; (d) **end beats
beat**: `now ≥ endNs` with a beat also overdue → `.segmentEnd`, `nextDeadlineNs == nil`;
(e) **stall heartbeat**: `now = lastHeartbeatNs + 5 s` → one `.heartbeat`, next heartbeat deadline
`now + 1 s` (no burst). Assertions use `XCTAssertEqual` on the `Equatable` structs (`DueResult`,
`ClockCursor`, `Anchor`, §3.1.1) or on individual fields, never on labeled tuples;
round-2 cases: `due()` on a `beats = 0` transition segment (`intervalNs = 1e9`) at mid-way returns
`.heartbeat` or `.none`, never `.beat`; `due()` with `nowNs < startNs` returns `.none` (no trap);
`beatIndex(elapsedNs: 500_000_000, intervalNs: 0, beats: 0) == 0` and
`beatIndex(elapsedNs: 500_000_000, intervalNs: 1_000_000_000, beats: 0) == 0`;
`deltaNs(500, 1_000) == -500`, `deltaNs(1_000, 500) == 500`, `deltaNs(0, UInt64.max) == -Int64.max`
(saturated, no trap);
`XCTAssertEqual(SessionTimeline.nextAnchor(scheduledEndNs: 1_000, nowNs: 500), Anchor(anchorNs: 1_000, reanchored: false))`;
`nextAnchor` on-time vs late > 250 ms (re-anchored); `beatIndex` 0-based/clamped; chained anchors
over 20 reps equal `start + 20 × repNs` exactly (AC-4.6 logic); TC-9 validation (interval 0 / −1 /
NaN / missing, beatCount 0 / missing / 1.7 / `true`, countdown −1 / 2.5, interval `true` →
rejected with the expected `PlanRejection` key; 9.0 s interval → clamped 5.0; beatCount 40 → 16). Command:
`xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -destination
'id=8E39496F-78DB-4BF8-9592-E3A4C56417D2' -only-testing:RunnerTests` (after `fvm flutter pub get`
/ `fvm flutter build ios --simulator --debug --no-codesign`). The engine's AVFoundation wiring
(timer arming, players, synthesizer) is not unit-tested; it is exercised by simulator runs and the
device checks below.

### 11.3 Widget tests

- Settings (`test/app_test.dart`, `test/settings_scroll_test.dart` migrated): bicep layout shows
  운동 리듬 / 리듬 간격 `1.0초` / 동작 박자 / 팔 접기 `1박` / 팔 내리기 `2박` / 시작 카운트다운
  `5초` / 리마인더 / 호흡 안내 in that order; squat shows 내려가기 `3박` / 올라오기 `1박` (TC-10
  loops all 7); + at 2.0 and − at 0.5 disabled (tooltip lookup, `onPressed == null`); beats 1/5
  and countdown 0/15 bounds; tapping + on 리듬 간격 five times from 1.0 shows `1.5초` and the plan
  sent on start has `beatIntervalSeconds == 1.5`; no text contains `BPM`; Semantics labels; the
  existing 320×568 @1.6× overflow test still passes. The old "duration stepper whole-second" test
  is replaced by the tenths-stepping test (AC-N8.4).
- Session (`test/reminder_mode_test.dart`, `test/ring_reverse_test.dart` migrated): `transition`
  state renders both helper copies without exception and without a ring; countdown shows
  `countdownRemaining`; ring active with `phaseDurationMs: 500`; beat indicator `2 / 3박`; resync
  snapshot with `phaseRemainingMs` half of duration starts the ring at ≈0.5 progress; `transition`
  uses the preparation glow asset (finds `Image` with `preparation_glow.png`).
- Foreground resync (review Finding 1, new test in `test/app_test.dart`): all four `FakeWorkout`
  doubles (`app_test`, `ring_reverse_test`, `settings_scroll_test`, `reminder_mode_test`)
  implement `requestSnapshot()` and count calls (`requestSnapshotCalls`). The test pumps the app,
  calls `tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused)` then
  `(AppLifecycleState.resumed)`, asserts `requestSnapshotCalls == 1`; the fake then pushes
  `SessionSnapshot(state: secondPhase, repCount: 8, currentPhaseLabel: '팔 내리기',
  currentBeat: 2, beatTotal: 3, phaseDurationMs: 3000, phaseRemainingMs: 1500, …)` and the test
  finds `8`, `팔 내리기`, and `2 / 3박`. A second case makes `requestSnapshot` throw and asserts no
  exception surfaces and the UI is unchanged.
- `test/workout_test.dart`: method-channel mock asserts `requestSnapshot` is invoked with no
  arguments.

### 11.4 Manual checks (simulator where noted, otherwise on a real iPhone)

1. TC-1/TC-2 by ear and with a stopwatch: 1.0 s 1/2 and 0.5 s 2/3 tick counts and rep lengths
   (simulator OK). Engine-level ordering check (review round 4, Finding 1; simulator): in a
   `#if DEBUG` build, log every emitted snapshot with `os_log(.debug)` and, over 3 reps at
   1.0 s 1/2 and at 0.5 s 2/3, confirm that the **first** snapshot of each phase (the first
   snapshot with a new `currentPhaseId` after `repCompleted` or the start stages) has
   `phaseDurationMs - 50 ≤ phaseRemainingMs ≤ phaseDurationMs`, `phaseEndsAtMs - phaseStartedAtMs ==
   phaseDurationMs` (±1 ms rounding), and `phaseStartedAtMs` later than the previous phase's. Also
   confirm that reminder/transition/countdown snapshots carry 0 in all four timing fields (§1.7).
2. TC-3/4/5/7: each R/C combination — reminder fully spoken, ~1 s silence, 오…일, ~1 s, first cue +
   tick; no number voice when countdown 0; no leading gap when reminder off (simulator OK).
3. 20 reps at 0.8 s 1/2: total within ±150 ms of 48.0 s (device).
4. TC-6 (**device only**): start, lock the screen during reminder, during countdown, and mid-set;
   rhythm, cues, transitions, and rep voice continue; unlock — rep, phase label, and beat match
   (via `requestSnapshot` on resume). Also switch to another app for 30 s and back.
5. TC-8: stop during reminder, transition, countdown, and a phase — silence immediately, no late
   number/tick/rep voice (device).
6. Pause/resume in each stage behaves per §5.3; phone-call interruption pauses (device).
7. Upgrade install over the previous build: settings load with defaults, no crash (device or
   simulator).

### 11.5 Build gates

`fvm flutter analyze` clean, `dart format --set-exit-if-changed lib test`, `fvm flutter test`,
`fvm flutter build ios --simulator --debug --no-codesign`, the XCTest command above,
`cd android && ./gradlew :app:compileDebugKotlin`.

---

## 12. File-by-file change list

| File | Change |
|---|---|
| `lib/exercise.dart` | `ExercisePhase.id`, `defaultBeatCount`; pattern factories take beat defaults; `Exercise.defaultBeats`; catalog beats + squat labels 내려가기/올라오기; `PhaseBeats`; `ExerciseSessionConfiguration` rewritten (§1.3) |
| `lib/session_plan.dart` | `SessionState.transition`, `TransitionType`; `PlanPhase` → `WorkoutPhase` (§1.6); `SessionPlan` new fields; `SessionSnapshot` new fields, removed integer fields (§1.7); `workoutTransitionInterval`, `kBracingPrepMinTenthsOfSecond`; delete `kCountdownSeconds`, `kBracingPrepSeconds`; `buildPlan` beat-based |
| `test/support/session_timeline.dart` (new) | Test-only pure reference model (§11.1); never imported from `lib/` |
| `lib/workout.dart` | `WorkoutPlatform.requestSnapshot()`; `NativeWorkoutPlatform` implements it via `invokeMethod('requestSnapshot')` (§5.4) |
| `lib/main.dart` | `import 'dart:async';` (for `unawaited`); `_workoutStates` adds `transition`; `_WorkoutHomeState with WidgetsBindingObserver`, add/remove observer, `didChangeAppLifecycleState(resumed)` → `requestSnapshot()` errors swallowed (§5.4) |
| `lib/ui/settings_screen.dart` | Layout §8.1; `_StepperSetting`; section headers; toggle order |
| `lib/ui/session_screen.dart` | `transition` view; `countdownRemaining`; ms ring with `initialProgress`; beat indicator (§8.2) |
| `ios/Runner/AppDelegate.swift` | `import os.log`; **contract types become `internal`** (`PhaseType`, `BreathingCue`, `TransitionType`, `WorkoutPhase` (was `PlanPhase`), `DecodedPlan` (was `SessionPlan`), `PlanRejection`, `StartStage`, `Segment`, `DueEvent`, `ClockCursor`, `DueResult`, `Anchor`, `SessionTimeline`, §3.1.1; private `FrozenPosition` / `SegmentPosition`; fire handler writes back `DueResult.cursor` before rescheduling, §4.2); `SessionState.transition` (stays private); start-stage engine flow; segment `PhaseClock` with queue-confined state and `queue.sync` public API (§4.2.1), a fresh never-suspended `DispatchSourceTimer` per `armSegment` (§4.2), `SessionTimeline.deltaNs` for every clock-time subtraction (§4.1, §1.7, §5.3); arm → emit → audio at every segment entry (§1.7, §3.2, §4.4, §5.3); clock events guarded by `seg` only, reminder closure by `gen` + `seg` (§4.2.1, §5.1); `cancel()` clears `segment` (armed ⇔ `currentToken != 0`); phase-timing fields 0 outside phase states (§1.7); timer-less `MetronomePlayer` with cached players; `VoiceGuide` delegate hopping to main + reminder finish; pause/resume table; `validatedSettings` new keys; `validatePlan` incl. bool/integral checks; `emit` new fields, Now Playing on state change only; `emitCurrentSnapshot()`; `case "requestSnapshot"` |
| `ios/RunnerTests/RunnerTests.swift` | XCTest cases §11.2 |
| `android/.../WorkoutService.kt` | Settings keys, old-key removal, snapshot fields (§9) |
| `android/.../MainActivity.kt` | `"requestSnapshot"` branch (§9) |
| `test/session_timeline_test.dart` (new) | §11.1 (imports `support/session_timeline.dart`) |
| `test/build_plan_test.dart`, `exercise_test.dart`, `workout_test.dart`, `session_plan_test.dart` | Migrated §11.1 |
| `test/app_test.dart`, `settings_scroll_test.dart`, `reminder_mode_test.dart`, `ring_reverse_test.dart` | Fakes implement `requestSnapshot` (call counter) and new snapshot fields; tests §11.3 incl. lifecycle resync test |

No changes to `pubspec.yaml`, assets, `Info.plist`, or the Xcode project.

---

## 13. Coverage

### 13.1 Requirements → design

| Requirement | Section |
|---|---|
| FR-1 remove per-phase seconds | §1.3, §1.6, §8.1, §9, §7 |
| FR-2 리듬 간격 | §1.3 (tenths), §6.1, §8.1, §11.3 |
| FR-3 박자 / defaults / squat labels / per-exercise | §1.3, §1.4, §8.1 |
| FR-4 auto duration, sub-second, no drift | §4.1, §4.3, §11.1–11.2 |
| FR-5 metronome | §4.4 |
| FR-6 breathing cue independent | §4.4 |
| FR-7 시작 카운트다운 | §1.3, §1.6, §3.2, §8.1 |
| FR-8 transition | §2, §3.1, §3.2 |
| FR-9 start flow table | §3.1, §3.2, §3.3 |
| FR-10 state machine | §1.1, §1.2, §3.2 |
| FR-11 reps | §4.5 |
| FR-12 config model, migration | §1.3, §7 |
| FR-13 SessionPlan / WorkoutPhase | §1.6 |
| FR-14 settings UI | §8.1 |
| FR-15 session screen | §8.2 |
| FR-16 stop | §5.1, §5.2 |
| FR-17 pause/resume | §5.3 |
| NFR-1 native time axis | §4, §4.5, §3.3 |
| NFR-2 exercise-agnostic | §1.4, §6.2 |
| NFR-3 validation | §6 |
| NFR-4/5 background, foreground (`requestSnapshot` on resume) | §5.4, §1.7, §8.2, §11.3 |
| AC-16.2 stale callbacks | §4.2.1, §5.1 |
| NFR-6 Android | §9 |
| NFR-7 Korean, `.name` | §1.2, §8 |
| NFR-8 testability | §11 |
| Ambiguities (a)–(p) | (a) §2 · (b) §7 · (c) §8.1 · (d) §1.1/§1.7 · (e) §4 · (f)(g) §3.3 · (h) §1.5 · (i) §1.4 · (j) §1.3 · (k) §3.1 · (l) §5.3 · (m) §8.2 · (n) §6.2 · (o) §1.3 · (p) countdown wording kept Sino-Korean (오…일), native countdown clamp 0..60 defensive, Dart 0..15 (§6) |

### 13.2 Spec §41 completion criteria → design

| §41 criterion | Section |
|---|---|
| 리듬 간격 설정 가능 | §1.3, §8.1 |
| Phase별 박자 설정 가능 | §1.3, §1.4, §8.1 |
| Phase 직접 초 설정 제거 | §1.3, §1.6, §8.1 |
| 실제 Phase 시간 자동 계산 | §4.1, §11.1 (TC-1/2/11) |
| 사용자 시작 카운트다운 설정 가능 | §1.3, §8.1 |
| Reminder → Countdown 사이 약 1초 텀 | §3.1, §3.3 |
| Countdown → Workout 사이 약 1초 텀 | §3.1, §4.3 |
| Reminder OFF 정상 처리 | §3.1 (no leading transition) |
| Countdown 0초 정상 처리 | §3.1 (no number voice, one transition) |
| 호흡 Cue와 Phase Duration 독립 | §4.4 |
| 메트로놈이 리듬 시간 담당 | §4.4 |
| Native Runtime이 시간축 관리 | §4, §4.5 |
| 백그라운드에서도 운동 정상 진행 | §5.4, §11.4 #4 (device only) |
| Foreground 복귀 시 Native 상태 조회 (spec §32) | §5.4 (`requestSnapshot`), §11.3 |
| Rep Count 정상 작동 | §4.5 |
| Stop 시 모든 세션 요소 즉시 종료 | §5.1, §5.2 |

## Assumptions for the reviewer

1. Reminder default OFF and 호흡 안내 default ON are unchanged (spec mock values are examples).
2. The 1 s transition is silent.
3. `DispatchTime` uptime advances while locked because the active audio session prevents system
   sleep — same assumption the current clock already relies on; verified only on device (§11.4 #4).
4. The reminder cap formula is an estimate; on-device check #2 confirms reminders are not cut off.
5. Exercise display names keep their current spacing (`바이셉 컬`).

---

## Revision log — round 1 (response to design-review.md round 1, CHANGES_REQUESTED: HIGH 1, MEDIUM 2, NIT 8)

| # | Severity | Finding | Resolution |
|---|---|---|---|
| 1 | HIGH | Foreground resync relied on `onListen`, which isn't re-invoked on foreground | **Addressed.** New control method `requestSnapshot` (iOS `engine.emitCurrentSnapshot()`, Android `RepAudio.emit()`); `WorkoutPlatform.requestSnapshot()`; `_WorkoutHomeState` is a `WidgetsBindingObserver` and calls it on `resumed`, errors swallowed. FakeWorkouts count calls; lifecycle widget test with rep 8 / secondPhase / `2 / 3박`. §5.4, §1.7, §9, §10, §11.3, §11.4, §12, §13 updated; "MainActivity unchanged" removed. |
| 2 | MEDIUM | PhaseClock thread ownership unspecified; generation doesn't guard intra-session races | **Addressed.** New §4.2.1: all clock state confined to the clock queue; public API main-only via `queue.sync`; engine-owned `segmentToken` bumped on every arm/cancel/generation bump, carried in `Segment.token` and on every event; main handlers guard `gen` and `seg`; no reschedule after `segmentEnd`; speech delegate hops to main and checks `gen`, `seg`, `state == .reminder` (§3.3, §5.1). XCTest: `due()` token mismatch → `(.none, nil)`. |
| 3 | MEDIUM | Swift `SessionTimeline` API undefined / can't be internal with private types | **Addressed.** New §3.1.1 with exact Swift declarations (`PhaseType`, `BreathingCue`, `TransitionType`, `WorkoutPhase`, `DecodedPlan`, `PlanRejection`, `StartStage`, `Segment`, `DueEvent`, `SessionTimeline` incl. `nextAnchor`, `beatIndex`), all `internal`; Swift `SessionPlan` renamed `DecodedPlan`, `PlanPhase` → `WorkoutPhase`; engine/players stay private. §11.2, §12 updated. |
| 4 | NIT | Pause/resume beat index base undefined | **Addressed** (§5.3): `frozenBeatIndex` 0-based, clamped to `beats − 1`; resume sets `startNs`, `lastBeatFired`, `currentBeat = idx + 1`, one immediate tick; countdown uses the same rule with 1 s and `countdownRemaining = N − idx`. Clock beat indices defined 0-based in §4.2. |
| 5 | NIT | `transition` missing from `_assetState`/`highCtx` | **Addressed** (§8.2): `_transition` getter included in both. |
| 6 | NIT | Next-deadline undefined for beat-less segments | **Addressed** (§4.2): `nextBeatDeadline = +∞` when `lastBeatFired + 1 >= beats`; XCTest for `beats = 0`. |
| 7 | NIT | Per-beat emit rewrites Now Playing | **Addressed** (§1.7): `updateNowPlaying()` only when state differs from `lastNowPlayingState`. |
| 8 | NIT | NSNumber accepts Bool / truncates non-integral | **Addressed** (§6.2): CFBoolean rejected; `beatCount`/`countdownSeconds` must be integral; XCTest cases added (§11.2). |
| 9 | NIT | `lib/session_timeline.dart` runtime-dead | **Addressed** by moving it to `test/support/session_timeline.dart` with a "never import from lib/" doc comment (§11.1, §3.1, §12). |
| 10 | NIT | `currentBeat` during countdown redundant | **Addressed** (§1.7): `currentBeat`/`beatTotal` non-zero only in workout phases and paused-in-phase. |
| 11 | NIT | `os_log` needs import | **Addressed** (§10, §12): `import os.log`. |

The review's "unverified" items (uptime clock while locked, speech `didFinish` in background, reminder cap
length) remain on-device checks §11.4 #2/#4; Finding 1's explicit query removes the dependency on background
event delivery to Dart.

## Revision log — round 2 (response to design-review.md round 2, CHANGES_REQUESTED: MEDIUM 3, NIT 3)

| # | Severity | Finding | Resolution |
|---|---|---|---|
| 1 | MEDIUM | Beat-less segments leave `intervalNs` undefined; `due()`/`beatIndex`/freeze could divide by zero or yield −1 | **Addressed.** §4.1: transition and reminder cap are built with `beats = 0` and `intervalNs = endNs − startNs` (≥ 200 ms / ≥ 3000 ms), so no segment has `intervalNs == 0`; every beat computation is additionally guarded by `beats > 0`. §4.2: `due()` skips the `k` computation when `beats == 0`. §3.1.1 doc comments: `Segment`, `due()` and `beatIndex` (returns 0 when `beats == 0` or `intervalNs == 0`, else `min(elapsed / interval, beats − 1)`). §5.3 freeze uses `beatIndex`, so pausing in a transition/reminder yields index 0. XCTest cases added (§11.2). |
| 2 | MEDIUM | `UInt64` subtractions trap when operand order flips | **Addressed.** New `SessionTimeline.deltaNs(_:_:) -> Int64` (saturating, §3.1.1) and the signed-delta rule in §4.1: every clock-time subtraction goes through it, non-negative results clamp with `max(0, …)`. Applied to the §1.7 snapshot (`phaseStartedAtMs`/`phaseEndsAtMs`/`phaseRemainingMs` code block), §5.3 freeze (code block, `frozenRemainingMs` clamped), §4.2 `due()` (early `now` → `.none`), §4.3 `nextAnchor` (negative lateness = on time). Resume rewind uses saturating `rewound(now, offset)`. XCTest: `nextAnchor(scheduledEndNs: 1_000, nowNs: 500) == (1_000, false)`, `due()` with `now < start`, `deltaNs` sign/saturation cases. |
| 3 | MEDIUM | Timer lifecycle ambiguous; a cancelled single source can't be re-armed; suspended sources crash on release | **Addressed** with the reviewer's first option (§4.2 "Timer lifecycle"): `armSegment` cancels any existing timer and creates, schedules and `resume()`s a **new** source exactly once; within a segment the same source is re-`schedule`d as a one-shot; no reschedule after `segmentEnd`; `cancel()` = `timer?.cancel(); timer = nil; currentToken = 0`; the timer is never suspended, and `freeze()` = read position + `cancel()`. Matches today's `cancelTimer()`/`scheduleTimer()` pattern. The ".never/suspended" wording is removed; §4.2.1 and §12 updated. |
| 4 | NIT | `unawaited` needs `import 'dart:async'` in `lib/main.dart` | **Addressed** in §5.4 and the §12 row. |
| 5 | NIT | §4.4 used an undefined `armSegment` signature | **Addressed.** §4.4 step 4 now builds `Segment(token: segmentToken, …)` after `segmentToken += 1`, and gives the same form for countdown, transition and reminder cap. The single API is `armSegment(_ segment: Segment, lastBeatFired: Int = 0)` (§4.2.1); resume passes the frozen beat index through the defaulted parameter (§5.3). |
| 6 | NIT | Reminder closure capture order vs. cap arm | **Addressed** (§3.3, §3.2): in `enterStage(.reminder)`, (1) set state and emit, (2) `segmentToken += 1; clock.armSegment(cap)`, (3) capture `gen`/`seg`, (4) `speakReminder`. |

Round-2 "unverified" items (uptime clock and `didFinish` while locked, reminder cap length) remain
device checks §11.4 #2/#4.

## Revision log — round 3 (response to design-review.md round 3, CHANGES_REQUESTED: MEDIUM 1, NIT 3)

| # | Severity | Finding | Resolution |
|---|---|---|---|
| 1 | MEDIUM | `lastBeatFired` / `lastHeartbeatNs` never updated after a delivered beat/heartbeat → busy loop of duplicate events | **Addressed** with the reviewer's fix. §3.1.1: new `ClockCursor` and `DueResult` (both `Equatable`); `due(nowNs:segment:currentToken:cursor:) -> DueResult` returns the post-event cursor (`.beat(k)` → `lastBeatFired = k`; `.heartbeat` → `lastHeartbeatNs = nowNs`) and computes `nextDeadlineNs` from it. §4.2: explicit precedence stale → early → end → beat → heartbeat → none; the fire handler writes `cursor = r.cursor` **before** posting and rescheduling; progress argument (each delivered kind moves its deadline strictly past `now`, so ≤ 2 events per wake); worked 0.5 s example (beat 2, then heartbeat at t = 1.0 s). `armSegment` seeds `lastHeartbeatNs` with the arm time instead of `startNs`, so a rewound resume does not fire an immediate heartbeat. §4.2.1 lists `cursor` as queue-owned state. §11.2: XCTest cases (a)–(e): no duplicate beat at the same `now`, beat-less next deadline `min(end, t + 1 s)`, shared-deadline order, end beats beat, no heartbeat burst after a stall. |
| 2 | NIT | `FrozenPosition` / `SegmentPosition` undefined | **Addressed** (§3.1.1): both declared `private` with the suggested fields; `freeze() -> FrozenPosition?` and `position(nowNs:) -> SegmentPosition?` return `nil` when no segment is armed, and the engine's `nil` handling is specified. §1.7, §4.2.1 and §5.3 reference the types. |
| 3 | NIT | `XCTAssertEqual` on labeled tuples doesn't compile | **Addressed.** `nextAnchor` now returns the `Equatable` struct `Anchor`, and `due()` returns `DueResult` (§3.1.1). §11.2 assertions use `XCTAssertEqual` on structs or on individual fields. |
| 4 | NIT | Asymmetric double constructor vs. tenths `copyWith` | **Addressed** (§1.3): the constructor takes an optional `int? beatIntervalTenths`, which wins over `beatIntervalSeconds` and is only clamped. `copyWith` and the stepper pass tenths straight through, and `fromMap` keeps the double path. |

## Round-4 revision log (response to design-review.md round 4, CHANGES_REQUESTED: HIGH 1, MEDIUM 1, NIT 2)

| # | Severity | Finding | Resolution |
|---|---|---|---|
| 1 | HIGH | Phase-entry snapshot emitted before `armSegment`, so its timing fields describe the previous segment and the ring starts complete | **Addressed** with the reviewer's fix. Every segment entry is now ordered **arm → emit → audio**. §4.4 `enterPhase`: state → `segmentToken += 1; armSegment` → `emit()` → cue → tick, plus a note on why the old order broke the `handlePhaseElapsed` path. §3.2 `enterStage`: the reminder, transition and countdown bullets were reordered the same way. §3.3: reminder steps are now state → arm cap → capture `gen`/`seg` → emit → `speakReminder`, which keeps the round-2 NIT 6 rule (capture after arm). §5.3: new "Resume order" paragraph (restore → arm with rewound `startNs` → emit → tick/speak). §1.7: new "Segment-entry ordering" paragraph saying every segment-entry emit follows `armSegment`; the `repCompleted` emit keeps its 0 overrides. §8.2: notes that `initialProgress ≈ 0` at phase entry. §11.4 #1: new simulator check that the first snapshot of each phase has `phaseRemainingMs ≈ phaseDurationMs` (within 50 ms) and `phaseEndsAtMs − phaseStartedAtMs == phaseDurationMs`. §12 row updated. |
| 2 | MEDIUM | Clock fire handler posts a `gen` that only main owns (cross-thread read) | **Addressed** with the preferred option. §4.2 fire handler: `post(r.event, seg: currentToken)` with no `gen`. §4.2.1 "Event delivery": `handle(_:seg:)` guards only `seg == segmentToken`. This also covers the generation check, because `segmentToken` is bumped with every `generation` bump. Added the sentence "The clock queue never reads any engine property." §5.1: clock events carry only `seg`; the reminder closure (captured on main) keeps `gen` + `seg` + `state == .reminder`. |
| 3 | NIT | "Armed" undefined for `freeze()`/`position()` after `segmentEnd` and `cancel()` | **Addressed** (§3.1.1, §4.2, §4.2.1). Armed ⇔ `currentToken != 0`. `cancel()` also sets `segment = nil`. `freeze()`/`position()` return `nil` iff `currentToken == 0`. After `segmentEnd` the segment stays armed until main arms the next one, and with Finding 1 applied no segment-entry emit can observe that window. |
| 4 | NIT | Snapshot timing fields unspecified in non-phase states | **Addressed** (§1.7). New "Phase-timing rule": `phaseDurationMs`, `phaseRemainingMs`, `phaseStartedAtMs` and `phaseEndsAtMs` are non-zero only in `breathingPreparation`/`firstPhase`/`secondPhase` and in `paused` in a phase (frozen remainder there, epoch fields 0). They are 0 in every other state, including `paused` in a start stage, and `emit()` enforces this with one `isPhaseState` check. Table rows, the paused paragraph and the `emitCurrentSnapshot` paragraph reference the rule. §11.1 `session_plan_test.dart`: new decode cases (phase map with 64-bit epoch values, non-phase maps decode 0, paused map). |

No finding required a change to user-visible behaviour defined in `spec.md`.
