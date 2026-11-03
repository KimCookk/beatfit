# Exercise Reminders — Gap Analysis & Requirements

Source of truth: `.agents/tasks/exercise-reminders/spec.md` (Korean, §1–§39). Baseline: `main` at
`8ed7189` (beat-rhythm task complete). Status legend: **SATISFIED** (file:line evidence),
**PARTIAL** (what is missing), **MISSING**.

Paths below are relative to `/Users/kts/Desktop/TigerCompany/Project/rep_breath`. Line numbers
are from the baseline commit.

## 0. Summary

The start-flow machinery is already in place: start stages, the 1 s transition, the
Reminder-OFF / countdown-0 rules, stop from any stage, generation/segment tokens, the background
keep-alive, and foreground resync. Reminders are still modelled as **one short string per exercise
with placeholder copy**. The plan carries one `reminderVoiceText` string, and native speaks one
utterance under a **length-estimated cap that tops out at 15 s**. Under that cap, the new 3–4
sentence reminders (≈15–21 s of speech) would be cut off mid-sentence. So the work is:

1. A data model change: `ReminderCue {id, text}` list per exercise, with the verbatim copy.
2. A contract change: the plan sends `reminderMessages: [String]`.
3. A native change: queue N utterances, finish on the **last** utterance's `didFinish`, and turn
   the cap into a generous lost-callback watchdog.
4. Tests.

## 1. Section-by-section comparison

| § | Requirement | Status | Evidence / gap |
|---|---|---|---|
| 1 | Short pre-workout posture/movement cue; transition after it | PARTIAL | Flow exists (`ios/Runner/AppDelegate.swift:151-161` `startSequence`). The content is a one-line placeholder, not "자세 세팅 + 안정 포인트 + 움직임 Cue" (`lib/exercise.dart:176-243`). |
| 2 | ON/ON: Reminder → 1 s → Countdown → 1 s → First Phase | SATISFIED (flow) | `AppDelegate.swift:155-160` emits `[.reminder, .transition(.afterReminder), .countdown(N), .transition(.beforeWorkout)]`. XCTest `testTC3_reminderOnCountdownFive` (`ios/RunnerTests/RunnerTests.swift:53-60`), Dart `test/session_timeline_test.dart:77`. |
| 3 | Reminder OFF: Countdown → 1 s → Workout | SATISFIED | `AppDelegate.swift:157-160` (no afterReminder transition when `!reminderPresent`). `RunnerTests.swift:61-67`, `session_timeline_test.dart:86`. |
| 4 | Countdown 0: ON → Reminder → 1 s → Workout; OFF → 1 s → Workout | SATISFIED | `AppDelegate.swift:157` (countdown block skipped), `:160` (single beforeWorkout). `RunnerTests.swift:68-81`, `session_timeline_test.dart:93,100`. |
| 5 | `workoutTransitionInterval = Duration(seconds: 1)`, not user-exposed | SATISFIED | `lib/session_plan.dart:8`; shipped as `transitionIntervalSeconds` (`session_plan.dart:278`). It is not in `ExerciseSessionConfiguration.toMap` (`lib/exercise.dart`). |
| 6 | 3 sentences (max 4), one action each; never repeated during workout | PARTIAL | "Never repeated" is satisfied: the reminder exists only in `startStages`, and the phase loop wraps to `phases[0]` (`AppDelegate.swift` `handlePhaseElapsed`, `enterPhase((i+1) % count)`). The 3–4 sentence content is MISSING: there is one sentence per exercise (`lib/exercise.dart:176,187,198,209,220,231,243`). |
| 7 | Exercise definition carries reminders | PARTIAL | `Exercise.reminderText: String?` (`lib/exercise.dart:139,145`). It is a single string, not a list. |
| 8 | Messages played in order, with no added inter-sentence delay | MISSING | `VoiceGuide.speakReminder(_ text:)` speaks one utterance (`AppDelegate.swift:1256-1260`). The private `speak()` calls `stopSpeaking(at: .immediate)` before every utterance (`:1279-1288`), so it cannot enqueue several. |
| 9 | Stage ends on the **last** utterance's real completion callback, not an estimated-duration timer | PARTIAL — **critical** | The normal path is already the callback: `didFinish` → identity-checked against `reminderUtterance` → guarded closure → `reminderDidFinish()` (`AppDelegate.swift:1292-1300`, `:597-604`, `:627-633`). The cap is `capMs = clamp(350 × text.count + 1500, 3000, 15000)` (`:594`), and when it fires it **stops speech and advances** (`handleSegmentEnd` `.reminder`, `:672-676`). Its rationale is ≈2.3× the measured ko-KR rate (≈150 ms/char at rate 0.5; beat-rhythm design §3.3). The new copy is 100 chars for every 3-cue exercise and 139 chars for squat, so expected speech is ≈15 s and ≈21 s. That is at or above the 15 s ceiling, so the cap would routinely cut the reminder off. That makes it an effective estimated-duration timer, which §9 forbids. See §3(a). |
| 10–16 | Verbatim copy for 7 exercises; phase labels | Copy MISSING; labels SATISFIED | Labels match the spec: chest 밀기/돌아오기, lat 당기기/돌아오기, shoulder 밀어올리기/내려오기, leg press 밀기/돌아오기, leg curl 다리 접기/다리 펴기, bicep 팔 접기/팔 내리기, squat 내려가기/올라오기 + prep (`lib/exercise.dart:167-243`). Copy: see §3(c). |
| 16 | Squat: Reminder → T → Countdown → T → Breathing Preparation → 내려가기 → 올라오기 | SATISFIED | The reminder belongs to the start stages only. `enterPhase(0)` after the stages runs `phases[0]` = bracing `breathingPreparation` (`lib/exercise.dart:85-114`, `session_plan.dart:243-266`). See §3(e). |
| 17 | `WorkoutState` with reminder/transition/countdown/breathingPreparation/... | SATISFIED | `SessionState` (`lib/session_plan.dart:18-32`) is a superset (adds paused/completed/error/unsupported); native mirror at `AppDelegate.swift:68-82`. The name `SessionState` is kept (renaming would churn every test; behaviour is identical). |
| 18 | `ExerciseSessionConfiguration` fields | SATISFIED | `lib/exercise.dart` `ExerciseSessionConfiguration`: `reminderEnabled`, `countdownSeconds`, `beatIntervalSeconds` (getter over tenths), `firstPhaseBeatCount`, `secondPhaseBeatCount`, `breathingCueEnabled`. |
| 19 | Reminder ON: reminder → await completion → transition → countdown | PARTIAL | Structure is satisfied (`AppDelegate.swift:586-633`). It plays one string instead of a list (§8), and completion is capped (§9). |
| 20 | Countdown > 0 → countdown → 1 s; == 0 → skip | SATISFIED | `AppDelegate.swift:157-160`; countdown stage at `:617-626`. |
| 21 | Common decision logic; never two transitions before workout when Reminder OFF | SATISFIED | `startSequence` adds `afterReminder` only `if reminderPresent` (`:158`). `RunnerTests.swift:61-81`. |
| 22 | Four state sequences | SATISFIED | Same as §2–4 (four tests TC3/4/5/7). |
| 23 | `ReminderPlayer` play(messages)/stop; Flutter only sends commands; native plays | PARTIAL | The native role is `VoiceGuide` (`speakReminder`, `stopSpeaking`) and Flutter only calls `start(plan)`/`stop()` (`lib/workout.dart:12-23,60-71`). `play(List)` is MISSING because it takes one string. No Dart-side `ReminderPlayer` is added, per the spec's own preference for native playback. |
| 24 | SessionPlan carries `reminderEnabled`, `reminderMessages[]`, `countdownSeconds`, `transitionIntervalSeconds` | PARTIAL | `reminderEnabled`, `countdownSeconds`, `transitionIntervalSeconds` exist (`lib/session_plan.dart:95-125`). The plan has `reminderVoiceText: String?` (`:111,121`) instead of `reminderMessages: [String]`. Native decodes `reminderVoiceText` (`AppDelegate.swift:107,312`). `exerciseId` in the spec example is deliberately **not** shipped, because native must stay exercise-agnostic (beat-rhythm AC-NFR-2.1). The spec presents it only as an example ("예"). |
| 25 | Content ≠ audio implementation | SATISFIED in principle | Content lives in Dart data; native receives plain text and picks TTS. This stays true after the change because cues are data and the native side is a TTS player of strings. |
| 26 | `ReminderCue {id, text}` | MISSING | No such type. |
| 27 | `ExerciseDefinition {id, name, reminders, phases, breathingPattern}` | PARTIAL | `Exercise {id, name, breathingPattern, reminderText}` (`lib/exercise.dart:134-160`); phases are `breathingPattern.template`. Missing: `reminders: List<ReminderCue>`. The class name `Exercise` is kept (spec says "권장"; renaming touches every file and test with no behaviour gain). |
| 28 | Squat example with ids `squat_foot_pressure`, `squat_bracing`, `squat_knee_direction`, `squat_head_up` | MISSING | Use these ids verbatim. |
| 29 | Stop from any state stops reminder audio, timers, countdown, clock, metronome, cue → stopped | SATISFIED | `stopEverything` (`AppDelegate.swift:854-876`): `generation += 1`, `segmentToken += 1`, `clock.cancel()` (cap/transition/countdown/phase), `teardownAudio()` (`:878-885`: metronome, cue, `voice.stopSpeaking()`, keep-alive, session off), then `state = .stopped`. See §3(d) for the multi-utterance follow-up. |
| 30 | Background continuity incl. screen-off during reminder | SATISFIED (code); device-unverified | Keep-alive starts before stage 0 (`AppDelegate.swift:540-546`). The segment clock runs on its own queue. TTS delegate callbacks arrive while the audio session is active. Beat-rhythm verification.md lists lock-screen continuity as MANUAL — NOT RUN. |
| 31–36 | Test cases | see §4 | |
| 37 | No reminder text in execution logic | SATISFIED (now) / must stay | No Korean reminder text and no exercise ids in `AppDelegate.swift`. The engine reads `plan.reminderVoiceText` (`:590`). A guard test is MISSING (to add). |
| 38 | MVP completion conditions | see §2 | |
| 39 | ExerciseDefinition → SessionPlan → Native → Reminder → 1 s → Countdown → 1 s → Workout | PARTIAL | The pipeline exists (`buildPlan` `session_plan.dart:243-279`). The cue list does not flow through it yet. |

## 2. §38 MVP acceptance criteria

| AC | Status | Evidence / gap |
|---|---|---|
| 7 exercises have Reminder data | PARTIAL | 7 entries with one placeholder string each (`lib/exercise.dart:165-245`). Must become the verbatim cue lists. |
| 3–4 cues per exercise supported | MISSING | Single string in the model, the plan and native. |
| Reminder ON/OFF works | SATISFIED | Toggle `lib/ui/settings_screen.dart:216-225`; `buildPlan` gate `session_plan.dart:267`; native `reminderPresent` `AppDelegate.swift:553`. |
| 1 s transition after reminder | SATISFIED (flow) / PARTIAL (trigger) | The transition is armed after `reminderDidFinish`. For long cues the cap currently pre-empts real completion (§1 row 9). |
| User countdown works | SATISFIED | `AppDelegate.swift:617-626`, `handleBeat` `.countdown`. |
| 1 s transition after countdown | SATISFIED | `startSequence` `:160`. |
| No extra transition when Reminder OFF | SATISFIED | `:158`; TC4/TC7 tests. |
| Countdown 0 handled | SATISFIED | `:157`; TC5/TC7 tests. |
| Stop during reminder | SATISFIED | `stopEverything` + guarded closure; see §3(d). |
| Flow continues in background | SATISFIED (code) / device-unverified | Keep-alive + segment clock; manual check only. |
| Reminders separated from execution code | SATISFIED / guard test missing | No text in Swift; guard test to add. |
| New exercise needs no engine change | SATISFIED for phases; after the change also for reminders | The engine never branches on id (`AppDelegate.swift:365-368` doc, `runningState` by position). Adding a list entry with `reminders:` will be the only change. |

## 3. Focus items

### (a) How the reminder stage ends today

- Normal path (correct): `enterStage(.reminder)` arms the cap segment, captures `(gen, seg)`
  **after** arming, emits, then `voice.speakReminder(text) { guard gen/seg/state == .reminder;
  reminderDidFinish() }` (`AppDelegate.swift:589-604`). `didFinish` hops to main and fires only if
  `utterance === reminderUtterance` (`:1292-1300`). `reminderDidFinish` bumps `segmentToken`,
  cancels the cap and advances at `now` (`:627-633`).
- Fallback: `capMs = min(15_000, max(3_000, 350 * text.count + 1_500))` (`:594`). When the cap's
  `segmentEnd` arrives first, it logs `reminder cap reached`, calls `voice.stopSpeaking()` and
  advances (`:672-676`).
- Gap: the cap is sized for a single short sentence. Reminder text lengths in chars (counted with
  Python `len`): chest press 32+35+33 = 100, lat pulldown 27+26+47 = 100, squat 26+35+32+46 = 139.
  The other 3-cue exercises are also about 100. At ≈150 ms/char, speech takes ≈15.0 s and ≈20.9 s.
  The 15 s ceiling would clip every reminder, and always clip squat. Speech would then be cut and
  the flow would move on by timer. That is the forbidden "estimated duration → timer → next state".
- Decision: keep a cap **only** as a lost-callback watchdog, made generous enough that it never
  pre-empts real speech.
  - It becomes a pure `SessionTimeline.reminderCapMs(messages: [String]) -> Int`:
    `Σ_i (350 × messages[i].count + 1500)`, clamped to `[3000, 90_000]`.
  - Squat comes to 54 650 ms, ≈2.6× expected speech. Every 3-cue exercise is around 50 000 ms.
  - Rationale: AVSpeechSynthesizer can drop `didFinish` (interruption, route change or
    media-services reset racing the utterance). Without the cap a lost callback would stall the
    session forever with the keep-alive running (beat-rhythm AC-N1.2).
  - The cap is never the expected path. It is logged at `.error` (upgraded from `.info`) so a
    firing is visibly anomalous.
  - Its behaviour on fire is unchanged: stop speech, then advance.
- The completion trigger becomes the `didFinish` of the **last enqueued utterance**.
  `didFinish` for earlier utterances is ignored. `didCancel` is still ignored, because a cancel
  only happens via `stopSpeaking`, which also clears the handler.

### (b) Single string vs ordered cue list

- Dart model: `Exercise.reminderText: String?` (`lib/exercise.dart:145`). There are no ids.
- Plan: `SessionPlan.reminderVoiceText: String?` (`lib/session_plan.dart:111`), wire key
  `reminderVoiceText` (`:121`). `buildPlan` sets it only when `reminderEnabled && !isPreview`
  (`:267,275`).
- Native: `DecodedPlan.reminderVoiceText: String?` (`AppDelegate.swift:107`), decoded at `:312`.
  The engine treats an empty string as reminder OFF (`:551-553`).
- The Dart test mirror uses `reminderVoiceText` (`test/support/session_timeline.dart:72`).
- Decision:
  - Add an `@immutable class ReminderCue {id, text}` (with `==`/`hashCode`) to `lib/exercise.dart`.
  - `Exercise` gets `final List<ReminderCue> reminders` (default `const []`) plus a derived getter
    `List<String> get reminderMessages`.
  - Remove `reminderText`.
  - `SessionPlan` replaces `reminderVoiceText` with `final List<String> reminderMessages`, wire
    key `reminderMessages` (spec §24 name). `buildPlan` sends `exercise.reminderMessages` when
    `reminderEnabled && !isPreview`, else `const []`.
  - Cue ids stay Dart-side only (content identity for future recordings or i18n). Native needs
    only ordered text, and shipping ids would add contract surface with no consumer.
  - Native `validatePlan` decodes `reminderMessages` as follows:
    - missing or null → `[]`
    - not an array, or any element not a String → `.invalid("reminderMessages")`
    - empty or whitespace-only elements are dropped
    - defensive clamp: at most 8 messages, each at most 300 chars (truncated)
  - `reminderPresent = reminderEnabled && !isPreview && !messages.isEmpty`.
  - Legacy `reminderVoiceText` is dropped outright, because Dart and native ship in one binary.

### (c) Current copy vs verbatim spec copy

| Exercise (id) | Current `reminderText` (`lib/exercise.dart`) | Required cues (spec, verbatim) |
|---|---|---|
| 체스트 프레스 (`chestPress`) | `가슴을 펴고 바를 밀어낼 준비를 하세요` (:176) | 1. `등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.` 2. `손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.` 3. `손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고 생각해주세요.` |
| 랫 풀다운 (`latPulldown`) | `바를 잡고 끌어내릴 준비를 하세요` (:187) | 1. `허벅지를 패드에 고정하고 가슴을 살짝 들어주세요.` 2. `어깨는 으쓱하지 않도록 귀에서 멀리 내려주세요.` 3. `손잡이를 당기기보다 팔꿈치를 바닥이나 바지 뒷주머니 쪽으로 끌어내린다고 생각해주세요.` |
| 숄더 프레스 (`shoulderPress`) | `어깨를 펴고 위로 밀어올릴 준비를 하세요` (:198) | 1. `엉덩이와 등을 패드에 붙이고 배에 힘을 주세요.` 2. `허리가 과하게 꺾이지 않도록 갈비뼈가 앞으로 들리지 않게 유지해주세요.` 3. `덤벨이나 손잡이를 들어 올리기보다 천장을 밀어낸다고 생각해주세요.` |
| 레그 프레스 (`legPress`) | `발을 디디고 밀어낼 준비를 하세요` (:209) | 1. `엉덩이와 허리를 패드에 안정적으로 붙여주세요.` 2. `발바닥 전체가 발판에서 떨어지지 않게 하고, 무릎은 발끝 방향으로 움직여주세요.` 3. `발판을 멀리 보내기보다 발바닥으로 발판을 강하게 밀어낸다고 생각해주세요.` |
| 레그 컬 (`legCurl`) | `다리를 걸고 접을 준비를 하세요` (:220) | 1. `무릎 위치를 머신의 회전축과 맞추고 몸을 패드에 고정해주세요.` 2. `다리를 접을 때 허벅지와 엉덩이가 패드에서 들리지 않게 해주세요.` 3. `발로 패드를 당기기보다 뒤꿈치를 엉덩이 쪽으로 가져온다고 생각해주세요.` |
| 바이셉 컬 (`bicepCurl`) | `팔을 내리고 들어올릴 준비를 하세요` (:231) | 1. `몸통을 세우고 팔꿈치를 몸 옆에 편안하게 고정해주세요.` 2. `손목은 꺾지 않고 팔꿈치가 앞뒤로 움직이지 않게 해주세요.` 3. `손으로 무게를 들어 올리기보다 팔꿈치를 접어서 아래팔을 끌어올린다고 생각해주세요.` |
| 스쿼트 (`squat`) | `숨을 들이마시고 앉을 준비를 하세요` (:243) | 1. `발바닥 전체로 바닥을 단단하게 누르고 서주세요.` 2. `숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.` 3. `내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.` 4. `올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.` |

Every current string is replaced. None of the old copy may remain anywhere in `lib/`, `test/` or
`ios/`. The cue texts above also match the spec in the original user message character for
character. Note the comma after `붙이고` (chest #1) and after `하고` (leg press #2), and the
trailing `.` on every cue.

Cue ids are snake_case `<exercise>_<role>`. The `lat_pulldown_setup_chest` id and the four squat
ids are taken from spec §26/§28; the rest are new:

- chest: `chest_press_back_on_pad`, `chest_press_wrist_elbow_line`, `chest_press_elbow_push_wall`
- lat: `lat_pulldown_setup_chest`, `lat_pulldown_shoulders_down`, `lat_pulldown_elbows_down`
- shoulder: `shoulder_press_brace_core`, `shoulder_press_ribs_down`, `shoulder_press_push_ceiling`
- leg press: `leg_press_hips_on_pad`, `leg_press_feet_knees`, `leg_press_push_plate`
- leg curl: `leg_curl_knee_axis`, `leg_curl_hips_down`, `leg_curl_heels_to_glutes`
- bicep: `bicep_curl_elbows_fixed`, `bicep_curl_wrist_neutral`, `bicep_curl_forearm_curl`
- squat: `squat_foot_pressure`, `squat_bracing`, `squat_knee_direction`, `squat_head_up`

Exercise ids stay camelCase (`chestPress`, …). They are persisted in `workoutConfig` and in
`phaseBeatCounts` keys, so renaming them to the spec example's `lat_pulldown` would reset saved
settings, and the spec does not ask for it.

Out of scope, unchanged:

- Display names (`체스트 프레스` vs spec `체스트프레스`). The spec's verbatim rule covers §10–16
  reminder sentences only.
- The squat prep label `숨 참기 준비`.

### (d) Stop during reminder

Today this is safe. `stopEverything` does the following:

- bumps `generation` and `segmentToken`, so the captured closure guard `gen == generation, seg ==
  segmentToken, state == .reminder` fails
- calls `clock.cancel()`, so the cap cannot fire
- calls `voice.stopSpeaking()`, which nils `reminderUtterance`/`onReminderFinish` and then calls
  `stopSpeaking(at: .immediate)` (`AppDelegate.swift:1272-1276`)
- sets `state = .stopped`

A late `didFinish` fails the `===` identity check and the closure guard, and `didCancel` is
ignored. Pause from a reminder follows the same teardown; resume re-speaks the reminder from the
start (`:803-805`).

With multiple utterances:

- `stopSpeaking(at: .immediate)` flushes the **whole** synthesizer queue, so no queued cue is
  spoken after Stop.
- VoiceGuide must track the *last* utterance as `reminderUtterance` and clear it in
  `stopSpeaking`.
- Its multi-cue enqueue must call `stopSpeaking(at: .immediate)` once, then enqueue every cue,
  with no per-cue stop.

Required tests:

- XCTest: the pure pieces (startSequence unchanged; `reminderCapMs`; validatePlan of
  `reminderMessages`).
- Device: manual §4 #35.

The engine's speech path is AVFoundation-bound and private, so it has no unit test, consistent
with beat-rhythm.

### (e) Squat breathingPreparation

Unaffected. The reminder exists only in `startStages`. After the final `beforeWorkout`
transition, `enterStage` calls `enterPhase(0)` (`AppDelegate.swift`, `enterStage` guard `index <
startStages.count`), and phase 0 for squat is the `bracing` phase (`type:
breathingPreparation`, `lib/exercise.dart:85-114`). Its beat count is `ceil(20 / tenths)` from
`buildPlan` (`session_plan.dart:258-259`). Nothing in this task touches `BreathingPattern`,
`phases`, `runningState` or `handlePhaseElapsed`. Regression check: the existing squat buildPlan
tests and TC-10 widget loop must stay green.

## 4. Spec test cases and how each will be verified

| # | Case | Automated verification | Manual (device) |
|---|---|---|---|
| 31 | Chest press, ON, countdown 5: 3 cues → 1 s → 5..1 → 1 s → 밀기 | Dart: `buildPlan(chestPress, reminder ON, cd 5)`. `plan.reminderMessages` must equal the 3 verbatim strings in order, and `startSequenceForPlan` must equal `[reminder, transition(afterReminder,1000), countdown(5000), transition(beforeWorkout,1000)]`. `phases[0].displayName == '밀기'`. XCTest `testTC3` (existing) plus validatePlan accepting the 3-message map. | Device: all 3 sentences heard in full, no cut, no countdown overlap, ~1 s silence each side of the countdown. NOT RUN by automation. |
| 32 | OFF, countdown 5 → 5..1 → 1 s → first phase; no reminder transition | Dart `startSequenceForPlan` = `[countdown(5000), transition(beforeWorkout,1000)]`; `plan.reminderMessages` is empty. XCTest `testTC4`. | Device listening check. |
| 33 | ON, countdown 0 → reminder → 1 s → first phase | Dart and XCTest `testTC5` = `[reminder, transition(beforeWorkout,1000)]`. | Device. |
| 34 | OFF, countdown 0 → 1 s → first phase | Dart and XCTest `testTC7` = `[transition(beforeWorkout,1000)]`. | Device. |
| 35 | STOP during reminder → speech stops at once, no countdown, no workout, stopped | Code review of `stopEverything` + VoiceGuide queue flush; existing widget tests that Stop sends `stop()`. The AVFoundation path is not unit-testable. | Device: tap 정지 mid-cue 2. Speech stops at once, nothing else plays, the settings screen returns. |
| 36 | Lock screen during reminder → completes → T → countdown → workout; native and UI match after foreground | Existing `requestSnapshot` resync test (`lib/main.dart:76-80`; widget test in `test/app_test.dart`). | Device only: lock during cue 1; hear cues 2–3, countdown and metronome; unlock and check the UI shows the native state. Report as MANUAL — NOT RUN unless done on a real iPhone. |
| — | §37/§38 separation | New Dart test reads `ios/Runner/AppDelegate.swift` and checks that no cue text and no exercise id (`chestPress` …) appear in it. Data test: 7 exercises, 3–4 cues each, squat exactly 4, ids unique and non-empty, texts exactly the spec strings. | — |
| — | Cap is not an estimate timer | XCTest `reminderCapMs`: squat's 4 strings give ≥ 2 × (150 ms × 139 chars) and ≤ 90 000; empty list gives 3000; a monotonic case. | Device: no `reminder cap reached` log in a normal run. |

Project commands (from README and beat-rhythm verification.md; simulator
`8E39496F-78DB-4BF8-9592-E3A4C56417D2`):

- `fvm dart format --output=none --set-exit-if-changed lib test`
- `fvm flutter analyze`
- `fvm flutter test`
- `cd ios && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Debug -sdk iphonesimulator build CODE_SIGNING_ALLOWED=NO`
- `cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'id=8E39496F-78DB-4BF8-9592-E3A4C56417D2' -only-testing:RunnerTests -parallel-testing-enabled NO`
  - Add `-parallel-testing-enabled NO` because the parallel clone hung once in beat-rhythm.
- `cd android && ./gradlew :app:compileDebugKotlin` (regression only; the Android stub never reads
  the plan, see `android/.../WorkoutService.kt:95-99`)

## 5. DELTA LIST (changes actually required)

1. **Dart domain** (`lib/exercise.dart`)
   - Add the `@immutable ReminderCue {id, text}` class.
   - Replace `Exercise.reminderText` with `List<ReminderCue> reminders` (default `const []`) plus a
     `reminderMessages` getter.
   - Fill all 7 catalog entries with the verbatim cues and the ids from §3(c): 3 cues each, squat 4.
2. **Dart contract** (`lib/session_plan.dart`)
   - Replace `reminderVoiceText: String?` with `reminderMessages: List<String>` (wire key
     `reminderMessages`) in the constructor, `toMap` and tolerant `fromMap`.
   - `buildPlan` sends `exercise.reminderMessages` only when `reminderEnabled && !isPreview`,
     else `[]`.
   - Update doc comments.
3. **Dart test mirror** (`test/support/session_timeline.dart`): `reminderPresent` uses
   `reminderMessages.isNotEmpty`.
4. **Native decode** (`ios/Runner/AppDelegate.swift` `DecodedPlan`/`validatePlan`)
   - `reminderMessages: [String]` replaces `reminderVoiceText`.
   - missing/null → `[]`; non-array or non-string element → `.invalid("reminderMessages")`.
   - Drop empty or whitespace-only messages; clamp to at most 8 messages of at most 300 chars.
   - Add pure `SessionTimeline.reminderCapMs(messages:)` = Σ(350·len + 1500), clamped to
     [3000, 90 000].
5. **Native playback** (`VoiceGuide`)
   - `speakReminder(_ messages: [String], onFinish:)` stops once, then enqueues one
     `AVSpeechUtterance` per message (ko-KR, rate 0.5, no pre/post delay).
   - `reminderUtterance` = the **last** utterance, so only its `didFinish` fires `onFinish`.
   - `stopSpeaking` still clears the handler and flushes the queue immediately.
6. **Native engine**
   - `start` sets `reminderPresent` from `!messages.isEmpty`.
   - `enterStage(.reminder)` uses `reminderCapMs(messages)` and passes the list, keeping the order
     arm → capture (gen, seg) → emit → speak.
   - The cap-fired log moves to `.error` and keeps its stop-then-advance behaviour.
   - Update doc comments to say the cap is a lost-callback watchdog, not the completion path.
   - No changes to stop, pause/resume, phases or squat bracing.
7. **Tests**
   - Update existing references to `reminderVoiceText`/`reminderText`:
     - `test/build_plan_test.dart:129-153`
     - `test/workout_test.dart:277,284,311`
     - `test/session_plan_test.dart:177`
     - `test/session_timeline_test.dart:106-117`
     - `ios/RunnerTests/RunnerTests.swift:278,323,372`
   - Add Dart tests:
     - verbatim cue data for all 7 exercises, with counts and unique ids
     - buildPlan `reminderMessages` order, OFF, and preview cases
     - the §31–34 start sequences for a real plan
     - AppDelegate.swift contains no cue text or exercise id
   - Add XCTests: `reminderMessages` decode, rejection and filter cases; `reminderCapMs` bounds.
8. **No change**: start-stage logic, `workoutTransitionInterval`, stop/pause/resume, background
   keep-alive, foreground resync, session/settings UI, Android stub, squat breathingPreparation.
9. **Verification**:
   - Run fvm format, analyze and test; the iOS simulator build; and RunnerTests XCTest.
   - Run Android compileDebugKotlin as a regression check.
   - Device-only checks (#31 by ear, #35, #36 lock screen) are recorded as MANUAL — NOT RUN unless
     performed on a real iPhone.
