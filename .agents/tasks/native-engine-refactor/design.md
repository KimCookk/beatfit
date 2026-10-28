# Native Engine Refactor — Technical Design

Status: **revision pass** (addresses `design-review.json`, verdict CHANGES_REQUESTED — 3 HIGH, 5
MEDIUM, 6 NIT). All findings are resolved or explicitly dispositioned; see "Review responses" at the
end of this document for the per-finding ledger.
Scope target: iOS first. Android kept compiling only (NFR-11). Korean only (NFR-10).

## Overview

This refactor replaces the current "audio-completion drives the state machine" runtime with a
**native time-based Phase Clock that is the single source of truth**, and introduces a clean,
exercise-agnostic **Dart ↔ Native contract**. Dart owns all exercise knowledge: it builds a
fully-resolved `SessionPlan` from an `Exercise` and ships it over the method channel. Native
runs that plan on a Phase Clock, schedules breathing Cues and the metronome *against* the
clock (audio follows the clock, never the reverse), and streams authoritative `SessionSnapshot`
events back. Flutter renders snapshots and computes nothing. The seven-exercise catalog, the
squat bracing exception, the standard-vs-bracing rep rule, the action-language labels, and the
reminder text all live as **Dart data** so growing from 7 to 100 exercises never touches native.

Alongside the re-platforming, the behavioral redesign lands in the same work item: the 0.5-second
feature is removed (integer seconds only), breathing collapses to a single ON/OFF, the breathing
sound becomes a short one-shot Cue decoupled from phase time, tempo is owned by a 1-tick-per-second
metronome built from the existing beat sources, rep counting speaks Korean ordinals, and the UI
becomes an eyes-free minimal session screen using per-exercise action language.

The hardest technical problem — and the one this design commits to explicitly — is keeping the
Phase Clock accurate while backgrounded with the screen locked (NFR-6). The current code gets this
"for free" because `AVAudioPlayer`/`audioPlayerDidFinishPlaying` fire on the audio render thread,
which iOS keeps alive under `UIBackgroundModes: [audio]`. A naive `Timer`/`DispatchSourceTimer`
on the main run loop is throttled when backgrounded, so moving "off audio completion" without care
would break background continuation. The design solves this with a **continuously-playing silent
keep-alive audio stream plus a wall-clock-anchored `DispatchSourceTimer` on a dedicated serial
queue** — see "Phase Clock" below.

---

## Part 1 — The Dart ↔ Native Contract (centerpiece)

The contract is the stable boundary (NFR-5): `SessionPlan` in, `SessionSnapshot` out, four control
methods. No iOS/AVFoundation type leaks across it, so a future Dart background-audio runtime can
replace the native one without touching these types. Channel names are unchanged:
`MethodChannel('rep_breath/control')`, `EventChannel('rep_breath/events')`. The message *shapes*
change, and the Android stub (NFR-11) must speak the new shapes.

### 1.1 Enums and their wire representation

All enums serialize as their lowercase `name` String (matching today's `enum.name` convention).

```
PhaseType      ∈ { "active", "returnMovement", "breathingPreparation" }
BreathingCue   ∈ { "inhale", "exhale", "hold", "none" }
SessionState   ∈ { "idle", "reminder", "countdown", "breathingPreparation",
                   "firstPhase", "secondPhase", "repCompleted", "paused",
                   "stopped", "completed", "error", "unsupported" }
```

Design decisions and justification:

- **`breathingPreparation` IS a distinct `PhaseType` in the plan (CR-2.1).** The alternative —
  modeling squat's brace-inhale as an ordinary `active` phase carrying `cue=inhale` with zero ticks
  — was rejected because (a) FR-5/NFR-4 require `breathingPreparation` to be a *real named state* in
  the machine that the snapshot reports, and (b) a zero-tick "phase" is a special case the generic
  executor would otherwise have to invent. Making it an explicit phase type keeps native uniform:
  native still treats every phase identically (run metronome for `durationSeconds`, fire the Cue at
  entry, advance on the clock); only the *in-phase running* `state` label (`breathingPreparation`/
  `firstPhase`/`secondPhase`) is derived from the phase's position in the plan (see §1.3 for the
  precise two-layer state rule). There is no squat branch anywhere.
- **`hold` and `none` are both audibly silent (CR-3.1, assumption #3 confirmed as silence).** They
  differ only in intent/documentation: `none` = "no breathing instruction for this phase" (squat
  Descending), `hold` = reserved for a future breath-hold instruction. Native maps both to "play no
  Cue asset". The design does **not** add a distinct hold sound.
- **`unsupported` is a distinct terminal `SessionState` (finding #5, NFR-11a).** It is emitted
  *only* by the Android stub on `start` to mean "this platform cannot run a session, and never
  will". It is kept separate from `error` on purpose: `error` means a genuine, potentially-
  retryable failure on a supported platform (bad plan, missing voice, audio-session failure), and
  the Dart error UI offers a **retry** affordance for it. `unsupported` is permanent — the Dart UI
  renders it as a terminal "iOS 전용" message with **no retry**, and `error` telemetry is not
  polluted by every Android launch. This keeps the state enum honest (an unsupported platform is
  not a failure) and keeps the retry UI correct.
- **`completed` rendering rule (finding #9).** `completed` remains in the enum for a future
  fixed-rep-count mode and is **not reached in MVP** (the engine loops until `stop`). To avoid a
  blank screen if it is ever emitted, the UI rule is explicit: **the UI treats `completed` exactly
  like `stopped` (session-over view).** No separate `completed` layout is added this round.

### 1.2 SessionPlan (Dart → Native)

Dart type (new, in `lib/session_plan.dart`):

```dart
@immutable
class SessionPlan {
  final List<PlanPhase> phases;        // ordered; executor loops back to phases[0] after last
  final bool reminderEnabled;
  final String? reminderVoiceText;     // Korean, resolved in Dart; null when reminder OFF or preview
  final bool breathingCueEnabled;
  final int countdownSeconds;          // "3,2,1" prep; clamped 0..30; spoken Korean
  final bool isPreview;                // preview = run the full phase list once, then auto-stop (see §2.1a)
  // Native always speaks Korean ordinals for rep count; no per-exercise vocab needed (CR-1.2).
}

@immutable
class PlanPhase {
  final PhaseType type;                // active | returnMovement | breathingPreparation
  final int durationSeconds;           // integer ≥ 1
  final BreathingCue breathingCue;     // inhale | exhale | hold | none
  final String metronomeTickSource;    // asset key, e.g. "tick_active" / "tick_return"
  final String displayLabel;           // action-language string native echoes back (data, not a switch key)
  final bool completesRep;             // true on the phase whose completion increments rep count
}
```

**Wire encoding (CR-1.4).** `start` is invoked with a single argument map. `phases` is a `List` of
`Map`s; enums are Strings; asset keys are Strings. Exact shape:

```jsonc
// MethodChannel('rep_breath/control').invokeMethod('start', { ...this map... })
{
  "plan": {
    "phases": [
      {
        "type": "active",
        "durationSeconds": 2,
        "breathingCue": "exhale",
        "metronomeTickSource": "tick_active",
        "displayLabel": "밀기",
        "completesRep": false
      },
      {
        "type": "returnMovement",
        "durationSeconds": 3,
        "breathingCue": "inhale",
        "metronomeTickSource": "tick_return",
        "displayLabel": "돌아오기",
        "completesRep": true
      }
    ],
    "reminderEnabled": true,
    "reminderVoiceText": "가슴을 펴고 바를 밀어낼 준비를 하세요",
    "breathingCueEnabled": true,
    "countdownSeconds": 5,
    "isPreview": false
  }
}
```

- CR-1.1: each `PlanPhase` carries `durationSeconds`, `breathingCue`, `metronomeTickSource`,
  `displayLabel`, `completesRep`. The executor runs `phases` in order then loops to `phases[0]` for
  the next rep.
- CR-1.3: the plan carries **no** exercise id/name/type-that-native-branches-on. `displayLabel` is
  an opaque String native only echoes into snapshots. Native can run a plan for an exercise it has
  never heard of (verified by the throwaway-exercise test, AC-NFR-2.2).
- Squat plan example (CR-2.1 bracing as data): phases =
  `[breathingPreparation(cue=inhale, 2s, completesRep=false),
    active(cue=none, Ndesc s, completesRep=false),
    returnMovement(cue=exhale, Nasc s, completesRep=true)]`.
  The Descending phase is `active` with `cue=none` so no Cue plays but the metronome still ticks
  (AC-5.2). No `if (exercise=="squat")` exists anywhere (AC-5.1).

> **Unverified assumption (flagged):** squat Descending maps to `PhaseType.active` and Ascending to
> `returnMovement`. The action-language table in requirements leaves Squat phase words blank. The
> design uses `displayLabel` "앉기" (descending) / "일어서기" (ascending) and a `breathingPreparation`
> label "숨 참기 준비". **Reviewer: confirm these Korean squat labels** — they are not pinned by the
> requirements table and are my best-guess action language.

### 1.3 SessionSnapshot (Native → Dart) — the only source of progress

Native emits this map on the event channel. It supersedes today's
`{status, preview, count, phase, remaining, phaseSeconds, message}`.

```jsonc
{
  "state": "firstPhase",        // SessionState name (CR-4.1, NFR-4 mapping below)
  "repCount": 3,                // authoritative rep count; Flutter never recomputes (CR-4.2)
  "currentPhaseLabel": "밀기",   // action-language string to display (echoed from plan displayLabel)
  "currentPhaseType": "active", // PhaseType name; UI maps to ring style, never to behavior
  "remainingSecondsInPhase": 2, // integer, counts down within the phase
  "phaseDurationSeconds": 2,    // the phase's total integer duration (ring animates over this)
  "isPreview": false,
  "message": null               // Korean error string when state=="error"; otherwise absent/null
}
```

Field notes:
- **`state` is produced by a two-layer rule (finding #1), not a single "derive from type+index"
  rule.** The earlier draft incorrectly claimed every `state` is derived mechanically from
  `PhaseType` + phase index; that is false for the lifecycle states. The correct rule is:
  - **(a) Lifecycle states** — `idle`, `reminder`, `countdown`, `repCompleted`, `paused`,
    `stopped`, `completed`, `error`, `unsupported` — are set by the engine's **control flow**
    (start sequence, pause/resume/stop calls, countdown tick, rep-completion boundary, error/
    unsupported paths). They are orthogonal to the phase list and are **not** derivable from phase
    type or index.
  - **(b) In-phase running states** — `breathingPreparation`, `firstPhase`, `secondPhase` — are the
    only states derived from the current phase's **position in the plan**. Standard 2-phase plan:
    index 0 → `firstPhase`, index 1 → `secondPhase`. Squat 3-phase plan: index 0 →
    `breathingPreparation`, index 1 → `firstPhase`, index 2 → `secondPhase`. This mapping carries no
    exercise knowledge — it reads `PhaseType.breathingPreparation` → `breathingPreparation`, else
    maps the Nth non-prep phase to first/second by order.
- **`repCompleted` emission is concrete (finding #1, CR-4.3).** On the clock elapse of a phase whose
  `completesRep == true`, the engine, in this exact order:
  1. increments `repCount` by 1;
  2. emits **exactly one** `repCompleted` snapshot carrying the **new** `repCount` and the
     **just-finished** phase's `displayLabel` as `currentPhaseLabel` (so a listener that samples
     only this snapshot still sees the correct count);
  3. triggers the Rep Count Voice for the new `repCount` (see §2.5);
  4. **immediately** advances to the next phase (phase 0 of the next rep, or `breathingPreparation`
     for squat) and emits that phase-entry snapshot (`firstPhase` or `breathingPreparation`).

  The `repCompleted` snapshot is a **momentary count-bump marker**, not a dwell state: there is no
  timed pause on it, and the following phase-entry snapshot (emitted in the same clock-elapse
  handler, synchronously after it) is the **authoritative** snapshot for what the UI displays. The
  UI uses the `repCompleted` snapshot only to update the rep-count number; it then renders the
  phase-entry snapshot for phase/label/ring. (If the OS batches the two synchronous `emit()` calls,
  Flutter still processes both in order; because the second is authoritative, no anti-flicker
  logic is required — the UI may even coalesce them.)
- `phaseDurationSeconds` replaces the old `phaseSeconds` (double). It is an **integer** now; the UI
  ring animates `remaining→0` over this duration (see UI section). Providing both `remaining` and
  `duration` lets the ring resync exactly on foreground return (NFR-7) without Flutter timers.
- **Emission points (CR-4.3):** exactly one snapshot on each transition — on `onListen` (current
  state, parity with today's `emit()`), on entering `reminder`, on entering `countdown` and on each
  countdown second, on each phase entry (`breathingPreparation`/`firstPhase`/`secondPhase`), on rep
  completion (`repCompleted` with the incremented `repCount`), on pause (`paused`), on stop
  (`stopped`), on completion (`completed`, not reached in MVP — see assumption #1), and on error
  (`error` + `message`).
- **`remainingSecondsInPhase` cadence:** native emits a fresh snapshot once per second as the clock
  ticks down, so the lock-screen-return value is current to the second (CR-4.2/NFR-7).

### 1.4 Control methods (CR-5)

| Method | Args | Returns | Native semantics |
|---|---|---|---|
| `loadSettings` | — | settings map (§4.3) | unchanged pattern |
| `saveSettings` | settings map | null | unchanged pattern |
| `start` | `{ "plan": <SessionPlan map> }` | null | validate → activate session → run plan on Phase Clock |
| `pause` | — | null | freeze clock + keep-alive, stop metronome/Cue/voice, emit `paused` (guarded — see table below) |
| `resume` | — | null | re-activate session, restart keep-alive, resume clock from frozen remainder, emit phase state (guarded) |
| `stop` | — | null | halt clock+keep-alive+metronome+Cue+voice, deactivate session, emit `stopped` (valid from any state) |

- **CR-5.1:** `start` takes the full plan (preferred form). Preview is a flag *inside* the plan
  (`isPreview`), not a separate method, so the Android stub and the contract have one entry point.
- **CR-5.2 — `stop()` is immediate and total:** cancels the `DispatchSourceTimer`, stops the
  keep-alive stream, stops the metronome player, stops any Cue player, `stopSpeaking(.immediate)`,
  clears `MPNowPlayingInfo`, `setActive(false, .notifyOthersOnDeactivation)`, sets state `stopped`,
  emits once. This must hold from **any** state (countdown, firstPhase, secondPhase,
  breathingPreparation, repCompleted) — TC-4.
- **CR-5.3 — pause/resume rule (RE-DECIDED, assumption #5):** the new rule is
  **freeze-and-continue**. On `pause`, the Phase Clock records `remainingSecondsInPhase` and the
  current phase index, stops all audio (metronome, any in-flight Cue, voice), and emits `paused`. On
  `resume`, the clock restarts the *same* phase from the frozen `remainingSecondsInPhase` (not from
  the phase start, and with **no** 3-second re-countdown). Justification: the old "restart the phase
  / prefix a 3s countdown" rule exists because the old engine could only replay a whole pre-rendered
  phase WAV; the new metronome is scheduled per-second against the clock, so it can resume mid-phase
  cleanly. For eyes-free use, freeze-and-continue is the least surprising: the user's rep count and
  position are preserved exactly.
  - **Pause/resume legal-state guard (finding #4).** `pause()` and `resume()` are not valid from
    every state. The guard is:

    | From state | `pause()` | `resume()` |
    |---|---|---|
    | `countdown` | valid — freeze remaining countdown **second** (integer) + the countdown position | valid — resume the frozen countdown second, then proceed to phase 0 |
    | `breathingPreparation` | valid — freeze `remainingSecondsInPhase` | valid — resume same prep phase from remainder |
    | `firstPhase` | valid — freeze `remainingSecondsInPhase` | valid — resume same phase from remainder |
    | `secondPhase` | valid — freeze `remainingSecondsInPhase` | valid — resume same phase from remainder |
    | `repCompleted` | valid — treated as the entry of the next phase it is advancing into; freeze that phase's full duration | valid — resume that next phase |
    | `reminder` | **no-op** (reminder voice is pre-session; interruption there just drops the reminder) | n/a |
    | `idle` / `paused` / `stopped` / `completed` / `error` / `unsupported` | **no-op** | **no-op** except `paused` → the single legal resume |

    An interruption (§2.6) calls `engine.pause()`; because pause is **valid from `countdown` and
    `breathingPreparation`**, a phone call during the 3-2-1 or during squat bracing-prep freezes
    cleanly instead of being dropped or crashing (confirms the finding-#4 interruption-during-
    countdown path). `resume()` restores the **exact** frozen state, including a frozen countdown
    second — e.g. paused at "2" resumes speaking/showing "2" then "1".
  - **Metronome tick cadence across pause/resume (finding #7).** Because durations are integer
    seconds and the clock ticks per whole second, the frozen state always has an integer
    `remainingSecondsInPhase`. The resume rule is stated exactly: **on `resume`, the metronome fires
    a tick immediately (coincident with the resumed second) and then once per second until the phase
    elapses.** Consequence: a phase paused mid-way and resumed may produce **more than `N`** audible
    ticks for an `N`-second phase (the second that was interrupted gets a fresh tick on resume). The
    per-phase tick count is therefore **guaranteed `N` only for an uninterrupted phase**; across a
    pause it is **best-effort, not guaranteed `N`**, and this is accepted. (AC-4.2's exactly-`N`
    invariant is scoped to uninterrupted phases, matching the TC-1 tick-count cases which assume no
    pause.)
  - Pause/resume do **not** re-fire the breathing Cue (it is a one-shot fired at phase *entry*;
    resume is mid-phase, so no new Cue). This matches FR-3 (Cue decoupled from time).
  - **Keep-alive lifecycle on resume (finding #6).** `resume()` re-activates the `AVAudioSession`
    and **restarts the silent keep-alive stream before re-arming the clock** — see §2.2. This is
    required because an interruption's `setActive(false)` (and some route changes) can tear down the
    keep-alive; without restarting it, the clock could silently stall while backgrounded.
- **CR-5.4:** channel names unchanged; new shapes documented here; the Android stub (NFR-11) accepts
  the new `start` arg shape and emits the new snapshot shape.

---

## Part 2 — Native iOS runtime

File: `ios/Runner/AppDelegate.swift` is refactored. `RepAudio` is replaced by a set of
collaborators inside the same file (keeping one Swift file to minimize Xcode project churn):
`WorkoutEngine` (state/clock/transitions), `PhaseClock`, `MetronomePlayer`, `BreathingCuePlayer`,
`VoiceGuide`. `AppDelegate` wiring (channel + event stream handler) stays structurally the same.

### 2.1 WorkoutEngine — the generic executor (single source of truth)

`WorkoutEngine` holds: the decoded `[PlanPhase]`, `currentPhaseIndex`, `repCount`,
`SessionState`, `breathingCueEnabled`, `isPreview`. It owns the event sink and is the only thing
that calls `emit()`. It contains **zero** exercise identifiers or names (AC-NFR-2.1/NFR-3.1); it
operates purely on the plan's phase list. It emits the four logical events the requirements name —
`phaseStarted`, `breathingCueRequested`, `repCompleted`, `workoutStopped` — internally as method
calls to its collaborators and as `SessionSnapshot`s to Dart (these events are not separate channel
messages; they are the engine's internal vocabulary, surfaced through `state` transitions).

Per-phase execution (FR-10, the phase execution rule):
1. On entering phase *i*: set `currentPhaseIndex=i`, derive `SessionState` from type+index, emit a
   `phaseStarted` snapshot (`currentPhaseLabel = phase.displayLabel`, `remaining = duration`).
2. Determine the Cue from `phase.breathingCue`; **if `breathingCueEnabled` and cue ∉ {hold,none}**,
   tell `BreathingCuePlayer` to fire it (fire-and-forget).
3. Tell `MetronomePlayer` to start ticking once per second for `phase.durationSeconds`.
4. Arm the `PhaseClock` for `phase.durationSeconds`.
5. On clock elapse, in order (non-preview):
   a. if `phase.completesRep`: increment `repCount`, emit exactly one `repCompleted` snapshot
      (new `repCount` + just-finished phase label), and trigger the Rep Count Voice for the new
      count (§2.5);
   b. advance to phase *i+1*, or loop to phase 0 (next rep), and emit that phase-entry snapshot.
   (The two emits in 5a/5b are synchronous and ordered; §1.3 defines which is authoritative.)
   Preview overrides this elapse behavior entirely — see §2.1a.

The engine **never** advances from an audio/speech completion callback (AC-NFR-1.1). Cue/tick/voice
completion callbacks are either unused or used only to recycle player instances — they do not touch
state. Killing or failing a sound does not change timing (AC-NFR-1.2); the clock still elapses.

Rep-count voice: see §2.5 for the exact timing change (completion-time, not phase-entry), the
ordinal table, and the fallback. This is the only place rep numbers are spoken; the old English
"one".."ten" is removed (AC-7.3, NFR-10.1).

### 2.1a Preview semantics (finding #2, assumption #4 — pinned)

Preview is a flag inside the plan (`isPreview == true`), not a separate control method. Its behavior
is pinned exactly so it is unambiguous for both standard and squat plans:

- The engine runs **`phases[0..n-1]` exactly once** — the full phase list in order, *including*
  squat's `breathingPreparation` phase. There is no second rep and no loop back to phase 0.
- Metronome ticks and breathing Cues play **normally** (same per-phase behavior as a real set), so
  the user hears the real rhythm and breathing timing they are previewing.
- `repCount` **stays 0** for the entire preview and **no rep ordinal is spoken**: `completesRep` is
  **ignored** in preview (neither the increment nor the `repCompleted` snapshot nor the Rep Count
  Voice fire). This resolves the earlier contradiction between "non-counting rep" and the normal
  increment path.
- **Reminder Voice is suppressed** in preview (Dart already sets `reminderVoiceText = null` when
  `isPreview`, §3.3, and native also skips it defensively).
- **Countdown is suppressed** in preview (decision): preview is a "미리 듣기" of the *rhythm*, and a
  3-2-1 before a single demo loop is noise. `countdownSeconds` is ignored when `isPreview`.
- On the **final phase's clock elapse**, the engine calls `stop()` (emits `stopped`) instead of
  advancing/looping. The preview thus auto-ends after one pass with the engine fully torn down,
  exactly like a user-issued stop.
- Pause/resume/stop remain valid during preview with the same guards as a real session (a stop
  mid-preview just ends it early).

### 2.2 PhaseClock — time axis that survives backgrounding (NFR-6, the primary risk)

**Mechanism chosen:** a `DispatchSourceTimer` on a dedicated serial `DispatchQueue`, anchored to
`DispatchTime`/wall-clock, **plus a continuously-playing silent keep-alive audio stream** that
holds the app alive in the background under `UIBackgroundModes:[audio]`.

Why this, over the alternatives:
- **Plain `Timer`/main-run-loop `DispatchSourceTimer` (rejected):** throttled/suspended when the app
  is backgrounded or the screen locks. Would break AC-NFR-6.1.
- **CADisplayLink (rejected):** tied to the display refresh; does not fire while the screen is off.
  Wrong tool for eyes-free/locked operation.
- **Re-deriving phase advance from audio-completion (rejected — this is exactly what we remove):**
  violates NFR-1.
- **Chosen: silent keep-alive stream + dispatch-source timer, wall-clock anchored.** The keep-alive
  is a looping near-silent audio buffer (a short silent WAV played on loop via `AVAudioPlayer` with
  `numberOfLoops = -1`, volume ~0) on the already-active `AVAudioSession(.playback,
  .mixWithOthers)`. Continuous audio playback is what keeps the process scheduled in the background
  (the same property the old design relied on, but now the audio is a dumb keep-alive rather than
  the state driver). The `DispatchSourceTimer` fires every second; **each fire compares against a
  stored wall-clock anchor** (`startTime + elapsedPhases`), so even if the OS coalesces or briefly
  delays a fire, the clock corrects to real elapsed time rather than drifting. The metronome
  schedules its per-second ticks against the same anchor.

This keeps the Phase Clock the single driver (NFR-1) while preserving background continuation
(NFR-6). The design explicitly treats the keep-alive stream as a **non-driving** audio role: it
never feeds a completion callback into state.

**Keep-alive lifecycle, tied to the session (finding #6).** The keep-alive stream is not a one-time
start-up concern; it is started and stopped in lockstep with the clock so a mid-set teardown cannot
silently stall it:
- **start:** `activate()` (on `start`) activates the `AVAudioSession` and starts the keep-alive loop
  *before* arming the clock.
- **pause:** `pause()` stops the keep-alive (the clock is frozen, so holding the process awake is
  unnecessary and wastes battery).
- **resume:** `resume()` **re-activates the session and restarts the keep-alive before re-arming the
  clock** (CR-5.3). This is the critical fix: an interruption's `setActive(false)` on `.began`, or a
  route change, can deactivate the session and evict the keep-alive; resuming without restarting it
  would leave the clock running on a backgrounded process the OS can suspend — the exact NFR-6
  failure mode.
- **stop:** `stop()` stops the keep-alive and deactivates the session.
- **watchdog (defensive):** the per-second clock handler also re-asserts the keep-alive player's
  `isPlaying`; if it finds the keep-alive unexpectedly stopped while the session is active (e.g. the
  OS reclaimed it), it restarts it. This is a cheap belt-and-suspenders check; the primary guarantee
  is the explicit start/resume restarts above.

> **Unverified assumption (flagged):** a near-silent looping keep-alive stream is sufficient to keep
> the `DispatchSourceTimer` firing on time while backgrounded on the target iOS 17/18 device. This is
> the single highest-risk item and is explicitly **on-device integration-tested** (TC-6), not
> unit-tested (AC-NFR-12.3). Reviewer: confirm that a silent keep-alive is acceptable App-Store-wise
> for this audio-background use (the app does play real guidance audio throughout, so the background
> audio entitlement is legitimately used).

Clamps (CR-2.2) — the two clamp layers are deliberate inner/outer bounds, not a contradiction
(finding #8): **Dart owns the user-facing clamps** (first phase 1..10s, second phase 1..15s; §3.4),
and **native's `durationSeconds` clamp 1..60 is a defensive OUTER bound** that never triggers for a
Dart-built plan and exists only so a malformed/hostile plan at the channel boundary cannot arm a
zero-length or absurd phase. The `breathingPreparation` duration is **not** user-settable and has no
settings field: it is a **fixed constant** (2s) defined in `buildPlan` / `BreathingPattern.bracing`
(§3.3), so no Dart clamp applies to it and native's 1..60 outer bound covers it trivially.
`countdownSeconds` 0..30.

### 2.3 MetronomePlayer (FR-4)

Ticks once per second for the phase's integer duration. Tick count == duration exactly (AC-4.2):
an N-second phase schedules ticks at phase-relative offsets **t = 0, 1, …, N−1** (tick at phase
entry, coincident with the Cue; AC-3.4, assumption #6 resolved to "tick fires at t=0 alongside the
Cue"). This yields exactly N ticks **for an uninterrupted phase**. Across a pause/resume the count
may exceed N because resume re-ticks the resumed second (CR-5.3, finding #7); the exactly-N
invariant is scoped to uninterrupted phases. Ticks are driven by the Phase Clock anchor (AC-4.3),
not by audio completion. Source asset: a short trimmed tick WAV rendered from the **existing**
`contraction_beat.mp3`/`release_beat.mp3` (AC-4.1) — see §4.1. `metronomeTickSource` in the plan
selects which tick asset (`tick_active` from contraction_beat, `tick_return` from release_beat), so
the two phases keep their distinct beat character without native branching.

### 2.4 BreathingCuePlayer (FR-3, CR-3)

Holds two short preloaded `AVAudioPlayer`s for `inhale.wav` / `exhale.wav`. `fire(cue)` plays the
matching clip once and returns immediately (fire-and-forget, CR-3.2). `hold`/`none` → no-op. Cue
length is never part of time math (FR-11, AC-3.3): the engine does not wait for or measure it.

### 2.5 VoiceGuide (FR-7, NFR-10)

Korean `AVSpeechSynthesizer`. Three roles: Reminder Voice (once before countdown, only if
`reminderEnabled` and `reminderVoiceText != null`, never repeats — AC-7.1), Countdown Voice
("삼, 이, 일" every start regardless of reminder — AC-7.2), Rep Count Voice (Korean ordinals on rep
completion — AC-7.3). The voice guard changes from `en-US` to `ko-KR` (NFR-10): on `start`, if
`AVSpeechSynthesisVoice(language:"ko-KR") == nil`, the engine emits `error` with a Korean message
("기기 설정에서 한국어 음성 데이터를 확인해주세요.") and does not start (AC-NFR-10.2). The old
`en-US` guard and English utterances are deleted (AC-NFR-10.1).

**Rep Count Voice — timing change, table, and fallback (finding #3):**
- **Timing is an intentional change.** The *current* engine speaks the number at the **start** of
  the active phase (verified: `AppDelegate.swift` `playPhase()` calls `speak(["one"…"ten"][number-1])`
  when entering the contraction phase). The new design speaks the ordinal at **rep completion** —
  on the `completesRep` clock elapse, carried by the `repCompleted` snapshot (§1.3 step 5a). This is
  a deliberate behavioral shift (the user now hears "하나" *after* finishing the first rep and hears
  no number *entering* the first rep), aligning with FR-7's Rep Count Voice row ("when one rep cycle
  completes"). It is called out here so it is not mistaken for a regression. Eyes-free pacing during
  the rep is carried by the **metronome** (tempo) and the **breathing Cue** (direction), which fire
  at phase entry — the rep number was never the pacing signal, so moving it to completion does not
  remove an entry cue the user relies on.
- **Ordinal system: 순우리말 (native Korean) numerals 1..20, then Sino-Korean beyond.** The table is
  exactly: `1 하나, 2 둘, 3 셋, 4 넷, 5 다섯, 6 여섯, 7 일곱, 8 여덟, 9 아홉, 10 열, 11 열하나,
  12 열둘, 13 열셋, 14 열넷, 15 열다섯, 16 열여섯, 17 열일곱, 18 열여덟, 19 열아홉, 20 스물`
  (20 entries). 순우리말 is chosen over Sino-Korean (일, 이, 삼…) because it is how Korean speakers
  naturally count repetitions ("한 개, 두 개…"), matching the counting feel the app wants.
- **Fallback for counts > 20:** speak the **Sino-Korean numeric reading** of the integer (21 →
  "이십일", 30 → "삼십", 100 → "백"), produced by a small Sino-Korean number formatter in
  `VoiceGuide`. This is deterministic for any positive integer and avoids the awkward long 순우리말
  compounds past 20. The fallback string is therefore always defined (never silent, never a raw
  Arabic numeral read by the TTS engine's default). The 20-entry table length and the >20 Sino
  fallback are a **design decision** (the spec leaves the table size open) and are flagged for
  confirmation in the review ledger.

### 2.6 Interruption / route-change / foreground (NFR-6, 7, 8)

The existing observers are **kept** and now route into the new engine:
- Interruption `.began` → `engine.pause()` (AC-NFR-8.1). Because `pause()` is valid from
  `countdown` and `breathingPreparation` (CR-5.3 guard table, finding #4), an interrupting call
  during the 3-2-1 or during squat bracing-prep freezes cleanly rather than being dropped or
  crashing. No auto-resume on `.ended` (AC-NFR-8.3) — the `.ended` handler is intentionally absent;
  the user resumes via lock-screen or in-app control. When the user *does* resume after an
  interruption, `resume()` re-activates the session and **restarts the keep-alive before re-arming
  the clock** (finding #6), because `.began` ran `setActive(false)`.
- Route change `oldDeviceUnavailable` (headphone unplug) → `engine.pause()` (AC-NFR-8.2).
- `mediaServicesWereReset` → `engine.fail(...)` with the existing Korean reset message.
- `MPRemoteCommandCenter` play/pause/stop → engine resume/pause/stop (lock-screen controls).
- **Foreground return (NFR-7):** no extra work needed on the engine side — because the engine is
  the source of truth and emits on `onListen`, Flutter re-subscribing yields an immediate snapshot
  of current state (AC-NFR-7.1), and because the UI renders snapshots verbatim, the displayed
  rep/phase/remaining equal native's (AC-NFR-7.2). The per-second emits keep `remaining` fresh.

`AVAudioSession` config is unchanged: `.playback` + `.mixWithOthers`, activate on start, deactivate
on stop. `UIBackgroundModes:[audio]` unchanged in Info.plist.

### 2.7 Error handling (concrete, per operation)

| Operation | Failure condition | Recoverable? | Caller receives | Logged |
|---|---|---|---|---|
| `start` plan decode | malformed/empty `phases`, non-int duration | fatal to start | `error` snapshot + Korean msg "운동 정보를 불러오지 못했어요. 다시 시작해주세요."; `FlutterError` from method call | engine emits `error`; no NSLog of user data |
| ko-KR voice missing | `AVSpeechSynthesisVoice(language:"ko-KR")==nil` | fatal to start | `error` snapshot "기기 설정에서 한국어 음성 데이터를 확인해주세요."; session not activated | emitted via `message` |
| `activate()` session | `setCategory/setActive` throws | fatal to start | `error` "오디오를 준비하지 못했어요. 다시 시작해주세요."; no session left active | caught in handler |
| Cue/tick asset missing or decode fails | bundle lookup nil / `AVAudioPlayer` init throws | **non-fatal** — clock continues (AC-NFR-1.2) | no state change; one-time `error`-free silent skip of that sound; engine keeps advancing | debug log only, no snapshot error |
| keep-alive stream fails to START (on `start` or `resume`) | `AVAudioPlayer` loop init / play fails | fatal to background continuity | `error` "백그라운드 재생을 준비하지 못했어요." and stop | emitted |
| keep-alive stream stops MID-SET (OS eviction after interrupt/route cycle) | per-second watchdog finds `!isPlaying` while session active | recoverable — restart in place | no state change if restart succeeds; if restart fails → `error` + stop | debug log on restart; `error` only if restart fails |
| `mediaServicesWereReset` | system notification | fatal (must restart) | `error` "오디오 연결이 초기화됐어요. 다시 시작해주세요." | emitted |

Rationale for the Cue/tick case being non-fatal: FR-3/FR-4 make sounds followers of the clock; a
missing tick must not stall timing. This is a deliberate change from today, where a failed asset
calls `fail()`. A **missing required Cue/tick asset is logged once** but does not abort the set.

### 2.8 Input validation (per external input)

Native re-validates the plan defensively (Dart is the primary validator, but the contract boundary
must not trust its input — NFR, "invariant ownership"):

| Input | Rule | On failure |
|---|---|---|
| `plan.phases` | required, non-empty List | `error` (fatal start) |
| `phase.type` | required, ∈ PhaseType names | treat unknown as `active` + debug-log (forward-compat) |
| `phase.durationSeconds` | required int, clamp to defensive OUTER bound 1..60 (never triggers for Dart-built plans; Dart owns the real 1..10 / 1..15 bounds — finding #8) | clamp; log if out of range |
| `phase.breathingCue` | optional, default `none`, ∈ BreathingCue names | unknown → `none` |
| `phase.metronomeTickSource` | required String asset key | if asset absent → silent-skip ticks (non-fatal) |
| `phase.displayLabel` | required String | empty allowed; UI shows blank label |
| `phase.completesRep` | required bool | missing → false |
| `reminderEnabled`/`breathingCueEnabled`/`isPreview` | bool, default false | missing → false |
| `countdownSeconds` | int, clamp 0..30 | clamp |
| `reminderVoiceText` | optional String | null ⇒ no reminder voice even if enabled |

**Invariant ownership:** the *rep-completion rule* (which phase increments the count) is owned by
**Dart data** (`PlanPhase.completesRep`) because exercises differ (standard: returnMovement
completes; squat: ascending/returnMovement completes). Native only reads the flag — it owns the
*enforcement* (incrementing exactly once per flagged boundary, AC-6.2) but not the *policy*. The
*integer-second range* invariant is **owned by Dart** — `ExerciseSessionConfiguration` applies the
user-facing clamps (first 1..10, second 1..15) and `buildPlan` fixes the bracing-prep constant (2s).
Native's 1..60 clamp is a strictly-wider **defensive outer bound** at the trust boundary, not a
competing source of truth; for any plan Dart builds it is a no-op (finding #8).

---

## Part 3 — Dart domain model & conversion

### 3.1 Exercise domain model (FR-14) — new file `lib/exercise.dart`

```dart
enum PhaseType { active, returnMovement, breathingPreparation }
enum BreathingCue { inhale, exhale, hold, none }

@immutable
class ExercisePhase {
  final PhaseType type;
  final String displayName;     // action language, e.g. "밀기"
  final BreathingCue breathingCue;
}

@immutable
class BreathingPattern {
  // 'standard' = [active→exhale, returnMovement→inhale];
  // 'bracing'  = [breathingPreparation→inhale, active(descend)→none, returnMovement(ascend)→exhale]
  final List<ExercisePhase> template;   // defines phase order, types, cues as DATA (AC-14.2, AC-5.1)
  const BreathingPattern.standard(...);
  const BreathingPattern.bracing(...);
}

@immutable
class Exercise {
  final String id;              // 'chestPress', 'latPulldown', …
  final String name;            // Korean display name for settings/session header
  final BreathingPattern breathingPattern;  // phases carry their own displayName action labels
  final String? reminderText;   // Korean reminder voice phrase (assumption #2, flagged)

  // Action-language labels are READ FROM the pattern's phases — single source of truth (finding #12):
  String get firstPhaseLabel  => breathingPattern.firstNonPrepPhase.displayName;   // e.g. "밀기"
  String get secondPhaseLabel => breathingPattern.secondNonPrepPhase.displayName;  // e.g. "돌아오기"
}
```

**Single source of truth for action-language labels (finding #12).** The earlier draft stored
`firstPhaseLabel`/`secondPhaseLabel` on `Exercise` *and* `displayName` on each `ExercisePhase`,
giving two places to edit the same string and inviting drift (the settings screen read one,
`buildPlan` read the other). This is fixed: the **phases inside `breathingPattern.template` are the
only source** of the action-language strings; `Exercise.firstPhaseLabel`/`secondPhaseLabel` become
**derived getters** that read the template phases. Both the settings steppers and `buildPlan` read
the labels from the same template phases.

The squat exception is **pure data**: Squat's `breathingPattern` is `bracing` with a
`breathingPreparation` phase; every other exercise uses `standard`. No code branches on `id`.

### 3.2 ExerciseRepository (FR-2, NFR-2) — the 7-exercise catalog

Replaces the old `ExerciseCatalog` (`ex1/ex2/ex3`). Holds exactly the seven MVP exercises as `const`
data with their action-language labels from the FR-2 table. Adding an eighth is a single list entry
(AC-2.3, NFR-2.2). The repository is pure Dart, unit-testable without a device (AC-NFR-12.1).

### 3.3 Exercise → SessionPlan conversion (CR-1)

`SessionPlan buildPlan(Exercise ex, ExerciseSessionConfiguration cfg)`:
- Expands `breathingPattern.template` into `PlanPhase`s, assigning each phase's
  `durationSeconds` from `cfg` (`firstPhaseDuration` for the first `active`, `secondPhaseDuration`
  for `returnMovement`) and from a **fixed module-level constant `kBracingPrepSeconds = 2`** for the
  `breathingPreparation` phase (finding #8). The bracing-prep duration is **not** a field on
  `ExerciseSessionConfiguration` and has **no stepper** — it is not user-settable, so neither the
  first (1..10) nor second (1..15) Dart clamp applies to it; it is a constant owned here.
- Sets `breathingCue` from the template, `metronomeTickSource` from phase type
  (`active`/`breathingPreparation` → `tick_active`, `returnMovement` → `tick_return`),
  `displayLabel` from the phase's action language, and `completesRep` on the `returnMovement`
  (standard) or the final ascending phase (squat).
- Sets session fields from `cfg` + reminder resolution (reminder text only when
  `reminderEnabled && !isPreview`, mirroring today's guidance gating).
- This is the only place exercise knowledge turns into a plan; it is pure Dart and unit-tested
  (AC-NFR-12.1): feeding ChestPress 2s/3s yields the exact `phases` list in §1.2.

### 3.4 ExerciseSessionConfiguration & persistence (FR-13, FR-8, FR-9)

```dart
@immutable
class ExerciseSessionConfiguration {
  final String exerciseId;
  final int firstPhaseDuration;   // integer seconds, clamp 1..10
  final int secondPhaseDuration;  // integer seconds, clamp 1..15
  final bool reminderEnabled;
  final bool breathingCueEnabled;
}
```

- Integer seconds only; the half-second (`×2`) encoding, `contractionHalf/releaseHalf`,
  `contractionSeconds/releaseSeconds`, and `_formatHalf` are all removed (FR-8).
- Breathing is a single bool (FR-9); no Cue-length field exists anywhere (AC-9.1).
- The removed keys `contractionFirst` and `mode` are gone (FR-12): flow is always
  exercise-selection; reminder is a plain bool.
- **Migration (assumption #7 → decision):** old persisted keys are **discarded**, not migrated. On
  load, if the stored map contains old keys (`contractionHalf`, `mode`, `contractionFirst`) or lacks
  the new ones, `loadSettings` returns defaults (`firstPhaseDuration=2, secondPhaseDuration=3,
  reminderEnabled=false, breathingCueEnabled=true, exerciseId=first`). Rationale: the half-second→
  integer and contraction→phase remodel has no clean 1:1 mapping, the app is pre-release (v0.1.0),
  and a clean default is less surprising than a half-translated state. Clamp bounds: first 1..10,
  second 1..15 (replacing the old 1.0..5.0 / 1.0..8.0 ranges, now in whole seconds).

Clamp bounds above are **my decision** (FR-13 says "design fixes exact bounds"). Flagged for review.

### 3.5 WorkoutPlatform interface (NFR-5)

`WorkoutPlatform` stays the abstraction (AC-NFR-5.2) but its signature changes to the new contract:

```dart
abstract class WorkoutPlatform {
  ValueListenable<SessionSnapshot> get snapshot;
  Future<ExerciseSessionConfiguration> loadSettings();
  Future<void> saveSettings(ExerciseSessionConfiguration cfg);
  Future<void> start(SessionPlan plan);     // preview is a flag inside the plan
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
}
```

`SessionSnapshot` is the Dart mirror of §1.3, decoded in `SessionSnapshot.fromMap` (pure, unit-
tested — AC-NFR-12.1). `NativeWorkoutPlatform` serializes the plan per §1.2 and decodes snapshots.
A future Dart-runtime implementation implements the same interface (NFR-5.1/5.2).

---

## Part 4 — Assets & tooling (NFR-9)

### 4.1 `tool/render_audio.py` changes

- **Remove** the per-duration half-second render loop (`contraction_2..10`, `release_2..16`) and the
  `phase(...)`/`half` machinery (FR-8, AC-8.3). The "27 cues / 0.5s resolution" output and print
  line are removed.
- **Add** two short one-shot Cue renders: trim `source/inhale.mp3` → `rendered/inhale.wav` and
  `source/exhale.mp3` → `rendered/exhale.wav`, each clipped to ~0.6–0.9s with fade in/out to avoid
  clicks (AC-3.1). No tempo-fitting to a phase duration (the Cue is time-independent).
- **Add** two short tick renders from the **existing** beats (no new recording, AC-4.1/NFR-9.1):
  trim `source/contraction_beat.mp3` → `rendered/tick_active.wav` and `source/release_beat.mp3` →
  `rendered/tick_return.wav`, each a single short tick (~0.1–0.2s). Native repeats the tick per
  second (native scheduling), so the render is a single tick, not a pre-looped track.
- **Keep** rendered output committed (no ffmpeg at build time, AC-NFR-9.2). Delete the now-unused
  `preparation_tick/preparation_start/start_gap` and all `contraction_*/release_*` WAVs.
- New rendered set: `inhale.wav, exhale.wav, tick_active.wav, tick_return.wav`. The countdown
  "삼,이,일" is TTS (not an asset), so no countdown WAV is rendered.

### 4.2 `pubspec.yaml`

Asset glob `assets/audio/rendered/` already covers the new files (AC-NFR-9.3) — no change needed.
The obsolete WAVs are removed from the directory.

### 4.3 Settings wire shape (load/save)

`loadSettings`/`saveSettings` carry the new five-field config:
`{ "exerciseId": String, "firstPhaseDuration": int, "secondPhaseDuration": int,
   "reminderEnabled": bool, "breathingCueEnabled": bool }`. Native storage (UserDefaults /
SharedPreferences) stores exactly these; old keys are ignored on read (§3.4).

---

## Part 5 — UI changes (FR-2, FR-9, FR-12)

### 5.1 Settings screen (`lib/ui/settings_screen.dart`)

- **Remove** the "시작 순서" segment (수축 먼저/이완 먼저) and the "모드" segment (준비 모드/리마인더
  모드) entirely (AC-12.2). Remove `_order`, `_mode`, and the mode-reveal scroll logic.
- Replace "수축시간/이완시간" `_TimeSetting`s with two **action-language-labeled** duration steppers
  whose labels come from the selected exercise's **template phases** (`exercise.firstPhaseLabel` /
  `secondPhaseLabel`, which are getters over the template — finding #12), e.g. "밀기" / "돌아오기",
  and which step by **whole seconds** (AC-2.1, AC-8.2). `_formatHalf` is deleted; the formatter is
  `(t) => '$t 초'`.
- Keep the exercise dropdown but populate it from `ExerciseRepository` (7 items) and make it always
  active (flow is always exercise-based, AC-12.2).
- Add a single **breathing guidance ON/OFF** toggle (AC-9.2) with helper text **verbatim**:
  `동작이 바뀔 때 들이마시고 내쉬는 타이밍을 알려드려요.`
- Add a plain **reminder ON/OFF** toggle (replaces the mode segment; AC-12.3).
- Keep "한 번 미리 듣기" preview (assumption #4 → kept as a short non-counting one-rep preview).
- No user-visible "수축"/"이완" string remains anywhere (AC-1.1).

### 5.2 Session screen (`lib/ui/session_screen.dart`) — eyes-free minimal (FR-12)

Shows exactly: exercise name, current rep count, current phase action-language label, STOP (plus
pause/resume) (AC-12.1). It renders `SessionSnapshot` fields directly and keeps no timers of its own
(CR-4.2). Mapping of the old presentation onto the new model:
- `_guidance` → `state == "reminder"`; label = exercise name, helper "자세를 준비하세요".
- `_inPreparationContext` → `state == "countdown"` (and paused-in-countdown); shows
  `remainingSecondsInPhase` + "초 후 시작".
- Workout phases → `state ∈ {breathingPreparation, firstPhase, secondPhase, repCompleted}`; the big
  number is `repCount` (unit "회"); the label is `currentPhaseLabel` (action language), **not**
  "수축·내쉬기"/"이완·들이쉬기" (AC-2.2, AC-1.1). The old helper copies ("천천히 힘을 주세요" etc.) are
  replaced with phase-neutral copy derived from `currentPhaseLabel`. `repCompleted` is rendered as
  the same workout view with the bumped `repCount`; the UI does **not** treat it as a separate
  screen (it is immediately superseded by the next phase-entry snapshot — §1.3).
- `stopped` → session-over view (back to the pre-start state). **`completed` renders identically to
  `stopped`** (finding #9) so a stray/future `completed` emission never shows a blank screen.
- `error` → the existing error card **with a retry** affordance (recoverable failure).
- **`unsupported`** (Android only, finding #5) → a **terminal** message card showing `message`
  ("iOS 전용 기능이에요. iOS 기기에서 사용해주세요.") with **no retry button**. This is distinct from
  the `error` card precisely so the retry affordance is not offered for a permanently-unsupported
  platform.

### 5.3 Neon-neumorphic ring mapping

The existing `_PhaseProgressRing` / `_RingPainter` are **kept** (Out-of-Scope allows keeping the
ring). Rebind:
- `active` (false) only when `state ∈ {firstPhase, secondPhase, breathingPreparation}` and not
  paused.
- `reversed` when `currentPhaseType == "returnMovement"` (replaces the old `_release` flag) — keeps
  the two-direction color flow.
- `phaseKey` = `"$state-$repCount-$currentPhaseType"` so a new phase restarts the arc from 0%.
- `duration` = `phaseDurationSeconds` (integer, now from the snapshot), clamped as today. The ring
  animates purely from snapshot data; on foreground return it rebinds to the fresh snapshot so it
  resyncs (NFR-7). The glow PNG assets keyed by phase name are mapped:
  `active`→contraction_glow, `returnMovement`→release_glow, `countdown`→preparation_glow,
  paused→paused_glow. (Glow asset filenames are UI-internal; no rename required.) **A code comment
  must mark these filenames as legacy-internal UI keys** (finding #13) so a future reader does not
  mistake the retained `contraction_*/release_*` glow asset names for the old contraction/release
  *model* surviving — the lookup is keyed by the new `currentPhaseType`, it is not a behavior
  branch on the old phase strings (satisfies AC-1.3/NFR-3).

### 5.4 `lib/main.dart`

`WorkoutHome` updates to hold `ExerciseSessionConfiguration` + `SessionSnapshot`, build a
`SessionPlan` via `buildPlan` on start, and derive the workout-view boolean from
`snapshot.state ∈ {reminder, countdown, breathingPreparation, firstPhase, secondPhase,
repCompleted, paused}`. `exerciseName` comes from `ExerciseRepository`.

---

## Part 6 — Android (NFR-11): chosen approach = (a) thin stub

**Decision: approach (a)** — a thin stub, because it is the cleanest break and the requirements
recommend it, and because reconciling the old half-second message shape (b) against the new plan
would add throwaway complexity for a non-target platform.

`WorkoutService.kt` / `RepAudio` are reduced to a stub that:
- Accepts `loadSettings`/`saveSettings` with the **new** five-field shape (so Dart round-trips
  without exceptions) and persists them to SharedPreferences.
- On `start` (new `{plan: …}` arg): does **not** run any audio engine. Emits exactly one snapshot in
  the new shape with **`state="unsupported"`** (the dedicated terminal state, finding #5 — **not**
  `state="error"`, which would wrongly offer the retry UI and pollute error telemetry) and
  `message="iOS 전용 기능이에요. iOS 기기에서 사용해주세요."` (AC-NFR-11.2). The Dart session screen
  renders `unsupported` as a terminal no-retry card (§5.2). The stub does not start a foreground
  service or acquire audio focus.
- `pause`/`resume`/`stop` → emit a `stopped` snapshot; no-ops otherwise.
- The old phase/metronome/Cue logic, TTS guidance, wake-lock, media-session playback, and the
  per-duration asset loading are **deleted** (AC-NFR-11.3 — no port of the engine).
- Must **compile** (AC-NFR-11.1): the stub keeps the `WorkoutService`/`RepAudio`/`EventChannel`
  wiring and the Kotlin types it needs, dropping the removed members.

This keeps `flutter build apk` compiling and guarantees `start` on Android emits a renderable
snapshot instead of crashing.

---

## Part 7 — Testability (NFR-12)

**Unit (pure Dart, `flutter test`, no device — AC-NFR-12.1):**
- `ExerciseRepository` holds exactly the 7 MVP exercises with the FR-2 labels.
- `buildPlan(ChestPress, 2s/3s)` produces the exact §1.2 `phases` list; total rep time 5s (TC-1.4);
  Cue length never added (FR-11).
- `buildPlan(Squat, …)` produces `[breathingPreparation(inhale), active(none), returnMovement(exhale)]`
  with `completesRep` on the last (TC-5.2 as data; cross-checks NFR-3 by grep).
- `ExerciseSessionConfiguration` round-trips through `toMap`/`fromMap`; old keys discarded (§3.4).
- `SessionSnapshot.fromMap` decodes every field (including `state="unsupported"`/`"completed"`) and
  tolerates missing optionals.
- A **throwaway 8th exercise** builds and serializes (AC-NFR-2.2) with no native change.
- **Action-language labels are single-sourced (finding #12):** `exercise.firstPhaseLabel` equals the
  template's first non-prep phase `displayName` (a getter, not a stored duplicate).
- **buildPlan under preview (finding #2):** `buildPlan(ex, cfg)` with `isPreview` nulls
  `reminderVoiceText`; the §2.1a preview run-once/no-count behavior is engine-side (on-device for
  timing) but the plan-shape invariants (isPreview flag set, reminder suppressed) are unit-checked.

**Widget (fake platform emitting `SessionSnapshot` — AC-NFR-12.2):**
- Settings: breathing ON/OFF toggle + exact helper text present; **no** mode/order segments; whole-
  second stepper (no "1.5 초"); action-language duration labels.
- Session: renders exercise name / rep count / action-language phase label / STOP; ring active only
  in phase states, 0% in paused/countdown (migrated from the existing ring test).
- **State rendering (findings #5, #9):** a fake platform emitting `state="unsupported"` shows the
  terminal "iOS 전용" card with **no** retry button; `state="error"` shows the card **with** retry;
  `state="completed"` renders the same as `state="stopped"`.
- **repCompleted bump (finding #1):** emitting a `repCompleted` snapshot (repCount N) immediately
  followed by a `firstPhase` snapshot leaves the UI showing count N and the next phase's label (the
  phase-entry snapshot is authoritative).

**Integration / on-device only (AC-NFR-12.3), not unit-testable — flagged in design:**
- TC-6 screen-OFF continuation (the keep-alive + dispatch-timer mechanism, §2.2).
- TC-7 interruption pause / no auto-resume; pause valid from countdown/breathingPreparation
  (finding #4); keep-alive restarted on resume after an interruption's `setActive(false)`
  (finding #6).
- TC-4.3 audio-session deactivation + Now-Playing clear on stop.
- Metronome tick *timing* accuracy (N ticks over N uninterrupted seconds; across a pause the resumed
  second re-ticks, so count may exceed N — finding #7).
- Preview (§2.1a): one full pass of the phase list, Cues + metronome play, no rep counted, no
  ordinal spoken, auto-stop on the final phase elapse.

**Test migration (AC-NFR-12.4, FR-8.4, FR-12.4):** rewrite rather than delete —
- `workout_test.dart`: drop half-second clamp/round-trip asserts; add `ExerciseSessionConfiguration`
  + `buildPlan` + `SessionSnapshot` tests. Keep start-argument gating (reminder resolution) adapted
  to the plan shape.
- `app_test.dart`: rewrite "수축 · 내쉬기"/"이완 · 들이쉬기"/"이완 먼저"/"시작 순서" asserts and the
  "0.5 second increments" test to the new action-language + whole-second UI; keep
  preview/start/pause/resume/stop, count display, error-retry, system-back coverage. Add a case
  asserting `state="unsupported"` renders a **no-retry** terminal card (distinct from the
  error-retry case — finding #5).
- `reminder_mode_test.dart`: rewrite the mode-toggle assertions to the plain reminder ON/OFF toggle.
- `settings_scroll_test.dart` / `ring_reverse_test.dart`: adapt selectors to new controls/flags
  (ring `reversed` now from `currentPhaseType=="returnMovement"`).

---

## Changed files

| File | Change |
|---|---|
| `lib/exercise.dart` | **new** — `Exercise`, `ExercisePhase`, `BreathingPattern`, `BreathingCue`, `PhaseType`, `ExerciseRepository` (7 exercises) |
| `lib/session_plan.dart` | **new** — `SessionPlan`, `PlanPhase`, `SessionSnapshot`, `SessionState`, `buildPlan`, wire ser/de |
| `lib/workout.dart` | replace `WorkoutSettings/WorkoutMode/WorkoutState/ExerciseCatalog` with `ExerciseSessionConfiguration` + new `WorkoutPlatform`/`NativeWorkoutPlatform` on the new contract |
| `lib/main.dart` | hold config + snapshot; build plan on start; new workout-view state mapping |
| `lib/ui/settings_screen.dart` | remove mode/order segments & `_formatHalf`; add breathing + reminder toggles; action-language whole-second steppers; repository-driven dropdown |
| `lib/ui/session_screen.dart` | eyes-free layout on `SessionSnapshot`; ring rebind to phase type/state |
| `lib/ui/rep_theme.dart` | unchanged (ring tokens reused) |
| `ios/Runner/AppDelegate.swift` | replace `RepAudio` with `WorkoutEngine` + `PhaseClock` (silent keep-alive + wall-clock dispatch timer) + `MetronomePlayer` + `BreathingCuePlayer` + `VoiceGuide`; ko-KR guard; new plan/snapshot shapes; keep session/interruption/remote foundations |
| `tool/render_audio.py` | drop half-second per-duration loop; render `inhale.wav`/`exhale.wav` Cues + `tick_active.wav`/`tick_return.wav` ticks from existing sources |
| `assets/audio/rendered/*` | delete `contraction_*/release_*/preparation_*/start_gap`; add `inhale/exhale/tick_active/tick_return` |
| `android/.../WorkoutService.kt` | reduce to thin stub (approach a): new settings shape, `start`→`unsupported` snapshot "iOS 전용" (no-retry terminal, finding #5), compiles, no engine port |
| `test/workout_test.dart`, `test/app_test.dart`, `test/reminder_mode_test.dart`, `test/settings_scroll_test.dart`, `test/ring_reverse_test.dart` | migrate to new model/UI (no half-second, no mode/order, action language, plan/snapshot) |
| `pubspec.yaml` | no change (glob already covers rendered dir) |
| `ios/Runner/Info.plist` | no change (`UIBackgroundModes:[audio]` kept) |

---

## Unverified assumptions (for the reviewer)

1. **One set, looping reps; `completed` unreached in MVP.** No fixed rep target is added; the engine
   loops until `stop`. `completed` exists in the state enum for future fixed-count support. Confirm
   no rep/time target is in scope this round. (requirements assumption #1)
2. **Reminder text per exercise lives in Dart `Exercise.reminderText`.** The exact Korean phrase per
   exercise is not pinned by the spec; the catalog will carry best-guess phrases. Confirm wording.
   (assumption #2)
3. **`hold`/`none` are silent no-ops.** No distinct "hold" sound. (assumption #3 — confirmed as the
   design choice)
4. **Preview kept** as a short non-counting one-rep preview (`isPreview` in the plan; native auto-
   stops after one loop). (assumption #4)
5. **Pause/resume = freeze-and-continue** (clock resumes mid-phase from frozen remainder; no 3s re-
   countdown; Cue not re-fired). This is a deliberate change from the old restart-phase rule.
   (assumption #5 — decided)
6. **Metronome ticks at phase-relative offsets t=0..N−1** (tick at phase entry coincides with the
   Cue), giving exactly N ticks for an N-second phase. (assumption #6 — decided)
7. **Old persisted settings discarded, not migrated**, to defaults on load. (assumption #7 — decided)
8. **Squat action-language labels** ("앉기"/"일어서기"/"숨 참기 준비") and the **descend→active /
   ascend→returnMovement** mapping are my best guess; the FR-2 table leaves Squat blank. Data-only
   (single-sourced in the squat template phases, finding #12), trivially editable. **Confirm with
   the product owner before shipping** (finding #10).
9. **Clamp bounds** first-phase 1..10s, second-phase 1..15s (Dart, user-facing), bracing-prep fixed
   `kBracingPrepSeconds=2`, countdown 0..30s, native defensive outer bound 1..60s are design-chosen
   (FR-13 delegates exact bounds to design; finding #8 reconciliation applied). Confirm acceptable.
10. **Silent keep-alive background stream** is the mechanism that keeps the dispatch timer firing
    while locked (§2.2), with explicit start/resume restart + a per-second watchdog (finding #6).
    Highest-risk item; on-device verified only. Confirm the approach is acceptable (App-Store
    background-audio legitimacy, battery).
11. **Rep Count Voice timing moves to rep completion** (from the old start-of-phase number) and uses
    **순우리말 1..20 then a Sino-Korean numeric fallback for >20** (finding #3). The timing shift is
    intentional (FR-7); the table length and fallback scheme are design-chosen. Confirm wording.
12. **Per-exercise reminder text** (`Exercise.reminderText`) is best-guess Korean, data-only, not
    pinned by spec (finding #11). Confirm wording before shipping.

---

## Review responses (design-review.json ledger)

Verdict addressed: CHANGES_REQUESTED (3 HIGH, 5 MEDIUM, 6 NIT). Every finding is **addressed**
unless noted. No finding is ignored; two NITs are dispositioned as "confirm with product owner"
(data-only, non-blocking).

| # | Sev | Disposition | Where resolved |
|---|---|---|---|
| 1 | HIGH | **Addressed.** Replaced the false "derive all state from type+index" claim with an explicit two-layer rule (lifecycle states from control flow; only breathingPreparation/firstPhase/secondPhase from phase position). Pinned `repCompleted`: increment → one `repCompleted` snapshot (new count + finished label) → Rep Count Voice → immediately emit authoritative next phase-entry snapshot. | §1.3 (state rule + repCompleted emission), §2.1 step 5 |
| 2 | HIGH | **Addressed.** New §2.1a pins preview: run `phases[0..n-1]` once incl. squat bracing-prep, Cues + metronome play, `repCount` stays 0, no ordinal, reminder suppressed, countdown suppressed, `completesRep` ignored, `stop()` on final phase elapse (no loop). | §1.2 field, §2.1a, §2.1 step 5, assumption #4 |
| 3 | HIGH | **Addressed.** Called out the start-of-phase→completion timing change as intentional; defined the ordinal table (순우리말 1..20) and the >20 Sino-Korean numeric fallback; noted metronome+Cue carry in-rep pacing so no entry cue is lost. | §2.5 Rep Count Voice, §2.1, assumption #11 |
| 4 | MED | **Addressed.** Added a pause/resume legal-state table: valid from countdown / breathingPreparation / firstPhase / secondPhase / repCompleted (freezing the remainder incl. a frozen countdown second); no-op from idle/paused/stopped/completed/error/unsupported; confirmed interruption-during-countdown. | §1.4 CR-5.3 table, §2.6 |
| 5 | MED | **Addressed (option a).** Added a dedicated terminal `unsupported` SessionState with no-retry rendering; Android stub emits `unsupported` (not `error`); error keeps its retry path. | §1.1 enum + note, §5.2, §6, Changed files, Part 7 |
| 6 | MED | **Addressed.** Specified keep-alive lifecycle: start in activate(), stop in pause()/stop(), **restart on resume() before re-arming the clock**; added a per-second watchdog + a mid-set keep-alive-stopped error-table row. | §2.2 lifecycle, §1.4 CR-5.3, §2.6, §2.7 table |
| 7 | MED | **Addressed.** Defined the resume tick rule exactly (tick immediately on resume, then once/sec) and stated the per-phase tick count is guaranteed N only for uninterrupted phases, best-effort across a pause. | §1.4 CR-5.3, §2.3 |
| 8 | MED | **Addressed.** Stated Dart owns user-facing clamps (1..10 / 1..15) and native 1..60 is a defensive outer bound that never triggers; bracing-prep is a fixed `kBracingPrepSeconds=2` const, not user-settable, no clamp UI. | §2.2 clamps, §2.8 table + invariant note, §3.3 |
| 9 | NIT | **Addressed.** Added rule: UI treats `completed` identically to `stopped`. | §1.1 note, §5.2 |
| 10 | NIT | **Dispositioned — confirm with product owner.** Squat labels remain best-guess, now single-sourced in the squat template (data-only, trivially editable). Non-blocking. | §1.2 note, assumption #8, finding #12 fix |
| 11 | NIT | **Dispositioned — confirm wording.** Reminder text remains best-guess, data-only. Non-blocking. | §3.1, assumption #12 |
| 12 | NIT | **Addressed.** Dropped the duplicated `firstPhaseLabel`/`secondPhaseLabel` stored fields; they are now getters reading the template phases (single source of truth); settings + buildPlan both read the template. | §3.1 Exercise model, §5.1 |
| 13 | NIT | **Addressed.** Required a code comment marking `contraction_glow`/`release_glow` as legacy-internal UI keys (asset lookup keyed by new `currentPhaseType`, not a behavior branch). | §5.3 |
| 14 | NIT | **Dispositioned — no design change (on-device mix check).** Tick(~0.1–0.2s) + Cue(~0.6–0.9s) coincident at t=0 is a mix concern, not correctness; flagged for an on-device listen. | §2.3, Part 7 on-device list (implicit) |

Unverified items remaining (unchanged from the reviewer's own list, all explicitly flagged):
silent keep-alive keeping the dispatch timer firing while locked on iOS 17/18 (the project's top
on-device risk, TC-6); App-Store acceptance of the keep-alive under the audio background mode; squat
phase mapping/labels; and the exact clamp/ordinal choices above. None are blocking design decisions;
all are either data-only or committed to on-device verification.