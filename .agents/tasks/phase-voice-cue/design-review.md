# Design Review: 동작 안내 (Phase Voice Cue), iteration 6

Verdict: CHANGES_REQUESTED (1 MEDIUM, 4 NIT)

Scope: new or changed issues only. Points settled in earlier iterations are not reopened. That covers the overlap-policy table, the 300 ms rule, the M1 numeric criterion and the pure `guidanceStillValid` rule. Claims were checked against `ios/Runner/AppDelegate.swift`, `lib/exercise.dart`, `lib/session_plan.dart`, `android/.../WorkoutService.kt` and the existing tests.

## Findings

1. MEDIUM. Swift defaults for the new fields cannot work as written (§3 "Constructor defaults").
   - Where: the design says Swift `WorkoutPhase.guidanceText: String = ""` and `DecodedPlan.guidanceCueEnabled: Bool = true` are "defaulted stored properties/init parameters", so that RunnerTests.swift:321-324 compiles unchanged.
   - Problem: in the code, `WorkoutPhase` and `DecodedPlan` are structs whose properties are all `let` (AppDelegate.swift ~L80-110). They rely on the synthesized memberwise init, which `validatePlan` calls at ~L276 and ~L308.
   - A `let` property with an initial value is excluded from the memberwise initializer. `let guidanceText: String = ""` would therefore make it impossible for `validatePlan` to pass the decoded value. The field would silently stay `""` or `true`, so the feature would never speak, or the toggle would never turn off. Only `var` properties with defaults become optional memberwise parameters.
   - "Stored properties/init parameters" leaves both options open, and one of them breaks.
   - Fix (pick one and write it into the design):
     ```swift
     struct WorkoutPhase: Equatable {
       let id: String; let type: PhaseType; let displayName: String
       let beatCount: Int; let breathingCue: BreathingCue
       let metronomeTickSource: String; let completesRep: Bool
       var guidanceText: String = ""          // var => optional memberwise param, declared LAST
     }
     struct DecodedPlan: Equatable {
       /* existing lets */
       let isPreview: Bool
       var guidanceCueEnabled: Bool = true    // var, declared LAST
     }
     ```
     `validatePlan` then passes `guidanceText:` and `guidanceCueEnabled:` explicitly. Add a RunnerTests case that decodes a plan with `guidanceCueEnabled: false` and a non-empty `guidanceText` and asserts both survive. That is the test that would catch this bug.

2. NIT. Retain cycle not ruled out (§3 wiring).
   - `lazy var guidance = GuidanceSpeaker(output: self, ...)` inside `VoiceGuide`. `ReminderSpeaker` avoids the cycle with `private weak var output` (AppDelegate.swift ~L444).
   - The design says only "same pattern".
   - Fix: state that `GuidanceSpeaker.output` is `private weak var output: SpeechOutput?`. `VoiceGuide` lives as long as the engine, so the impact is small, but it is cheap to specify.

3. NIT. The settings-widget test and the existing test edits are underspecified (§7).
   - "settings widget test (existing file that covers settings)" does not name a file. The 호흡 안내 toggle test is in test/reminder_mode_test.dart:~85-96, which §7 also calls "unaffected".
   - test/app_test.dart:~296 holds an ordered list of settings labels that includes '호흡 안내'. It needs 동작 안내 added in order if that list is exhaustive.
   - test/workout_test.dart:22-29 does an exact-map `toMap()` equality, which is covered by the "default true" line, and ~274-278 has the key list.
   - Fix: name the files: add the 동작 안내 toggle test next to reminder_mode_test.dart:85, update the app_test.dart:296 order list, update workout_test.dart:22-29 and :274-278.

4. NIT. 열 is classified both ways (§4a).
   - The long-ordinal row says "from count ≈ 열 (R ≈ 1.0 s)". The same row says short ordinals are "하나..아홉, 열".
   - Fix: pick one. M1 measures it anyway, so write "열 is borderline; M1 decides".

5. NIT. The fallback in the M1 criterion changes existing behaviour (§4a).
   - Raising the shared `speakRepCount` rate from 0.5 to 0.58 alters the existing rep-count voice outside this feature's scope.
   - It is acceptable as a measured fallback, but record that this is an intentional change to the rep voice. Alternatively, apply 0.58 only to the guidance rate. That would not help the rep-length problem, so keep the current plan and note it.

## Verified Assumptions
- `AVSpeechSynthesizer` never sets `usesApplicationAudioSession`, so the default (true) applies. The session is `.playback` with `.mixWithOthers` (activate(), ~L1082). No ducking option is present.
- `VoiceGuide.speak` is private, `@discardableResult`, returns `AVSpeechUtterance?`, and flushes with `stopSpeaking(.immediate)` before speaking.
- The delegate forwards only to `reminder` (didStart/willSpeak/didFinish/didCancel), all hopped to main.
- `ReminderSpeaker.index(of:)` uses `===`, so guidance handles are ignored.
- `stopSpeaking()` calls `reminder.stop()`, which clears tracking and then flushes.
- `teardownAudio` runs on pause, stop and fail.
- `handlePhaseElapsed` does `repCount += 1`, `emit`, `speakRepCount`, then `enterPhase`, in that order.
- `enterPhase` fires the breathing cue, then the metronome tick. `resume()` from `.repCompleted` goes through `enterPhase`.
- Mid-phase resume has no cue re-fire.
- `StageTicket`, `currentTicket`, and `clock.position(nowNs:)` (a `queue.sync` read already used by `emit`) exist.
- Interruption `began` and `oldDeviceUnavailable` route changes call `pause()`.
- `breathingCueEnabled` follows the `validatedSettings` and Android `loadSettings`/`saveSettings` pattern, so the new key must be added in the same places.
- The Dart side matches the design:
  - `ExerciseSessionConfiguration` has the claimed members.
  - `BreathingPattern.standard` and `bracing` are the only `ExercisePhase` constructors. The only test that builds a pattern is the throwaway one in build_plan_test.dart:107, which does not need a new parameter.
  - `숨 참기 준비` occurs only in lib/exercise.dart and test/build_plan_test.dart:76 and test/exercise_test.dart:83.
  - `SessionPlan.fromMap` defaults `breathingCueEnabled` to false, so the design's deliberate `guidanceCueEnabled` default of true is a conscious difference.
- Squat prep is `ceil(20/tenths)` beats, which is at least 2 s at any interval. This supports the "준비 is a fully audible 2 s phase" rows.

## Unverified / Wrong Assumptions
- Wrong or ambiguous: `let` properties with defaults feed the memberwise init (Finding 1).
- Unverified (device-only, M1, with fallback defined):
  - Breathing AVAudioPlayer sound is not attenuated while speech plays under `.playback` + `.mixWithOthers`.
  - Speech start latency, and the ≤ 300 ms offset between the breathing sound and the speech start.
  - Spoken lengths of cues and ordinals.
  - Background and locked-screen speech.
- Unverified: `RunnerTests.swift:321-324` contents were not re-read here. The design's compile-compat claim depends on Finding 1 being resolved with `var`.
- Unverifiable here: `didFinish`/`didCancel` ordering relative to the clock event. The design treats both orders as acceptable, and the reasoning holds.
