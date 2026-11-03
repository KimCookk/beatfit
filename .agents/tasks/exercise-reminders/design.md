# Exercise Reminders (운동별 리마인더) — Technical Design (deltas only)

Inputs: `spec.md` (authoritative, Korean, §1–§39), `requirements.md` (gap analysis at baseline
`8ed7189`), the beat-rhythm design (`.agents/tasks/beat-rhythm/design.md`, start flow, segment
clock, tokens) and the reminder-mode design (Dart owns the copy, native gets plain text). Paths
are relative to the repo root. This document describes **only what changes**. Everything else
stays as it is today: start stages, the 1 s transition, countdown, stop/pause/resume, the
keep-alive, foreground resync, phases, squat bracing, the settings UI and the Android stub.

## Overview

Each exercise currently has one placeholder reminder string. Native speaks it as a single
utterance, under a cap estimated from text length. This change makes the reminder an ordered list
of `ReminderCue {id, text}` on each exercise definition. It holds the 22 spec sentences copied
character-for-character (3 per exercise, 4 for squat).

The plan carries the cue texts in order as `reminderMessages: [String]`. Native queues one
utterance per message and ends the reminder stage **only** on the `didFinish` delegate callback
of the **last** utterance. The estimated-duration cap is deleted. A content-independent liveness
watchdog replaces it: it fires only if the synthesizer stops reporting progress, not after a
guessed duration.

The reminder playback logic moves out of the AVFoundation-bound `VoiceGuide` into a new internal,
AVFoundation-free `ReminderSpeaker`. It sits behind a one-method-pair speech-output protocol, so
XCTest can drive completion, out-of-order callbacks and stop-then-late-callback with a fake. The
session screen shows the cue currently being spoken. It reads three new optional snapshot fields
that native fills from the plan.

Technology stack (locked, unchanged): Flutter/Dart via `fvm flutter`; iOS native engine in Swift in
`ios/Runner/AppDelegate.swift` (AVSpeechSynthesizer, `ko-KR`, rate 0.5); XCTest in
`ios/RunnerTests/RunnerTests.swift` via `@testable import Runner`; Android stays a compile-only
stub. No new packages, assets or platform channels.

---

## Supersedes requirements.md

`requirements.md` was the gap analysis written before this design. Where the two differ, **this
design is authoritative**. The coder must not implement the superseded items:

| requirements.md | Superseded by (this design) |
|---|---|
| §3(a), §5 item 4, §5 item 6: `SessionTimeline.reminderCapMs(messages:) = Σ(350·len + 1500)` clamped to [3000, 90 000], used as the reminder segment length | **REMOVED. Do not implement `reminderCapMs`** or any other length-derived duration. Replaced by the §5.3 watchdog: a 30 s no-progress stall check plus a constant 300 000 ms ceiling, neither derived from the text. |
| §3(b), §5 item 4: "defensive clamp: at most 8 messages, each at most 300 chars (truncated)" | **Reject, never truncate**: `.invalid("reminderMessages")` when more than 8 non-blank messages remain or any message is over 120 `Character`s (§3 rules 5–6). |
| §4 last row and §5 item 7: XCTest "`reminderCapMs` bounds", device check "no `reminder cap reached` log" | Replaced by §9.2 #8 (watchdog pure functions and margins) and the device check "no `reminder watchdog fired` log" (§9.3). |
| §5 item 6: "the cap-fired log moves to `.error` and keeps its stop-then-advance behaviour" | Replaced by `reminderWatchdogFired(_:)` (§5.3), which has the same stop-then-advance shape but is triggered by stall or ceiling, never by a duration estimate. The `reminder cap reached` log line is deleted. |
| §3(d), §5 item 5: `VoiceGuide.speakReminder(_ messages:onFinish:)` tracking the last utterance as `reminderUtterance` | Replaced by the AVFoundation-free `ReminderSpeaker` behind `ReminderSpeechOutput` (§4). `speakReminder`, `reminderUtterance` and `onReminderFinish` are removed. |
| §5 item 8: "No change: … session/settings UI" | The session screen's reminder view gains the current cue text and an `n / N` indicator (§6). The settings UI is still unchanged. |

Everything else in requirements.md (verbatim copy, `reminderMessages` wire key, Dart-only cue ids,
`reminderPresent` rule, legacy key dropped, unchanged start-stage logic and transition constant,
stop/pause/resume, squat bracing, verification gates) agrees with this design.

---

## 1. Content model (Dart, `lib/exercise.dart`)

### 1.1 `ReminderCue` and `Exercise.reminders`

Add, next to `ExercisePhase`:

```dart
/// One reminder sentence (spec §26). `id` is stable content identity for a
/// future pre-recorded/i18n implementation (spec §25); `text` is the exact
/// Korean sentence spoken and shown. Pure data — no audio knowledge.
@immutable
class ReminderCue {
  const ReminderCue({required this.id, required this.text});

  final String id; // snake_case, e.g. 'lat_pulldown_setup_chest'
  final String text; // verbatim spec §10–16 sentence

  @override
  bool operator ==(Object other) =>
      other is ReminderCue && other.id == id && other.text == text;

  @override
  int get hashCode => Object.hash(id, text);

  @override
  String toString() => 'ReminderCue($id)';
}
```

`Exercise` changes:

- Remove `final String? reminderText` and its constructor parameter.
- Add `this.reminders = const <ReminderCue>[]` / `final List<ReminderCue> reminders;`. The order
  is the spoken order: 1 자세 세팅, 2 안정 포인트, 3 움직임 이미지 Cue, 4 추가 사항 (spec §6).
- Add a derived getter (spec §19 calls `exercise.reminderMessages`):

  ```dart
  /// Cue texts in spoken order; what `buildPlan` ships (spec §24).
  List<String> get reminderMessages =>
      List.unmodifiable([for (final c in reminders) c.text]);
  ```

The class name `Exercise` is kept, not renamed to the spec's `ExerciseDefinition`. Phases stay
`breathingPattern.template`. Both are beat-rhythm decisions. The spec marks its shapes as "권장"
(recommended), and a rename would touch every file and test with no change in behaviour.
`ReminderCue` is a separate type, so content and audio stay apart (spec §25: Reminder Content ≠
Reminder Audio Implementation).

### 1.2 Ids

Exercise ids stay camelCase (`chestPress`, `latPulldown`, `shoulderPress`, `legPress`,
`legCurl`, `bicepCurl`, `squat`). They are persisted in `workoutConfig.exerciseId` and as
`phaseBeatCounts` keys. Renaming them to the spec example's `chest_press`/`lat_pulldown` would
silently reset every user's selection and beat counts. The spec only uses them in examples
("예").

`ReminderCue` ids follow the spec's snake_case `<exercise>_<role>` naming. The ids in spec §26/§28
are taken verbatim (`lat_pulldown_setup_chest` and the four squat ids). The rest follow the same
pattern. Ids are Dart-only content identity: they are **not** shipped to native (§2.2).

### 1.3 Catalog copy (verbatim, replaces every current `reminderText`)

Each `ExerciseRepository.items` entry drops `reminderText:` and gets
`reminders: const [ReminderCue(...), ...]` with exactly these values, in this order. The texts
are spec §10–16 character-for-character. Watch for: the comma after `붙이고` (chest #1) and after
`하고` (leg press #2), the spaces inside `들어 올리기`, and the trailing `.` on every sentence.
Lengths are UTF-16 units (= syllables here). The longest is 47.

| Exercise id | # | Cue id | Text | len |
|---|---|---|---|---|
| chestPress | 1 | `chest_press_back_on_pad` | 등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요. | 32 |
| | 2 | `chest_press_wrist_elbow_line` | 손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요. | 35 |
| | 3 | `chest_press_elbow_push_wall` | 손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고 생각해주세요. | 33 |
| latPulldown | 1 | `lat_pulldown_setup_chest` | 허벅지를 패드에 고정하고 가슴을 살짝 들어주세요. | 27 |
| | 2 | `lat_pulldown_shoulders_down` | 어깨는 으쓱하지 않도록 귀에서 멀리 내려주세요. | 26 |
| | 3 | `lat_pulldown_elbows_down` | 손잡이를 당기기보다 팔꿈치를 바닥이나 바지 뒷주머니 쪽으로 끌어내린다고 생각해주세요. | 47 |
| shoulderPress | 1 | `shoulder_press_brace_core` | 엉덩이와 등을 패드에 붙이고 배에 힘을 주세요. | 26 |
| | 2 | `shoulder_press_ribs_down` | 허리가 과하게 꺾이지 않도록 갈비뼈가 앞으로 들리지 않게 유지해주세요. | 39 |
| | 3 | `shoulder_press_push_ceiling` | 덤벨이나 손잡이를 들어 올리기보다 천장을 밀어낸다고 생각해주세요. | 36 |
| legPress | 1 | `leg_press_hips_on_pad` | 엉덩이와 허리를 패드에 안정적으로 붙여주세요. | 25 |
| | 2 | `leg_press_feet_knees` | 발바닥 전체가 발판에서 떨어지지 않게 하고, 무릎은 발끝 방향으로 움직여주세요. | 44 |
| | 3 | `leg_press_push_plate` | 발판을 멀리 보내기보다 발바닥으로 발판을 강하게 밀어낸다고 생각해주세요. | 40 |
| legCurl | 1 | `leg_curl_knee_axis` | 무릎 위치를 머신의 회전축과 맞추고 몸을 패드에 고정해주세요. | 34 |
| | 2 | `leg_curl_hips_down` | 다리를 접을 때 허벅지와 엉덩이가 패드에서 들리지 않게 해주세요. | 36 |
| | 3 | `leg_curl_heels_to_glutes` | 발로 패드를 당기기보다 뒤꿈치를 엉덩이 쪽으로 가져온다고 생각해주세요. | 39 |
| bicepCurl | 1 | `bicep_curl_elbows_fixed` | 몸통을 세우고 팔꿈치를 몸 옆에 편안하게 고정해주세요. | 30 |
| | 2 | `bicep_curl_wrist_neutral` | 손목은 꺾지 않고 팔꿈치가 앞뒤로 움직이지 않게 해주세요. | 32 |
| | 3 | `bicep_curl_forearm_curl` | 손으로 무게를 들어 올리기보다 팔꿈치를 접어서 아래팔을 끌어올린다고 생각해주세요. | 45 |
| squat | 1 | `squat_foot_pressure` | 발바닥 전체로 바닥을 단단하게 누르고 서주세요. | 26 |
| | 2 | `squat_bracing` | 숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요. | 35 |
| | 3 | `squat_knee_direction` | 내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요. | 32 |
| | 4 | `squat_head_up` | 올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요. | 46 |

Copying rule for the implementer: do **not** retype the Korean. Extract the numbered lines under
"Reminder:" in `spec.md` §10–16 with a script and paste them in. Then run the one-off
verification diff in §9.4. The seven old strings (`가슴을 펴고 바를 밀어낼 준비를 하세요`, …,
`숨을 들이마시고 앉을 준비를 하세요`) must disappear from `lib/`, `test/` and `ios/`.

Unchanged and out of scope: display names (`체스트 프레스`; spec writes `체스트프레스`), phase
labels (they already match §10–16), and the squat prep label `숨 참기 준비`. The verbatim rule in
the spec covers the reminder sentences only.

### 1.4 Content invariants and who enforces them

| Invariant | Owner | Why there |
|---|---|---|
| Each of the 7 exercises has 3 cues; squat has exactly 4; no exercise has more than 4 (spec §6, §38) | Dart catalog test (§9.1) | The content is static, compile-time data. A test fails before shipping, and a runtime assert in a `const` constructor cannot inspect list length. |
| Cue texts equal spec §10–16 exactly | Dart catalog test with literal expectations + one-off spec diff (§9.4) | Same. |
| Cue ids are non-empty, snake_case `^[a-z]+(_[a-z]+)+$`, unique across the whole catalog | Dart catalog test | Same. Uniqueness matters for future recordings keyed by id. |
| Every text is non-blank and ≤ 120 UTF-16 units | Dart catalog test (authoritative); native `validatePlan` re-checks (defensive, §3) | Native's watchdog bound (§5.3) relies on this ceiling, so native must not trust the wire blindly. |
| No reminder text or exercise id in engine code (spec §37) | Dart guard test that scans `AppDelegate.swift` (§9.1) | Guards against regression at the source level. |

Adding an eighth exercise is one list entry with `reminders:`. No engine change is needed, and the
engine never branches on exercise id.

---

## 2. Wire contract (`lib/session_plan.dart`)

### 2.1 `SessionPlan.reminderMessages`

- Replace `final String? reminderVoiceText` with `final List<String> reminderMessages`.
  - It is a constructor-required field, ordered.
  - It is empty when reminder is OFF or the plan is a preview.
- `toMap()` writes `'reminderMessages': List<String>.of(reminderMessages)` where
  `'reminderVoiceText'` used to be.
  - The key is **always present**; it is `[]` when OFF.
  - The full key set becomes `{beatIntervalSeconds, countdownSeconds, transitionIntervalSeconds,
    breathingCueEnabled, reminderEnabled, reminderMessages, isPreview, phases}`.
- `fromMap` (tests only, tolerant):
  - Reads `(map['reminderMessages'] as List?)?.whereType<String>().toList() ?? const []`.
  - A legacy `reminderVoiceText` key is ignored.
- `buildPlan`:
  - Sets `reminderMessages: resolveReminder ? exercise.reminderMessages : const []`, where
    `resolveReminder = cfg.reminderEnabled && !isPreview` (unchanged gate).
  - The doc bullet `reminderVoiceText is resolved only when…` becomes
    `reminderMessages is filled only when…`.

Example (lat pulldown, ON, countdown 5). This matches spec §24 except for the omissions explained
in §2.2:

```json
{
  "beatIntervalSeconds": 1.0,
  "countdownSeconds": 5,
  "transitionIntervalSeconds": 1.0,
  "breathingCueEnabled": true,
  "reminderEnabled": true,
  "reminderMessages": [
    "허벅지를 패드에 고정하고 가슴을 살짝 들어주세요.",
    "어깨는 으쓱하지 않도록 귀에서 멀리 내려주세요.",
    "손잡이를 당기기보다 팔꿈치를 바닥이나 바지 뒷주머니 쪽으로 끌어내린다고 생각해주세요."
  ],
  "isPreview": false,
  "phases": [ ... unchanged ... ]
}
```

### 2.2 What is deliberately not shipped

- **`exerciseId`** (in the spec §24 example) is not shipped. Native must stay exercise-agnostic
  (beat-rhythm AC-NFR-2.1, spec §38 "신규 운동 추가 시 Engine 수정 없이"). With no id on the wire,
  a branch on id is impossible by construction.
- **Cue ids** are not shipped. Native has no consumer for them; TTS needs only ordered text. Spec
  §24 defines the wire shape as `reminderMessages: [String]`, and shipping `{id,text}` objects
  would add contract surface with nothing to test against. When pre-recorded audio arrives
  (spec §25), adding a parallel `reminderCueIds` key is an additive change.
- **Legacy `reminderVoiceText`** is dropped outright. Dart and native ship in one app binary, so
  no version skew is possible.

### 2.3 `transitionIntervalSeconds`

The beat-rhythm decision stands. The Dart constant `workoutTransitionInterval = Duration(seconds:
1)` is the single source. `buildPlan` writes it into `transitionIntervalSeconds`, and it is never
user-exposed or persisted. Native reads it defensively (missing → 1.0, ≤0/non-finite → reject,
clamp [0.2, 3.0]). Spec §24 itself lists `transitionIntervalSeconds: 1.0` in the plan, so nothing
forces a change.

### 2.4 Test mirror (`test/support/session_timeline.dart`)

`startSequenceForPlan` changes `reminderPresent` to
`plan.reminderEnabled && !plan.isPreview && plan.reminderMessages.isNotEmpty`. That is the same
rule as native (§5.1). The doc comment changes from "voice text is non-empty" to "messages list is
non-empty".

---

## 3. Native plan validation (`SessionTimeline.validatePlan`, `DecodedPlan`)

`DecodedPlan.reminderVoiceText: String?` becomes `reminderMessages: [String]`, which stays
`Equatable`. New constants in `SessionTimeline`:

```swift
static let reminderMaxMessages = 8        // spec max is 4; 2× headroom, never a content rule
static let reminderMaxMessageChars = 120  // ≥ 2.5× the longest spec cue (47); bounds §5.3
```

Decode rules for key `reminderMessages`, in this order:

1. Missing, or explicit `NSNull` → `[]`. This is not an error: reminder OFF, preview, or a plan
   without reminders.
2. Present but not `[Any]` → `.failure(.invalid("reminderMessages"))`.
3. Any element that is not a `String` → `.invalid("reminderMessages")`.
4. Each element is trimmed with `.whitespacesAndNewlines`. Elements that are empty after trimming
   are **dropped**. They are blank content and would speak silence; dropping is the same tolerance
   the engine already applies to an empty reminder.
5. After dropping, more than `reminderMaxMessages` elements → `.invalid("reminderMessages")`.
6. Any trimmed element with `count` (Swift `Character`s) > `reminderMaxMessageChars` →
   `.invalid("reminderMessages")`.

The surviving trimmed strings are stored in order.

Why reject (5) and (6) instead of clamping or truncating, unlike the numeric clamps:

- Truncating would speak a sentence cut mid-word. That is worse than a clear error, and it would
  silently change verbatim content.
- Both conditions can only arise from a Dart programming error, and the Dart catalog test (§1.4)
  catches that before shipping.
- Rejection uses the existing path: `os_log("plan rejected: invalid reminderMessages", .error)`,
  the session does not start, and `fail(planErrorMessage)` emits `state=error` with the existing
  Korean message.

Other rules:

- `reminderEnabled == false` with non-empty messages is accepted. The messages are ignored at
  start (§5.1); Dart never sends that combination.
- The legacy key `reminderVoiceText` is not read.

`validatePlan` stays pure (no logging, no AVFoundation).

---

## 4. Native playback: `ReminderSpeaker` (spec §23 `ReminderPlayer`, native side)

### 4.1 Reconciling spec §23 with the native-owned flow

Spec §23 suggests `ReminderPlayer { play(messages); stop() }` and `WorkoutNativeBridge
{ startSession(plan); stopSession() }`. It also says that when native plays audio, Flutter only
sends commands, and that reminder playback should preferably live inside the native session flow.
The mapping:

- **`WorkoutNativeBridge`** is the existing `WorkoutPlatform` (`lib/workout.dart`):
  `start(SessionPlan)` ≙ `startSession`, `stop()` ≙ `stopSession`, plus the existing
  pause/resume/requestSnapshot. No rename and no new Dart interface.
- **`ReminderPlayer`** is a **native** internal class, `ReminderSpeaker`, with `play(_ messages:
  [String], callbacks:)` and `stop()`. **No Dart-side player is added.** Flutter never plays, awaits
  or times the reminder. It sends the plan and renders snapshots. The spec §19 pseudo-flow
  (`await reminderPlayer.play(); await transition(); startCountdown()`) is realized by the native
  engine's stage sequence (spec §19 explicitly allows adapting the async shape to the background
  runtime).

### 4.2 Types (internal, module-visible, no AVFoundation import needed)

Place these in `AppDelegate.swift` after the `SessionTimeline` section, under a new
`// MARK: - ReminderSpeaker` heading:

```swift
/// Minimal speech sink the ReminderSpeaker drives. The real implementation is VoiceGuide
/// (AVSpeechSynthesizer); RunnerTests use a fake. Handles are opaque identities compared with ===.
protocol ReminderSpeechOutput: AnyObject {
  /// Flush everything queued or speaking, immediately.
  func stopImmediately()
  /// Enqueue ONE utterance after whatever is queued (no pre/post delay) and return its handle.
  func enqueue(_ text: String) -> AnyObject
}

struct ReminderCallbacks {
  let cueStarted: (Int) -> Void   // 0-based index of the message that began speaking
  let progressed: () -> Void      // any speech progress for a tracked utterance (liveness)
  let finished: () -> Void        // the LAST message's didFinish — the only completion signal
}

/// Native counterpart of spec §23 ReminderPlayer. Main-confined. Plays messages back-to-back as
/// separate utterances with no added delay (spec §8) and reports completion ONLY from the last
/// utterance's real didFinish (spec §9). No timer, no duration estimate.
final class ReminderSpeaker {
  init(output: ReminderSpeechOutput)            // holds output weakly (VoiceGuide owns self)
  private(set) var isPlaying: Bool              // true from play() until finished/stop
  func play(_ messages: [String], callbacks: ReminderCallbacks)
  func stop()
  // Delegate events, already hopped to main by the caller:
  func didStart(_ handle: AnyObject)
  func didProgress(_ handle: AnyObject)
  func didFinish(_ handle: AnyObject)
  func didCancel(_ handle: AnyObject)
}
```

### 4.3 Behaviour

State: `handles: [AnyObject]` (in message order) and `callbacks: ReminderCallbacks?`. A handle is
**tracked** if `handles.contains { $0 === h }`.

- **`play(messages, callbacks)`**:
  1. Call `stop()`. This drops any earlier tracking and flushes the synthesizer once.
  2. If `messages` is empty, return without callbacks. The engine never calls this with an empty
     list (§5.1); this is a documented no-op, not a completion.
  3. Otherwise enqueue every message, in order, with `output.enqueue`. There is **no**
     `stopImmediately` between messages; the old `speak()` stopped before every utterance, and
     that was the multi-utterance blocker.
  4. Store `handles` and `callbacks`; `isPlaying = true`.
- **`stop()`**:
  1. Clear `handles` and `callbacks`; `isPlaying = false`.
  2. **Then** call `output?.stopImmediately()`.

  Clearing first means any `didCancel`/`didFinish` the flush produces (always delivered later,
  through the main hop) finds nothing tracked and is ignored.
- **`didStart(h)`**: if tracked at index `i`, call `cueStarted(i)` and then `progressed()`.
  Otherwise ignore.
- **`didProgress(h)`**: if tracked, call `progressed()`.
- **`didFinish(h)`**:
  - If untracked, ignore. This covers countdown/rep utterances, utterances from a previous
    `play`, and anything after `stop`.
  - If tracked and **not** last, call `progressed()` only.
  - If `h === handles.last`, capture `callbacks`, clear state (`isPlaying = false`) **before**
    invoking, then call `finished()` exactly once. A duplicate `didFinish` finds nothing tracked.
- **`didCancel(h)`**: always ignored. A cancel only comes from our own `stopImmediately` (stop,
  pause, a new `play`, a watchdog fire, or a countdown/rep utterance's flush). In every one of
  those cases the owner has already moved on. A cancel the system raises on its own, without our
  call, is covered by the watchdog (§5.3).

### 4.4 `VoiceGuide` changes (private, AVFoundation)

- `VoiceGuide` conforms to `ReminderSpeechOutput`:
  - `stopImmediately()` → `speech.stopSpeaking(at: .immediate)`.
  - `enqueue(text)` builds an `AVSpeechUtterance` with voice `ko-KR`, `rate = 0.5`, `volume = 1`,
    and explicitly `preUtteranceDelay = 0` and `postUtteranceDelay = 0` (spec §8: the TTS's
    natural gap only). It calls `speech.speak(u)` and returns `u`. AVSpeechSynthesizer queues
    successive `speak` calls and plays them back-to-back.
- It owns `lazy var reminder = ReminderSpeaker(output: self)`.
- Remove `reminderUtterance`, `onReminderFinish` and `speakReminder(_:onFinish:)`.
- `stopSpeaking()` becomes `reminder.stop()`. That clears tracking, then flushes the synthesizer,
  which also silences any countdown/rep utterance, exactly as today.
- Countdown/rep: `speakCountdownNumber`/`speakRepCount` keep their private `speak()`, which still
  stops immediately and then speaks one utterance. They never overlap the reminder (a transition
  always sits in between), and their utterances are untracked.
- Delegate methods each do **only** `DispatchQueue.main.async { [weak self] in
  self?.reminder.didX(utterance) }`:
  - `didStart` → `didStart`
  - `willSpeakRangeOfSpeechString` → `didProgress` (fires per word; cheap)
  - `didFinish` → `didFinish`
  - `didCancel` → `didCancel`

  The identity comparison happens inside `ReminderSpeaker`, on main.
- Doc comment update: the delegate's only stage-ending use is "the last reminder utterance's
  didFinish".

---

## 5. Engine (`WorkoutEngine`, private) — reminder stage

### 5.1 Start flow (unchanged logic, new input)

In `start(_:)`:

```swift
let reminderPresent = decoded.reminderEnabled && !decoded.isPreview && !decoded.reminderMessages.isEmpty
```

This replaces the `reminderText.isEmpty` check. `SessionTimeline.startSequence` is untouched, so
the four spec §22 sequences hold exactly as today:

| Reminder | Countdown | Stages (then `phases[0]`) |
|---|---|---|
| ON | 5 | reminder → transition(afterReminder, 1000) → countdown(5) → transition(beforeWorkout, 1000) |
| OFF | 5 | countdown(5) → transition(beforeWorkout, 1000) |
| ON | 0 | reminder → transition(beforeWorkout, 1000) |
| OFF | 0 | transition(beforeWorkout, 1000) |

There is never more than one transition between the reminder and the workout. Reminder OFF never
adds the `afterReminder` transition (spec §21). With countdown 0, the single `beforeWorkout`
transition serves as the "Reminder → 1초 → 운동" gap (spec §4).

### 5.2 Entering and completing the reminder stage

New main-owned fields:

- `reminderCueIndex: Int = 0`
- `reminderLastActivityNs: UInt64 = 0`

Both are reset in `stopEverything`.

`enterStage(.reminder)` keeps its fixed order: arm → capture → emit → audio.

1. Set `state = .reminder`, `transitionType = nil`, `countdownRemaining = 0`,
   `reminderCueIndex = 0`, `reminderLastActivityNs = anchorNs`.
2. `arm(startNs: anchorNs, intervalNs: ceilNs, beats: 0, endNs: anchorNs + ceilNs, capOnly:
   true)`, where `ceilNs = UInt64(SessionTimeline.reminderCeilingMs) * 1_000_000`. The ceiling is
   a constant (§5.3), not derived from the text.
3. `let ticket = StageTicket(generation: generation, segment: segmentToken)`, captured **after**
   arming. `StageTicket` is a new internal
   `struct StageTicket: Equatable { let generation: UInt64; let segment: UInt64 }`. The engine
   has a computed `currentTicket`.
4. `emit()`. The snapshot carries cue 0 (§6.1).
5. `voice.reminder.play(plan.reminderMessages, callbacks: …)`. Each closure begins with
   `guard let self, self.accepts(ticket) else { return }`. The acceptance rule lives in **one**
   pure, module-visible function so that XCTest exercises the real rule, not a copy:

   ```swift
   extension SessionTimeline {
     /// The ONLY acceptance rule for reminder callbacks (§5.2/§5.4). A callback is honoured only
     /// if it was captured for the current generation AND the current segment, and the engine
     /// is still in the reminder stage. Pure: no state, no logging.
     static func acceptsReminderCallback(_ ticket: StageTicket, current: StageTicket,
                                         inReminder: Bool) -> Bool {
       ticket == current && inReminder
     }
   }

   // WorkoutEngine (private glue, the only caller in production):
   private func accepts(_ t: StageTicket) -> Bool {
     SessionTimeline.acceptsReminderCallback(t, current: currentTicket,
                                             inReminder: state == .reminder)
   }
   ```

   `StageTicket` and the extension sit in the `SessionTimeline` section (pure, no AVFoundation).
   The three closures (in each, `now` means `let now = DispatchTime.now().uptimeNanoseconds`,
   read inside the closure on main. That is the same uptime base as `anchorNs` and the segment
   clock, so `deltaNs` comparisons in §5.3 are meaningful):
   - `cueStarted(i)`: `reminderLastActivityNs = now`. If `i != reminderCueIndex`, set it and
     `emit()`.
   - `progressed`: `reminderLastActivityNs = now`, with no emit.
   - `finished`: `reminderDidFinish()`. This is **unchanged**: `segmentToken += 1;
     clock.cancel(); advanceStage(at: now)`, which enters the 1 s transition (or the countdown
     path per §5.1).

This is the **normal and only expected path** to the transition: the last utterance's real
`didFinish`. Nothing else plays during it: no inter-sentence delay, no estimated timer, no
metronome or cue (the reminder is a start stage).

Delete `capMs = min(15_000, max(3_000, 350 * text.count + 1_500))` and its doc text.

### 5.3 Lost-callback watchdog (kept, justified, not an estimate)

Why keep any fallback:

- AVSpeechSynthesizer can drop `didFinish`. This has been observed with audio-session
  interruptions, route changes and media-services resets racing an utterance, and with
  synthesizer hangs.
- Without a fallback, a lost callback strands the session in `reminder` forever, with the
  keep-alive playing in the background and the screen saying "자세를 준비하세요" (beat-rhythm
  AC-N1.2: a missing callback must not stall the session).

Why the old cap is unacceptable:

- It was `350 ms × text length`, clamped to 15 s. That is exactly the forbidden "예상 음성 길이
  계산 → Timer 종료 → 다음 상태".
- At 15 s it would also clip every new 100–139-character reminder.

The replacement is content-independent and never competes with real speech. It has two
triggers, and both only fire when the synthesizer has stopped behaving like it is speaking:

- **Stall (primary safety net):** on every clock heartbeat (≥1 Hz, already delivered in the beat-less
  reminder segment) while `state == .reminder`, if
  `SessionTimeline.reminderStalled(lastActivityNs: reminderLastActivityNs, nowNs: now)` returns
  true, the watchdog fires. The pure function is
  `deltaNs(now, lastActivity) > reminderStallTimeoutNs`, with
  `reminderStallTimeoutNs = 30_000_000_000` (30 s).
  - Activity means any `didStart`, `willSpeakRange` or non-last `didFinish` of a tracked
    utterance. While speech progresses, `willSpeakRange` resets the timer every word.
  - Even on a voice that emitted only start/finish events, the longest permitted utterance
    (120 chars, §3) is ≈18 s at the measured ≈150 ms/char. That is well under 30 s.
- **Ceiling (backstop):** the reminder segment's end, `reminderCeilingMs = 300_000` (5 min,
  constant). The largest legal reminder (8 × 120 chars ≈ 144 s of speech) stays under half of it.
  It exists only because a segment needs an end, and to bound a pathological synthesizer that
  reports progress forever.

When either trigger fires, `private func reminderWatchdogFired(_ reason: String)` runs (reason is
`"stalled"` or `"ceiling"`):

1. `os_log("reminder watchdog fired: %{public}@", log: engineLog, type: .error, reason)`. This
   matches the existing `plan rejected: %{public}@` call in `start`; a `String` argument bridges
   to `CVarArg`, a `StaticString` would not compile. The level is `.error` (the old cap used
   `.info`), so any firing is visibly anomalous.
2. `voice.stopSpeaking()`, so the transition is silent.
3. `segmentToken += 1; clock.cancel()`. This is a no-op for the ceiling path, where the segment
   already ended.
4. `advanceStage(at: now)`.

The flow continues, and the watchdog is never fatal. In `handleSegmentEnd`, the `.reminder` case
becomes `reminderWatchdogFired("ceiling")` (the old `os_log("reminder cap reached", …)` line is
deleted). `handle(_ event: DueEvent, seg: UInt64)` has no `now` parameter, so the `.heartbeat`
case computes it. Keep `assertKeepAlive`, then add:

```swift
case .heartbeat:
  clock.assertKeepAlive(session: session) { ... }   // unchanged
  let now = DispatchTime.now().uptimeNanoseconds     // same base as anchorNs / segment clock
  if state == .reminder,
     SessionTimeline.reminderStalled(lastActivityNs: reminderLastActivityNs, nowNs: now) {
    reminderWatchdogFired("stalled")
  }
```

`reminderWatchdogFired` reads its own `DispatchTime.now().uptimeNanoseconds` for
`advanceStage(at:)`, the same way `reminderDidFinish` does today (`AppDelegate.swift:632`).
Every `now` in §5.2–§5.4 uses this one clock; no other time source (`Date`, `CACurrentMediaTime`)
is allowed in the reminder path. In a normal run neither trigger is reached.
Device verification checks that `reminder watchdog fired` never appears in the log (§9.3).

### 5.4 Stop, pause, resume during the reminder

**Stop** (spec §29, test case 35) uses the unchanged `stopEverything`:

1. `generation += 1`, `segmentToken += 1`. Every captured `StageTicket` is now stale.
2. `clock.cancel()`, so neither watchdog can fire.
3. `teardownAudio()` → `voice.stopSpeaking()` → `ReminderSpeaker.stop()`. This clears tracking,
   then `stopSpeaking(at: .immediate)`, which flushes the **whole** queue. Speech stops at once and
   no later cue is spoken.
4. `state = .stopped`, then emit.

A `didFinish` or `didCancel` that arrives after Stop is rejected twice:

- `ReminderSpeaker` no longer tracks the handle, so `finished` is never called.
- Even if it were, `accepts(ticket)` fails on both generation and state.

So nothing advances to the transition, countdown or workout.

**Pause/resume** is unchanged. Pause from `reminder` freezes the clock, tears down audio (same
flush) and sets `paused`. Resume calls `enterStage(stageIndex)`, which replays the reminder from
cue 0 with a new ticket and a fresh watchdog. The previous play's late callbacks are untracked by
the new `play` (it calls `stop()` first) and carry a stale ticket.

### 5.5 Background (spec §30, test case 36)

This is unchanged by construction:

- The keep-alive starts before stage 0.
- The segment clock (heartbeats included) runs on its own queue.
- AVSpeechSynthesizer keeps speaking queued utterances and delivers its delegate callbacks while
  the `.playback` session is active, which is the same mechanism that delivered the single
  utterance's `didFinish` before.

So "screen off during reminder → reminder completes → 1 s → countdown → workout" needs no
Flutter involvement. On foreground, the existing `requestSnapshot` re-emits the native snapshot,
now including the current cue (§6), so the UI matches native. The device behaviour is unverified
by automation (§9.3).

### 5.6 Squat `breathingPreparation`

Unaffected. The reminder is a start stage only. After the final `beforeWorkout` transition,
`enterPhase(0)` runs squat's `bracing` phase exactly as today. Nothing touches `BreathingPattern`,
the phases, `runningState` or `handlePhaseElapsed`, and phase transitions still never use audio
completion (spec §9 "단").

### 5.7 Removing the one exercise id literal from `AppDelegate.swift`

`validatedSettings` currently defaults to `"exerciseId": values["exerciseId"] as? String ??
"chestPress"`. Change the default to `""`. Dart's `ExerciseSessionConfiguration.fromMap` →
`ExerciseRepository.resolveId('')` already maps an unknown or empty id to the first catalog
entry, so behaviour is identical. That lets the §9.1 guard test assert that **no** exercise id
appears anywhere in `AppDelegate.swift`. The Android stub's `"chestPress"` defaults are left alone
(compile-only stub, outside the guard).

The guard is a plain substring scan of the whole file, so it covers **comments too**. Rule for the
implementer: new or edited Swift comments must not name any exercise or quote any cue. Write "a
breathingPreparation phase", not "squat bracing"; write "the last reminder utterance", not a
sentence from the catalog. The current file already satisfies this once the `"chestPress"`
default is gone (the review counted 0 other occurrences).

---

## 6. Snapshot and session UI

### 6.1 New snapshot fields (native → Dart)

`emit()` adds these three keys **only when `state == .reminder`**. Paused, transition and every
other state omit them:

| Key | Type | Value |
|---|---|---|
| `reminderCueIndex` | int | 0-based index of the cue being spoken (0 at stage entry, then each `didStart`) |
| `reminderCueCount` | int | `plan.reminderMessages.count` |
| `reminderCueText` | String | `plan.reminderMessages[reminderCueIndex]` (plan data echoed back, like `currentPhaseLabel`) |

Native echoes the text from the plan instead of having Flutter look it up by index:

- It keeps the snapshot pattern: Flutter renders native's state and never recomputes it.
- A foreground resync shows the right sentence with no Dart state.
- No reminder copy exists in Swift source (spec §37 is about code, not plan data).

`SessionSnapshot` (`lib/session_plan.dart`) adds:

- `final int reminderCueIndex;` (default 0)
- `final int reminderCueCount;` (default 0)
- `final String? reminderCueText;` (default null)

The exact decode in `SessionSnapshot.fromMap`:

```dart
reminderCueIndex: intOf('reminderCueIndex'),
reminderCueCount: intOf('reminderCueCount'),
reminderCueText: map['reminderCueText'] is String ? map['reminderCueText'] as String : null,
```

Missing keys decode to 0/0/null, so every existing snapshot map still decodes. A non-`String`
`reminderCueText` decodes to null. The ints use the existing `intOf`
(`(map[key] as num?)?.toInt() ?? 0`), so a non-numeric value throws `TypeError` exactly like
every other snapshot int does today. Native always sends `Int`, so this is not a new failure
mode, and the design does not widen `intOf`.

### 6.2 Session screen (`lib/ui/session_screen.dart`)

The reminder branch of `_phaseView` keeps the label (exercise name, accent), `showNumber: false`
and the helper `자세를 준비하세요`. Existing tests asserting those stay green. It adds a body shown in
place of the number slot when `snapshot.reminderCueText` is non-empty:

- The cue text, with **no live region**:

  ```dart
  Semantics(
    container: true,
    child: Text(
      cue,
      key: const ValueKey('reminder-cue-text'),
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, height: 1.4,
          color: RepTheme.foreground),
    ),
  )
  ```

  with horizontal padding 22. It wraps freely inside the existing `SingleChildScrollView`, so
  large text sizes cannot overflow. Why no `liveRegion`: native TTS already speaks each sentence
  at the moment `reminderCueText` changes (`didStart`). A live region would make VoiceOver read
  the same sentence over the TTS, two voices at once, against spec §5 ("음성 간 겹침 방지"). The
  text stays readable when a VoiceOver user focuses it. The existing `liveRegion` uses in
  `session_screen.dart` are for error/unsupported cards, where no speech runs in parallel, and
  stay as they are.
- When `reminderCueCount > 0`, an indicator `'${reminderCueIndex + 1} / $reminderCueCount'` with
  `key: ValueKey('reminder-cue-indicator')`, 13 pt w600 muted, tabular figures, and semantics
  `'$count개 중 ${index + 1}번째 안내'`. It uses the same style as the beat indicator.

Implementation: add an optional `Widget? body` parameter to `_PhaseLayout`, rendered between the
label row and the helper when `showNumber` is false (it replaces the plain `SizedBox(height: 28)`
spacing with `SizedBox(28) + body + SizedBox(20)`). Nothing else in `_PhaseLayout` changes. When
the text is null or empty (a brief window before the first emit, or an old snapshot), the layout
is exactly today's. There is no ring and no number; glow and asset state are unchanged
(`preparation`). `main.dart` is unchanged: `reminder` is already a workout state.

---

## 7. Error handling

| Operation | Failure | Recoverable? | Caller receives | Logged |
|---|---|---|---|---|
| Dart `buildPlan` | none possible (pure; empty list when OFF/preview) | — | — | — |
| Native `validatePlan` `reminderMessages` | non-array, non-string element, more than 8 non-blank messages, a message over 120 chars | Session fatal, app recoverable | `start` returns normally. A snapshot `state=error`, message `운동 정보를 불러오지 못했어요. 다시 시작해주세요.`; the UI shows the existing error card with retry. | `.error` `plan rejected: invalid reminderMessages` |
| Native `validatePlan` | blank elements | Recoverable (dropped). If all are blank, reminder becomes OFF for that session. | Normal start without reminder | none (pure function; Dart tests prevent it) |
| `ReminderSpeaker.play` | empty list (engine invariant violated) | No-op | Nothing; the stall watchdog would advance after 30 s | none. Unreachable: `reminderPresent` requires non-empty. |
| AVSpeechSynthesizer | last `didFinish` never arrives, or the synthesizer hangs | Recoverable | The flow advances to the next stage after 30 s without speech progress (or the 5 min ceiling) | `.error` `reminder watchdog fired: stalled` or `…: ceiling` |
| AVSpeechSynthesizer | `didCancel` without our stop | Recoverable via the stall watchdog | Same as above | same |
| AVSpeechSynthesizer | late `didFinish`/`didCancel` after stop, pause or replay | Not an error | Ignored (untracked handle, stale ticket) | none |
| ko-KR voice missing | (unchanged) checked before activation | Session fatal | `state=error`, `기기 설정에서 한국어 음성 데이터를 확인해주세요.` | `.error` (unchanged) |
| Interruption / route change during the reminder | (unchanged) → pause | Recoverable | `paused`; resume replays from cue 0 | unchanged |
| Media services reset | (unchanged) → `fail` | Session fatal | `state=error` | unchanged |
| Dart `SessionSnapshot.fromMap` | missing cue keys, or non-`String` `reminderCueText` | Recoverable | 0/0/null for missing keys; null text for a non-`String`; the UI falls back to today's reminder view | none |
| Dart `SessionSnapshot.fromMap` | non-numeric `reminderCueIndex`/`reminderCueCount` | Same as every other snapshot int today (existing `intOf` behaviour) | `TypeError` thrown from decode; native never sends this | none (unchanged) |

---

## 8. Edge cases

- **Single-message reminder:** first == last, so its `didFinish` completes. It is covered by an
  XCTest.
- **Duplicate or out-of-order delegate callbacks:** `didFinish` for message 2 before message 1
  is harmless (progress only). A second `didFinish` for the last utterance is ignored after the
  state clears.
- **Countdown or rep utterance `didFinish`** is untracked and ignored, as today.
- **Stop between the last `didFinish` and its main hop:** the hop runs after `stop()`, the handle
  is untracked, and the ticket is stale. No advance.
- **Watchdog firing at the same instant the real `didFinish` lands:** whichever runs first on
  main bumps `segmentToken`. The other is rejected: the finish closure fails `accepts`, and a
  heartbeat for the old segment fails `seg == segmentToken` in `handle`.
- **Pause, then resume during cue 3:** the reminder restarts at cue 1. This is the existing
  behaviour, and spec §29/30 does not define resume-mid-reminder.
- **Reminder ON + preview:** `buildPlan` sends `[]` and native `startSequence` returns no stages
  for preview anyway. Belt and braces, unchanged.
- **Reminder ON but the exercise has no cues** (future exercise without content): `[]` →
  `reminderPresent == false` → it behaves as Reminder OFF (no `afterReminder` transition). A Dart
  test covers this through `startSequenceForPlan` (the existing "empty text" test is converted).
- **App killed or relaunched mid-reminder:** out of scope (unchanged).

---

## 9. Test strategy

### 9.1 Dart (`fvm flutter test`)

New file `test/exercise_reminders_test.dart`:

1. **Verbatim cue data.** A literal expected map `exerciseId → List<(String id, String text)>`
   holds exactly the §1.3 table, with texts pasted from the spec by script. The test asserts
   `ExerciseRepository.byId(id).reminders` equals
   `[for (final (i, t) in expected) ReminderCue(id: i, text: t)]` for all 7, compared in order
   with `==`.
2. **Counts and shape.** Every exercise has `reminders.length` in 3..4; squat has 4; the other six
   have 3. Ids match `^[a-z]+(_[a-z]+)+$` and are unique across the catalog. Each text is
   non-blank, ends with `.`, and has `length <= 120`. `reminderMessages` equals
   `reminders.map((c) => c.text)` and is unmodifiable (adding to it throws).
3. **Old copy gone.** None of the seven old placeholder strings appears in `lib/` or `test/`
   (except inside this test's own literal list) or in `ios/`. The test reads the files with
   `dart:io`.
4. **Engine separation (spec §37/§38).** Read `ios/Runner/AppDelegate.swift`. It contains none of
   the 22 cue texts, none of the 7 exercise ids, and no `reminderVoiceText`.

Updated or new tests in `test/build_plan_test.dart` / `test/session_plan_test.dart`:

5. **SessionPlan serializes cues in order.** `buildPlan(chestPress, reminder ON, cd 5).toMap()`:
   - The key set is exactly the §2.1 set, with `reminderVoiceText` absent.
   - `'reminderMessages'` equals the 3 chest texts in order.
   - Squat gives its 4 in order.
   - A `SessionPlan.fromMap(plan.toMap())` round-trip preserves the order.
6. **OFF and preview.** With reminder OFF, `reminderMessages` is `[]` and the key is present.
   With reminder ON + preview, it is `[]` and `reminderEnabled` is still true.
7. **Start-flow sequences, spec test cases 31–34**, via `startSequenceForPlan(buildPlan(...))` on
   real catalog plans:
   - 31: chestPress, ON, cd 5 → `[reminder, transition(afterReminder,1000), countdown(5000),
     transition(beforeWorkout,1000)]`, and `plan.phases.first.displayName == '밀기'`.
   - 32: OFF, cd 5 → `[countdown(5000), transition(beforeWorkout,1000)]`, with no
     `afterReminder` anywhere.
   - 33: ON, cd 0 → `[reminder, transition(beforeWorkout,1000)]`.
   - 34: OFF, cd 0 → `[transition(beforeWorkout,1000)]`.
   - Squat ON, cd 5 → the same 4 stages, then `phases.first.type == breathingPreparation`.
   - The existing "empty text treated as OFF" test becomes "empty `reminderMessages` with
     reminderEnabled true is treated as OFF".
8. **Snapshot decode.** A map with the three cue keys decodes them. Without them it decodes to
   0/0/null. A non-string `reminderCueText` (e.g. `42`) decodes to null. No test asserts a
   default for non-numeric cue ints (they throw, as every snapshot int does; §6.1).

Mechanical updates to existing tests (old field or key names and old copy):

- `test/build_plan_test.dart:129-153`
- `test/workout_test.dart:271-284,301-314`: the key set, `sent['reminderMessages']` equals the
  bicep texts, and preview sends `[]`
- `test/session_plan_test.dart:166-200`
- `test/session_timeline_test.dart:106-117`

Widget tests (`test/reminder_mode_test.dart`, `test/app_test.dart`):

9. A reminder snapshot with `reminderCueText` = chest cue 2, index 1, count 3 renders that exact
   text (key `reminder-cue-text`), `2 / 3` (key `reminder-cue-indicator`), the exercise name and
   `자세를 준비하세요`, with no `workout-count` and no ring, and `takeException()` is null. Repeat at
   textScaler 2.0 to check there is no overflow. Then assert there is no live region on the cue
   node or any ancestor, using the non-deprecated `flagsCollection` API (Flutter 3.44.4:
   `SemanticsData.flagsCollection` is a `SemanticsFlags`, `SemanticsFlags.isLiveRegion` is a
   `bool`):

   ```dart
   final handle = tester.ensureSemantics();
   SemanticsNode? node =
       tester.getSemantics(find.byKey(const ValueKey('reminder-cue-text')));
   expect(node.label, contains(cue));
   while (node != null) {
     expect(node.getSemanticsData().flagsCollection.isLiveRegion, isFalse);
     node = node.parent;
   }
   handle.dispose();
   ```
10. The existing reminder tests with no cue fields stay unchanged and green; they act as the
    fallback test.

Rule for all Dart tests in this change: no test may use `hasFlag` or `SemanticsFlag` bit tests.
Both `SemanticsData.hasFlag` and `SemanticsNode.hasFlag` are `@Deprecated` in the pinned SDK,
and `flutter analyze` treats infos as fatal by default, so they would fail the §9.4 gate. Use
`getSemanticsData().flagsCollection.<flag>` instead.

### 9.2 XCTest (`ios/RunnerTests/RunnerTests.swift`, simulator, no AVFoundation)

Add `final class ReminderSpeakerTests: XCTestCase` with a fake:

```swift
final class FakeSpeechOutput: ReminderSpeechOutput {
  private(set) var enqueued: [String] = []
  private(set) var handles: [NSObject] = []
  private(set) var stopCount = 0
  func stopImmediately() { stopCount += 1 }
  func enqueue(_ text: String) -> AnyObject { let h = NSObject(); enqueued.append(text); handles.append(h); return h }
}
```

1. **Plays all messages in order, with one flush and no per-message stop.** After
   `play(["a","b","c"])`: `enqueued == ["a","b","c"]` and `stopCount == 1`.
2. **Completion only on the last `didFinish`.** `didStart(h0)` → `cueStarted == [0]`;
   `didFinish(h0)` and `didFinish(h1)` → `finished` not called; `didStart(h2)` → `cueStarted ==
   [0,2]`; `didFinish(h2)` → `finished` called exactly once. A second `didFinish(h2)` → still
   once. `didCancel(h2)` → still once.
3. **Reminder completion → transition.**
   - Build the start stages with `SessionTimeline.startSequence(reminderPresent: true,
     countdownSeconds: 5, transitionMs: 1000, isPreview: false)`.
   - Harness: a `StageTicket` captured at stage 0, a mutable `current` ticket and `inReminder`
     flag. The callbacks are guarded by the **production** rule
     `SessionTimeline.acceptsReminderCallback(ticket, current: current, inReminder: inReminder)`,
     not a re-implementation.
   - The `finished` closure records `stages[1]`.
   - Fire every handle's `didFinish`. Exactly one advance happens, to
     `.transition(.afterReminder, durationMs: 1000)`.
   - Repeat with countdown 0, where the advance goes to `.transition(.beforeWorkout, 1000)`.
   - This exercises the real `ReminderSpeaker`, `StageTicket` and `startSequence`. The private
     `WorkoutEngine` glue is covered by code review and the device check (beat-rhythm precedent:
     the engine is AVAudioSession-bound and not unit-tested).
4. **Stop during the reminder ignores a late completion (test case 35).**
   - `play` 3 messages, then `didStart(h0)`, then `stop()`. Expect `stopCount == 2` (play's flush
     plus stop's flush) and `isPlaying == false`.
   - Simulate the engine's stop with `current = StageTicket(generation: g+1, segment: s+1)`.
   - Deliver `didFinish(h2)` and `didCancel(h0)`. Expect `finished` never called and no advance
     recorded.
   - Separately assert that `SessionTimeline.acceptsReminderCallback(oldTicket, current: current,
     inReminder: false)` is false after the bump. This covers the engine guard even if a callback
     slipped through.
4a. **`acceptsReminderCallback` truth table** (the real guard, called by the engine's
   `accepts`). With `t = StageTicket(generation: 3, segment: 7)`:
   - `(t, current: t, inReminder: true)` → true
   - `current: StageTicket(generation: 4, segment: 7)` (bumped generation, i.e. Stop) → false
   - `current: StageTicket(generation: 3, segment: 8)` (bumped segment, i.e. watchdog/finish
     already advanced, or replay) → false
   - `(t, current: t, inReminder: false)` (state already moved on) → false
5. **Replay after stop (resume path).** `play` A, `stop`, `play` B. A late `didFinish` of A's
   last handle is ignored, and B's last handle completes once.
6. **Single message.** One handle's `didFinish` completes.
7. **Empty `play`** is a no-op: nothing is enqueued, no callbacks fire, `isPlaying == false`.
8. **Watchdog pure functions.** `reminderStalled` is false at exactly 30 s since the last
   activity and true at 30 s + 1 ns. It never traps when `now < lastActivity` (it returns false).
   `reminderCeilingMs == 300_000`. Also, `reminderMaxMessages × reminderMaxMessageChars × 150 ms`
   is less than `reminderCeilingMs / 2`, and `reminderMaxMessageChars × 150 ms` is less than the
   stall timeout. These encode the §5.3 margins as a test.
9. **validatePlan `reminderMessages`.** Three existing XCTest call sites use the removed field
   and must change, or the test target stops compiling:
   - `bicepPlan()` (`RunnerTests.swift:278`): send the 3 verbatim bicep texts as
     `reminderMessages` instead of `reminderVoiceText`.
   - `testTC9_acceptsBicepWireMap` (`:322–323`): update the expected `DecodedPlan` to
     `reminderMessages: [the 3 bicep texts]`.
   - `testTC9_clampsAndDefaults` (`:372`): replace
     `XCTAssertEqual(decoded(plan("reminderVoiceText", NSNull()))?.reminderVoiceText, nil)` with
     `XCTAssertEqual(decoded(plan("reminderMessages", NSNull()))?.reminderMessages, [])`.

   Then check:
   - missing or `NSNull` → `[]`
   - `"text"` (not an array) → `.invalid("reminderMessages")`
   - `["a", 1]` → `.invalid("reminderMessages")`
   - `["  a ", " ", ""]` → `["a"]`
   - 9 messages → invalid; 8 → accepted
   - a 121-char message → invalid; 120 → accepted
   - order preserved for the 4 squat texts
   - a legacy `reminderVoiceText` key alone → `[]`

The existing TC3/4/5/7 `startSequence` tests stay as they are.

### 9.3 Manual (real iPhone; recorded as MANUAL — NOT RUN unless performed)

- #31 by ear: all 3 chest sentences in full, back to back with no added gap, then ~1 s silence,
  then 오…일, then ~1 s, then 밀기 with the metronome. No overlap.
- #35: tap 정지 during sentence 2. Speech stops at once, nothing further plays, and the settings
  screen returns.
- #36: lock the screen during sentence 1. Sentences 2–3, the countdown and the workout follow.
  After unlocking, the UI matches native, with the cue text shown if still in the reminder.
- Squat: 4 sentences, then the flow, then 숨 참기 준비 then 내려가기.
- Console: no `reminder watchdog fired` in any normal run.

### 9.4 Build gates and one-off checks

- `fvm dart format --output=none --set-exit-if-changed lib test`
- `fvm flutter analyze`
- `fvm flutter test`
- `cd ios && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Debug -sdk iphonesimulator build CODE_SIGNING_ALLOWED=NO`
- `cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'id=8E39496F-78DB-4BF8-9592-E3A4C56417D2' -only-testing:RunnerTests -parallel-testing-enabled NO`
- `cd android && ./gradlew :app:compileDebugKotlin` (regression only)
- One-off spec diff, not committed as a test: a script takes, within `spec.md` §10–16 (`# 10.` up
  to `# 17.`), the lines matching `^[1-4]\. ` that follow each `Reminder:` / `Reminder (4문장):`
  line, strips the `N. ` prefix, and compares them byte-for-byte with the `text:` literals of
  `ReminderCue(...)` in `lib/exercise.dart`, in catalog order.
  - Expected output: exactly `22/22 identical` (and exit 0). Any other output is a failure; the
    script prints each mismatching pair with its index.
  - Record the command, its full output and the commit hash in
    `.agents/tasks/exercise-reminders/verification.md` so the result can be audited.
  - The same script is also how the §9.1 #1 test literals are produced, so the test and the
    catalog are both traceable to the spec.

---

## 10. File-by-file change list

| File | Change |
|---|---|
| `lib/exercise.dart` | Add `ReminderCue`. In `Exercise`, `reminderText` becomes `reminders` plus the `reminderMessages` getter. Catalog entries get the verbatim cues (§1.3). |
| `lib/session_plan.dart` | In `SessionPlan`, `reminderVoiceText` becomes `reminderMessages` (constructor, `toMap`, `fromMap`). Update `buildPlan` and its docs. `SessionSnapshot` gets three cue fields. |
| `lib/ui/session_screen.dart` | Reminder body: cue text and `n / N` indicator. `_PhaseLayout.body` parameter. |
| `ios/Runner/AppDelegate.swift` | `DecodedPlan.reminderMessages` plus validatePlan rules and constants. `StageTicket`, `ReminderSpeechOutput`, `ReminderCallbacks`, `ReminderSpeaker`. `SessionTimeline.reminderStalled`, `reminderStallTimeoutNs`, `reminderCeilingMs`. VoiceGuide adapter and delegate forwarding (old reminder fields removed). Engine `reminderPresent`, `enterStage(.reminder)`, heartbeat stall check, `reminderWatchdogFired`, cue fields in `emit`, cap removed. `validatedSettings` default `""`. Doc comments updated. |
| `ios/Runner/AppDelegate.swift` (doc comments) | Rewrite every comment that describes the old length cap to "watchdog-bounded (stall 30 s / ceiling 300 s); completion = last utterance didFinish": the `Segment` doc (≈:121–123; also change "capMs ≥ 3000" to "reminder ceiling = 300 000 ms"), the `startSequence` inline comment (≈:155), the `WorkoutEngine` header (≈:366–367), the `reminderDidFinish` doc (≈:628, "drop the cap"), the `handleSegmentEnd` `.reminder` comment (≈:673), the `resume` comment (≈:804, "re-speaks with a new cap" → "replays from the first cue under a fresh watchdog"), the `stopEverything` clock comment (≈:857) and the `VoiceGuide` header (≈:1241). No comment may name an exercise (§5.7). |
| `ios/RunnerTests/RunnerTests.swift` | `ReminderSpeakerTests` plus the fake. `acceptsReminderCallback` truth table, watchdog and validatePlan tests. Update the three old-field call sites: `bicepPlan()` (:278), `testTC9_acceptsBicepWireMap` (:322–323), `testTC9_clampsAndDefaults` (:372) (§9.2 #9). |
| `test/support/session_timeline.dart` (doc) | `StartStage.reminder` doc: "capped natively" → "ends on the last utterance's completion natively (watchdog-bounded)". |
| `test/support/session_timeline.dart` | `reminderPresent` uses `reminderMessages.isNotEmpty`. |
| `test/exercise_reminders_test.dart` (new) | §9.1 items 1–4. |
| `test/build_plan_test.dart`, `test/session_plan_test.dart`, `test/workout_test.dart`, `test/session_timeline_test.dart`, `test/reminder_mode_test.dart`, `test/app_test.dart` | §9.1 items 5–10 and mechanical updates. |
| Not changed | `lib/main.dart`, `lib/workout.dart`, `lib/ui/settings_screen.dart` (it has uncommitted local edits; do not touch), `ExerciseSessionConfiguration`, `startSequence`, PhaseClock, stop/pause/resume, Android. |

---

## 11. Requirements coverage (spec → design)

| Spec | Where |
|---|---|
| §1, §6 3–4 sentences, one action each, not repeated during the workout | §1.3, §1.4; the reminder is a start stage only (§5.6) |
| §2–4, §20–22 flows, 1 s transitions, never two transitions | §5.1 (unchanged `startSequence`), §9.1 #7, XCTest TC3–7 |
| §5 transition constant, not user-exposed | §2.3 |
| §7, §26–28 ReminderCue model | §1.1–1.3 |
| §8 in order, no added delay | §4.3 (one flush, back-to-back enqueue), §4.4 (pre/post delay 0) |
| §9 completion on the last real callback, no estimate timer | §5.2, §5.3 |
| §10–16 verbatim copy and phases | §1.3, §9.1 #1, §9.4 diff |
| §17 states | unchanged (`SessionState` superset) |
| §18 configuration | unchanged |
| §19, §23 ReminderPlayer / bridge | §4.1 |
| §24 SessionPlan | §2.1–2.3, §3 |
| §25 content ≠ audio | §1.1, §2.2, §4 (speech output behind a protocol) |
| §29 stop | §5.4, XCTest #4 |
| §30 background | §5.5, manual #36 |
| §31–36 test cases | §9 |
| §37–38 separation, no engine change for new exercises | §1.4, §2.2, §5.7, §9.1 #4 |

## Assumptions

- `willSpeakRangeOfSpeechString` fires for ko-KR system voices while speaking. It is used only for
  liveness. If it does not fire, the §5.3 margins still hold, because per-utterance
  `didStart`/`didFinish` alone fit inside the 30 s stall window.
- AVSpeechSynthesizer plays successively `speak()`-ed utterances back to back, with only the
  voice's natural gap when `pre/postUtteranceDelay` is 0. Confirmed by documentation; checked by
  ear (§9.3).
- Pausing during the reminder and then resuming replays the reminder from the first cue. This is
  the existing behaviour, which the spec does not address.
- Showing the current cue on screen is an addition the spec does not require. It is
  display-only: it reads plan data echoed in the snapshot and never drives state.

---

## Responses to design review (iteration 1)

| # | Finding | Response |
|---|---|---|
| 1 | MEDIUM: design silently contradicts requirements.md (cap, truncation, cap XCTest) | **Addressed.** New "Supersedes requirements.md" section after the Overview lists each overridden item and says explicitly: do not implement `reminderCapMs`; reject, never truncate; the cap XCTest and `reminder cap reached` log are replaced; `reminderUtterance` is replaced by `ReminderSpeaker`; the session-UI "no change" line is superseded by §6. |
| 2 | MEDIUM: XCTests #3/#4 check a copy of `accepts()` | **Addressed.** §5.2 step 5 adds the pure `SessionTimeline.acceptsReminderCallback(_:current:inReminder:)`; the engine's private `accepts` only calls it. §9.2 #3/#4 use it as the guard, and new #4a asserts its truth table (true for a match; false for bumped generation, bumped segment, and `inReminder == false`). |
| 3 | MEDIUM: `liveRegion` makes VoiceOver talk over TTS | **Addressed.** §6.2 uses `Semantics(container: true)` with no live region, with the reason (spec §5 overlap). §9.1 #9 asserts the cue node and its ancestors lack `SemanticsFlag.isLiveRegion`. |
| 4 | LOW: `StaticString` + `%{public}s` won't compile | **Addressed.** §5.3: `reminderWatchdogFired(_ reason: String)` with `%{public}@`, matching `start`'s existing `os_log`. The exact heartbeat call site is spelled out too. |
| 5 | LOW: stale cap doc comments | **Addressed.** §10 has a doc-comment row listing every cap comment in `AppDelegate.swift` (Segment doc with "reminder ceiling = 300 000 ms", startSequence, WorkoutEngine header, reminderDidFinish, handleSegmentEnd, resume, stopEverything, VoiceGuide header) and the `StartStage.reminder` doc in `test/support/session_timeline.dart`. Line numbers are approximate (≈) because earlier edits shift them. |
| 6 | LOW: guard test also constrains Swift comments | **Addressed.** §5.7 states the rule: no new or edited Swift comment may name an exercise or quote a cue ("a breathingPreparation phase", not "squat bracing"). |
| 7 | LOW: on-screen cue display goes beyond the spec | **Kept.** The step brief asks how the session UI shows the reminder stage, for example the current cue text via `SessionSnapshot`. The feature is display-only, falls back to today's view when the fields are missing, and nothing else depends on it. The product owner can drop §6 and §9.1 #8–9 without touching anything else. |
| 8 | LOW: one-off verbatim diff result not recorded | **Addressed.** §9.4 now gives the exact extraction rule (matched to the spec's real `Reminder:` + `N. ` line format), the expected output `22/22 identical` with exit 0, and requires recording the command, output and commit hash in `verification.md`. |

---

## Responses to design review (iteration 2)

| # | Finding | Response |
|---|---|---|
| 1 | MEDIUM: §9.1 #9 uses deprecated `hasFlag`, failing `flutter analyze` | **Addressed.** §9.1 #9 now prescribes the exact non-deprecated loop over `node`/`node.parent` asserting `getSemanticsData().flagsCollection.isLiveRegion` is false (confirmed in the pinned 3.44.4 SDK: `semantics.dart:1122`, `dart:ui` `semantics.dart:1395`). A rule after §9.1 #10 forbids `hasFlag`/`SemanticsFlag` bit tests in all Dart tests. |
| 2 | LOW: `RunnerTests.swift:372` stops compiling | **Addressed.** §9.2 #9 lists all three call sites (:278, :322–323, :372) with the exact replacement `XCTAssertEqual(decoded(plan("reminderMessages", NSNull()))?.reminderMessages, [])`. The §10 RunnerTests row names them too. |
| 3 | LOW: ill-typed cue ints claimed to default, but `intOf` throws | **Addressed.** §6.1 pins the exact decode (`intOf` for both ints, `is String ? … : null` for the text) and states that non-numeric ints throw like every other snapshot int. The §7 row is split into "missing / non-String text → defaults" and "non-numeric ints → `TypeError` (existing behaviour)". §9.1 #8 asserts only the defined behaviour. |
| 4 | LOW: `now` undefined in heartbeat stall check and activity writes | **Addressed.** §5.2 step 5 defines `now` in each closure as `DispatchTime.now().uptimeNanoseconds` read on main. §5.3 shows the `.heartbeat` case computing `let now = DispatchTime.now().uptimeNanoseconds` before `reminderStalled`, and states that the reminder path uses no other clock. |

All other sections are unchanged from iteration 2.
