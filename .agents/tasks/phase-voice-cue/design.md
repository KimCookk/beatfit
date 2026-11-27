# 동작 안내 (Phase Voice Cue) — Design

## 1. Overview
Each catalog phase gets a `guidanceText`. `buildPlan` copies it into `WorkoutPhase`, plus a plan-level `guidanceCueEnabled`. The native `WorkoutEngine.enterPhase` already fires the one-shot breathing cue there; right beside it, it calls a new fire-and-forget `voice.guidance.cue(text, ticket:)`. Speech goes through the existing single `AVSpeechSynthesizer` in `VoiceGuide`, arbitrated by a small new main-confined class `GuidanceSpeaker` (same pattern as `ReminderSpeaker`: protocol-backed, fake-testable). Rep count has absolute priority; a cue is queued behind it, validated at start time, or dropped.

Stack (locked): Flutter 3.44.4 via `fvm flutter`, Dart; iOS Swift native engine (AVAudioSession `.playback` + `.mixWithOthers`, AVAudioPlayer for breathing/metronome, AVSpeechSynthesizer ko-KR for speech); Android Kotlin stub. No new packages, no new assets.

## 2. Data model

**lib/exercise.dart**
- `ExercisePhase` gains `final String guidanceText;` (required, non-blank). Comment: spoken at phase start; wording is data.
- `BreathingPattern.standard(...)` and `bracing(...)` add no new parameters except one: `bracing(...)` gains required `preparationGuidance`. Every other phase's `guidanceText` is set to its own label inside the factories (no override params, no speculative API). Length unit everywhere = Unicode characters (Dart `runes.length`, Swift `Character` count; identical for precomposed Hangul): catalog cap 20 (`runes.length` of the trimmed text), native cap 24. Rule everywhere: trim `.whitespacesAndNewlines` (Swift) / `String.trim()` (Dart), store the trimmed text, count the trimmed text. Text is expected precomposed (NFC); NFD text would count by grapheme in Swift and by code point in Dart, so the catalog test also asserts the strings are NFC-stable (Hangul syllables only, no jamo) and the native bound stays looser than the catalog bound.
- Squat: `preparationLabel: '숨 들이쉬기 준비'`, `preparationGuidance: '준비'`. Visible label is only shown on the session screen as `currentPhaseLabel` (native echoes `displayName`) and in tests; nothing else uses it (`grep` confirmed: lib/exercise.dart, test/build_plan_test.dart:76, test/exercise_test.dart:83 → update both tests).
- `ExerciseSessionConfiguration`: add `guidanceCueEnabled` (ctor default `true`), `fromMap` (`v is bool ? v : true` — the migration: absent key on existing installs = ON), `toMap`, `copyWith`, `withPhaseBeats`.

**Final strings** (spoken = displayName except squat prep):
| exercise | phase 1 | phase 2 | phase 3 |
|---|---|---|---|
| chestPress | 밀기 | 돌아오기 | |
| latPulldown | 당기기 | 돌아오기 | |
| shoulderPress | 밀어올리기 | 내려오기 | |
| legPress | 밀기 | 돌아오기 | |
| legCurl | 다리 접기 | 다리 펴기 | |
| bicepCurl | 팔 접기 | 팔 내리기 | |
| squat | 준비 (label 숨 들이쉬기 준비) | 내려가기 | 올라오기 |

**lib/session_plan.dart**: `WorkoutPhase.guidanceText` (String; toMap/fromMap, fromMap default `''`); `SessionPlan.guidanceCueEnabled` (toMap/fromMap, fromMap default `true`); `buildPlan` passes `phase.guidanceText` and `cfg.guidanceCueEnabled`. No exercise branching. Preview plans keep the toggle.

**lib/ui/settings_screen.dart**: after the 호흡 안내 `_ToggleSetting` (+ `SizedBox(height: 12)`), add `_ToggleSetting(label: '동작 안내', helper: '동작이 바뀔 때 "내려가기"처럼 짧게 말로 알려드려요.', value: config.guidanceCueEnabled, enabled: !busy, onChange → copyWith(guidanceCueEnabled: v))`. The ratio summary (`3 : 1 · 1회 6.0초`) is untouched.

**lib/ui/session_screen.dart**: no change. The phase label is not a live region (liveRegion is only on error/unsupported cards), so VoiceOver/TalkBack does not re-announce the phase and no double voice occurs; the existing helper `…에 맞춰 호흡하세요` stays.

## 3. Native (ios/Runner/AppDelegate.swift)

**Validation (`SessionTimeline.validatePlan`)** — new constants `guidanceMaxChars = 24` (Dart catalog test caps at 20 runes, never looser).
- `phases[].guidanceText`: optional; missing/null/blank-after-trim → `""` (no cue for that phase); non-String → `.invalid("guidanceText")`; > 24 Characters of the trimmed text (the trimmed text is what is stored; Swift `Character` count, same unit as the Dart catalog's `runes.length` cap of 20) → `.invalid("guidanceText")` (rejected, never truncated). Plan rejection follows the existing error path (`planErrorMessage`, session not started, logged `os_log` error).
- `guidanceCueEnabled`: optional Boolean, missing → `true`; non-Boolean → `.invalid("guidanceCueEnabled")`.
- `WorkoutPhase`/`DecodedPlan` get `guidanceText` / `guidanceCueEnabled`. Constructor defaults (so existing direct constructors and memberwise inits keep compiling): Dart `WorkoutPhase({..., this.guidanceText = ''})`, `SessionPlan({..., this.guidanceCueEnabled = true})` (test/session_timeline_test.dart:113 untouched); Swift `WorkoutPhase.guidanceText: String = ""` and `DecodedPlan.guidanceCueEnabled: Bool = true` as defaulted stored properties/init parameters so RunnerTests.swift:321-324 compiles unchanged. Default policy across layers: `guidanceCueEnabled` absent = true everywhere (Dart `SessionPlan.fromMap`, native, settings), deliberately unlike `breathingCueEnabled` (fromMap false at session_plan.dart:133), because the product default is ON and the native side is the authority on defaults.
- `validatedSettings`: add `"guidanceCueEnabled": values[...] as? Bool ?? true` (otherwise native drops the key on save — must not be forgotten). Existing `workoutConfig` UserDefaults without the key → true.

**Android stub (WorkoutService.kt)**: `loadSettings` adds `"guidanceCueEnabled" to prefs.getBoolean("guidanceCueEnabled", true)`; `saveSettings` adds `edit.putBoolean("guidanceCueEnabled", values["guidanceCueEnabled"] as? Boolean ?: true)`. Nothing else (stub reports unsupported).

**Engine hook (`enterPhase`)**, after `emit()`, next to the breathing cue and before the metronome tick (all synchronous and independent, so breathing sound and guidance request happen in the same main-thread turn):
```
if plan.guidanceCueEnabled, !phase.guidanceText.isEmpty {
  voice.guidance.cue(phase.guidanceText, ticket: currentTicket /*captured after arm*/,
                     isStillValid: { [weak self] t in self?.guidanceStillValid(t) ?? false })
} else { voice.guidance.phaseBegan() }   // drops pending, interrupts a stale guidance utterance
```
**Pure rule (testable)**: `SessionTimeline.guidanceStillValid(ticket: StageTicket, current: StageTicket, isPhaseState: Bool, remainingNs: Int64, minRemainingNs: UInt64 = 300_000_000) -> Bool` returns `ticket == current && isPhaseState && remainingNs >= Int64(minRemainingNs)`. The engine's `guidanceStillValid(t)` is a thin private method that only gathers inputs and calls it. The only live read of the armed segment is `clock.position(nowNs:)` (the segment is confined to the clock queue; the engine keeps no `segmentEndNs`):
```swift
private func guidanceStillValid(_ t: StageTicket) -> Bool {
  let nowNs = DispatchTime.now().uptimeNanoseconds
  guard let pos = clock.position(nowNs: nowNs) else { return false }
  let remaining = pos.segment.endNs >= nowNs
    ? Int64(clamping: pos.segment.endNs - nowNs) : 0   // never negative, no UInt64 underflow
  let inPhase = state == .breathingPreparation || state == .firstPhase || state == .secondPhase
  return SessionTimeline.guidanceStillValid(ticket: t, current: currentTicket,
                                            isPhaseState: inPhase, remainingNs: remaining)
}
```
`isPhaseState` is exactly those three states; `.paused`, `.repCompleted`, transition/countdown/idle states are false. Pure-function tests cover each state value. Ticket = existing generation + segment token (any phase change, pause, resume or stop bumps them).

`handlePhaseElapsed` is unchanged: `repCount += 1; emit(); voice.speakRepCount(); enterPhase(next)`, so "rep first, then next cue" is the call order. Because `WorkoutEngine` is a private final class owning a concrete `VoiceGuide` (not injectable) and we add no sink protocol (rejected as refactor beyond scope), this ordering and the `else phaseBegan()` branch are verified by code review of those three lines plus the manual device check (AC 11); the behaviour that depends on order (rep priority, pending promotion/drop) is unit-tested at the `GuidanceSpeaker` level.

**GuidanceSpeaker (new, main-confined, pure of UIKit)** — protocol `SpeechOutput: ReminderSpeechOutput { func speakTracked(_ text: String, rate: Float) -> AnyObject? }` (it refines the existing `ReminderSpeechOutput`, which already declares `stopImmediately()` and which `VoiceGuide` already implements, so only `speakTracked` is new; VoiceGuide conforms by delegating to its existing private `speak`, which flushes first and returns `AVSpeechUtterance?`; a nil return means nothing was spoken and `current` stays nil; tests use a fake). Wiring: `VoiceGuide` gets `lazy var guidance = GuidanceSpeaker(output: self, now: { DispatchTime.now().uptimeNanoseconds })` (same place and style as its `reminder` member); tests construct `GuidanceSpeaker(output: fake, now: { fakeNs })` with a mutable fake clock. State: `current: (handle, kind: rep|guidance, startedNs)?`, `pending: (text, ticket, isStillValid)?`. Only rep and guidance utterances are tracked; countdown speech is not (the ≥ 1 s transition before phase 1 already separates it, see (d)).
- `cue(...)`:
  - If `current.kind == .rep && now - startedNs > 3 s` (a didFinish was lost): `current = nil`, `stopImmediately()`; then fall through as if idle, but run `isStillValid(ticket)` first and drop if false.
  - `current == nil` → speak now (after the validity check above only on the lost-callback path; on the normal path the ticket was captured in the same turn).
  - `current.kind == .guidance` (previous cue, necessarily stale since a new phase began) → `stopImmediately()`, `current = (new handle, .guidance, now)`, speak new (interrupts guidance only).
  - `current.kind == .rep` (≤ 3 s old) → `pending = this` (replaces any older pending); no flush.
- `phaseBegan()` (a phase started with no cue to speak: toggle OFF or blank text): `pending = nil`; `if current?.kind == .guidance { current = nil; output.stopImmediately() }`. A `.rep` utterance is never touched. It guarantees a stale cue of the previous phase does not play over a cue-less phase and that a pending cue cannot be promoted into it. Idempotent and a no-op when idle.
- `repStarted(handle)`: called by `speakRepCount` with the `AVSpeechUtterance` that `VoiceGuide.speak()` now returns (`speakRepCount` takes the `AVSpeechUtterance?` that `speak` already returns, discardable today, and passes it on when non-nil; its flush-then-speak behaviour is unchanged). Sets `pending = nil`, `current = (handle, .rep, now)`. Rep therefore interrupts any in-progress cue (rep never waits).
- Delegate routing: `AVSpeechSynthesizerDelegate.didFinish` and `didCancel` in `VoiceGuide` (currently forwarding only to `reminder`, ~lines 1507-1513) each add a main-hopped call to `guidance.didFinish(utterance)` / `guidance.didCancel(utterance)` alongside the existing reminder call. Behaviour: (`didFinish`/`didCancel`, hopped to main as now) if `handle === current.handle` → `current = nil`, then if `pending` exists: take it, and speak only if `isStillValid(ticket)`; otherwise drop. Non-matching handles (flush artefacts of an older utterance, reminder utterances) are ignored.
- `reset()` (called from `VoiceGuide.stopSpeaking()`, i.e. `teardownAudio` on stop/pause/fail/start pre-clean): clears `current` and `pending` FIRST, then the existing `reminder.stop()` flush. Late callbacks then match nothing.
- Callbacks never touch engine state; the only thing a callback can do is start an utterance after re-validation. There is no timer, no completion estimate, no watchdog needed: a lost didFinish costs at most 3 s of cues (the 3 s rule runs inside `cue()` only, so cues requested within 3 s of the rep stay pending, each replacing the previous; the first `cue()` after 3 s, the next `repStarted`, or `reset` re-baselines `current`).
- Guidance utterance: ko-KR voice, rate 0.5 (same constant as counts), volume 1, no pre/post delay. If `AVSpeechSynthesisVoice(language:"ko-KR")` is nil, `cue()` is a no-op (same guard the other speech uses; the existing `hasKoreanVoice` start check is unchanged and still blocks the session before this matters).

**ReminderSpeaker safety**: its `index(of:)` is `===` on its own handles, so guidance handles are ignored by `didStart/didProgress/didFinish/didCancel`. Guidance can only be requested from `enterPhase`, which runs after the last reminder utterance finished and ≥ 1 s of transition (`transitionMs` ≥ 200 ms floor, app policy 1 s), so a guidance speak never coexists with reminder playback; this rests on that ≥ 200 ms transition and the last-utterance rule alone (`reminder.stop()` does not touch guidance; `guidance.reset()` is only reached through `VoiceGuide.stopSpeaking()`). The reminder's completion rule is untouched.

## 4. Open decisions resolved

**(a) Overlap policy: priority + validated queue, bounded.** Rep count > cue. A cue never delays or interrupts a rep utterance; it waits for its didFinish and starts only if still valid (same phase/ticket, ≥ 300 ms of phase left), else is dropped. A newer cue interrupts only an older cue. The clock is never touched. Estimates (to be measured on device, M1): cue 0.4–1.0 s; rep ordinals are NOT uniform: `VoiceGuide.ordinal` speaks 하나…스물 (순우리말) then Sino-Korean above 20, so "하나/둘/셋/넷" ≈ 0.5 s but 열여덟/열일곱/열아홉/열여섯/열다섯/여덟/일곱 and "이십일" are assumed ≈ 1.0 s (L = long ordinal). Tables use R = rep utterance length (0.5 s short, 1.0 s long).

| scenario (interval, pattern) | what happens at rep boundary T | audible outcome |
|---|---|---|
| 2.0 s, 5:5 (phase 10 s) | rep "하나" T..T+0.5, cue starts T+0.5 (phase left 9.5 s) | all audible, cue ≈0.5 s late |
| 1.0 s, chestPress 1:2 | phase1 = 1 s: 하나 T..0.5, "밀기" 0.5..0.9 | all audible; "밀어올리기"-length cue (0.9 s) would be cut at T+1.0 by the next cue |
| 1.0 s, squat 3:1 | ascend 1 s ends at T: "올라오기" (0.8 s) done; 하나, then "준비" (prep 2 s) at T+0.5 | all audible |
| 0.5 s, non-squat 1:1 (each phase 0.5 s; A starts t=0, B (rep-completing) t=0.5, rep ends t=1.0) | t=0: cue A starts. t=0.5: cue B interrupts A (A clipped to 0.5 s). t=1.0: "하나" interrupts B, then A' (requested same turn) goes pending behind "하나". "하나" ends ≈1.5. At 1.5 phase A' ends and B' is requested; either order of the didFinish main hop and the clock event is acceptable: A' has ≈0 ms left and is dropped, B' is spoken only if ≥ 300 ms of its phase remain | rep count always audible; A' never heard, B clipped. Documented degradation, not a bug |
| 0.5 s, squat 1:1 (prep 2.0 s, descend 0.5, ascend 0.5; cycle 3.0 s; prep starts t=0) | t=0 "준비" starts (2 s phase, fully audible). t=2.0 "내려가기" starts, t=2.5 "올라오기" interrupts it (clipped to 0.5 s). t=3.0 rep ends: "하나" interrupts "올라오기" (clipped to 0.5 s); next "준비" pending, promoted at ≈3.5 with 1.5 s of its 2 s phase left (valid, ≈0.5 s late) | rep audible, "준비" audible but 0.5 s late, 내려가기/올라오기 partly heard each rep. Documented degradation |
| 1.0 s, chestPress 1:2, L ordinal (count ≥ ~열, R = 1.0 s; phase1 = 1.0 s, phase2 = 2.0 s; rep completes at end of phase2 at T) | "하나"-class rep T..T+1.0; first-phase cue (밀기) is pending for the new phase1 (T..T+1.0) and is promoted at T+1.0 with 0 ms left | cue DROPPED (< 300 ms left). Expected from count ≈ 열 (R ≈ 1.0 s) through 스물 and beyond (이십일 …): the first-phase cue is silent on those reps; the breathing sound still marks the phase and the second-phase cue (돌아오기, 2 s phase) is fully heard. Short ordinals (R ≈ 0.5 s) 하나..아홉, 열: cue heard at T+0.5 for ≈0.4 s |
| 1.0 s, 1:1 (both phases 1.0 s), L ordinal | rep at T..T+1.0 swallows the whole first phase | first-phase cue dropped on long-ordinal reps; second-phase cue fully heard (starts at phase start, nothing pending) |
| 0.5 s, any pattern, L ordinal | rep T..T+1.0 spans 2 phases | at least the first two phases after a rep have no cue on long-ordinal reps (pending replaced/dropped); rep audible. Same degradation class as the 0.5 s rows |
| 2.0 s, 5:5 (best case, phases 10 s) | "하나" T..T+0.5, cue at T+0.5, 9.5 s left | everything audible, cue ≈0.5 s late |
| 2.0 s, squat 5:1 (prep 2.0, descend 10, ascend 2) | ascend 2 s: "올라오기" fully audible, "하나" at T, "준비" at T+0.5 (1.5 s left) | everything audible |
General rule (covers the whole interval 0.5–2.0 s × ratio 1–5 matrix): any phase shorter than about rep length + cue length (≈1.5 s) loses its cue partly or fully; priority rank is rep > newest cue > older cue. Phases ≥ 1.5 s hear their cue fully. The only rep-boundary lateness is the wait for "하나" (≈0.5 s), which is the accepted resolution of FR-4 (both start together) vs FR-6 (cue after "하나"): the breathing sound and the cue start together everywhere except right after a rep, where the cue yields to the rep count.
Default-case note: the default 1:2 pattern at 1.0 s has a 1.0 s first phase. With a short ordinal ("하나", ~0.5 s) the cue starts at ~0.5 s, so longer cues (다리 접기, 밀어올리기, 팔 접기) are expected to be clipped by the next cue every rep. This is the expected default outcome, not a defect. With long ordinals the first-phase cue is dropped entirely (rows above); this is the reason for the numeric criterion below. Device-check decision rules (stated up front): measure the actual spoken length of those three cues at 1.0 s; if any is cut by more than 30% (audible portion < 70% of its length), shorten the wording in the catalog data (e.g. 접기 / 밀기) in a follow-up; no engine change.

**Rep-length criterion (M1, numeric, chosen fallback).** M1 measures the spoken duration of ordinals 1..20 and one Sino-Korean number (이십일) with the real ko-KR voice at rate 0.5 (stopwatch on a screen recording or `didStart`→`didFinish` timestamps logged in a debug build). Pass criterion: at the default 1.0 s interval with the default 1:2 pattern, the first-phase cue is audible (promoted with ≥ 300 ms left) on at least 75% of reps over counts 1..20, which holds when at most 5 of the 20 ordinals are longer than ≈ 0.7 s (phase1 1.0 s − 0.3 s minimum remaining). If it fails, the single chosen fallback is: raise the shared rep-count speech rate constant (the `rate: 0.5` in `speakRepCount`, only that call and the guidance rate, set to 0.58, one-line change) and re-measure once; `minRemaining` stays 300 ms (lowering it would only let a cue start that cannot be understood), and no engine/GuidanceSpeaker change is made. If 0.58 still fails, the shortfall is accepted and recorded in the notes (breathing sound still marks every phase). M1 also records the start offset between the breathing AVAudioPlayer start and the speech start (expected 100–300 ms synthesizer latency; "parallel" is accepted when both are requested in the same main-thread turn and the measured offset is ≤ 300 ms).

The cutoff is intentional: a clipped or dropped cue is better than a late one; the rep number and the clock are never compromised. Pause/resume near T: see (c).

**(b) TTS.** Wording is data → AVSpeechSynthesizer. The session is `.playback` + `.mixWithOthers` and the synthesizer keeps `usesApplicationAudioSession = true` (default); countdown/rep speech already plays alongside AVAudioPlayer ticks in this setup. We add no `duckOthers`/`interruptSpokenAudio…` option and do not touch keep-alive. Not verifiable here (needs a device): that breathing sound is not attenuated while speaking, and background/locked behaviour. AC 14 is a manual device check; if it fails, skipping cues while breathing is ON is not acceptable (violates the parallel requirement), so the fallback is pre-rendered short cue assets played through AVAudioPlayer (a new design iteration).

**(c) Lifecycle.** Stop/fail/start pre-clean → `teardownAudio` → `voice.stopSpeaking()` → `guidance.reset()` then flush; generation/segment bump invalidates tickets, so a late didFinish cannot promote a pending cue. Pause: same teardown (silences immediately). Resume mid-phase: no cue replay (matches "no cue re-fire" for breathing and avoids announcing a phase name mid-beat); resume from `repCompleted` goes through `enterPhase`, so the next phase's cue speaks normally. Audio interruption/route events already call `pause()`.

**(d) First phase.** (Timing note: the countdown utterance "일" is untracked and `speak()` flushes unconditionally, so the first cue would cut it if the transition were near its 200 ms native floor; this is safe only because app policy is a 1 s transition. Do not shorten the transition without revisiting this.) Yes, `enterPhase(0)` speaks its cue. It follows ≥ 1 s of transition after the countdown's "1" (and after the reminder's last didFinish + transition), so no overlap. Squat's first cue is "준비" (2 s phase).

**(e) Accessibility**: unchanged (see §2).

**(f)** Summary untouched.

## 5. Error handling
| failure | class | caller sees | log |
|---|---|---|---|
| `guidanceText` wrong type / > 24 chars | fatal for the plan | `validatePlan` → `.invalid`, start rejected with `planErrorMessage` | os_log error (existing path) |
| `guidanceCueEnabled` non-Boolean | fatal for the plan | same | same |
| blank/missing text | recoverable | that phase has no cue | none |
| no ko-KR voice at cue time | recoverable | cue skipped | none (start-time guard already reports) |
| synthesizer cancels/finishes unexpectedly | recoverable | at most one cue lost | none |
| lost didFinish after rep | recoverable | at most 3 s of cues lost (about 3 cues at 0.5 s / 1:1), then the 3 s rule re-baselines | none |
Settings: absent/invalid `guidanceCueEnabled` → true (Dart fromMap, native validatedSettings, Android getBoolean default).

## 6. Invariants and ownership
- Phase advance/rep count only in `handlePhaseElapsed` (engine, unchanged). Guidance owns no state that the engine reads.
- "Cue never late": enforced natively by `GuidanceSpeaker` + `guidanceStillValid` at start time (only the native side knows real timing). Text length: Dart catalog test (author-time) + native validation (trust boundary).
- Exercise-agnostic: engine/GuidanceSpeaker carry no exercise ids.

## 7. Test strategy
- Dart unit: `exercise_test` (all 7 phases have non-blank guidanceText ≤ 20; squat prep label/guidance; squat spoken list), `build_plan_test` (copies guidance, flag from config incl. preview), `session_plan_test` (toMap keys incl. `guidanceText`/`guidanceCueEnabled`, round trip; update the expected key lists at lines ~260), `workout_test` (default true, absent key → true, round trip, copyWith keeps other fields; update key list ~275), settings widget test (toggle exists right after 호흡 안내, changes only that field), `reminder_mode_test` unaffected.
- Swift RunnerTests (pure/fake): `validatePlan` guidance cases (AC 6); `GuidanceSpeaker` with a fake `SpeechOutput` and fake clock: `phaseBegan` with `.rep` current leaves it untouched, clears pending, and stops/clears a `.guidance` current; idle→speak; guidance→guidance interrupts; rep current → pending, promoted on rep didFinish when valid, dropped when invalid/ticket stale; repStarted clears pending and replaces guidance; reset then late didFinish speaks nothing; foreign handle ignored; ReminderSpeaker ignores guidance handles and existing last-utterance tests stay green. `SessionTimeline.guidanceStillValid` pure-function tests: ticket mismatch → false; non-phase state → false; remaining 299 ms → false, 300 ms → true; matching and long remaining → true. Also `GuidanceSpeaker`: `.rep` current older than 3 s is cleared, flushed, re-validated, then spoken (or dropped if invalid); `startedNs` driven by an injected clock closure. Engine-level ordering (rep call before cue call, `else phaseBegan()`) is not automatable (private, non-injectable engine); covered by code review plus the manual device check.
- Manual (device, named step M1, referenced by the ACs): the four toggle combinations; cue+breathing+tick concurrent; locked screen; fastest settings (0.5 s, 1:1) rep count audible; cue-length measurement at 1.0 s and the rep-ordinal length criterion (counts 1..20, 이십일) per §4(a), plus breathing/speech start offset; pause/resume/stop silence.
- Verify: `fvm flutter analyze`, `fvm flutter test`, `xcodebuild test` for RunnerTests if available, Android compile.

## 8. Files touched
lib/exercise.dart, lib/session_plan.dart, lib/ui/settings_screen.dart, ios/Runner/AppDelegate.swift, android/.../WorkoutService.kt, test/{exercise,build_plan,session_plan,workout}_test.dart, settings widget test (existing file that covers settings), ios/RunnerTests/RunnerTests.swift.

## 9. Responses to design review
Iteration 4 (current review):
1. MEDIUM — Addressed: `phaseBegan()` specified (pending cleared, only `.guidance` current stopped, `.rep` never touched), `lazy var guidance` wiring with injected clock stated, tests added (§7).
2. MEDIUM — Addressed: false "phases ≥ 2.5 s" row replaced by explicit squat 0.5 s 1:1 timeline, long-phase best case, squat 5:1 row and a general rule with priority ranking (§4a).
3. NIT — Addressed: race stated as order-independent.
4. NIT — Addressed: "at most 3 s of cues" in §3 and §5.
5. NIT — Addressed: `SpeechOutput` refines `ReminderSpeechOutput`, adds only `speakTracked`.
6. NIT — Addressed: trim character set and NFC expectation stated.
Iteration 3 (current review):
1. MEDIUM — Addressed: engine method specified with `clock.position(nowNs:)`, clamped Int64 remaining, `isPhaseState` defined (§3).
2. NIT — Addressed: `speakTracked(_:rate:) -> AnyObject?`, nil = nothing spoken.
3. NIT — Addressed: `runes.length` everywhere; trim, store and count trimmed text.
4. NIT — Addressed: default-case clipping documented with a 30% decision rule and device measurement step.
5. NIT — Addressed: engine-level ordering is the named manual step M1; requirements AC 8-11 now say "verified by code review + M1".

Earlier iteration:
1. MEDIUM (testability) — Addressed: validity rule extracted to pure `SessionTimeline.guidanceStillValid` with unit tests; "if injectable" hedge removed; engine ordering explicitly verified by code review + manual check (sink protocol rejected as out-of-scope refactor).
2. MEDIUM (GuidanceSpeaker contract) — Addressed: `.other` removed (kind = rep|guidance); state stores `startedNs`; 3 s rule defined (clear, flush, re-validate, speak); both delegate call sites listed; `VoiceGuide.speak` returns the utterance to `repStarted`.
3. NIT (table row) — Addressed: 0.5 s / 1:1 row restated with explicit timestamps.
4. NIT (unused overrides) — Addressed: override params removed; only squat's required `preparationGuidance`.
5. NIT (length unit) — Addressed: unit named as Unicode characters (Dart runes / Swift Character), caps 20 catalog / 24 native; AC 6 should use the same wording.

Iteration 5 (current review, design-review.md):
1. MEDIUM — Addressed: long-ordinal rows added to the §4a table with expected outcome (first-phase cue dropped from about count 열 at 1.0 s 1:2); M1 now measures ordinals 1..20 + 이십일 with a numeric criterion (≥ 75% of reps 1..20 hear the first-phase cue at 1.0 s 1:2) and one chosen fallback (raise rep/guidance rate to 0.58, re-measure once, else accept).
2. NIT — Addressed: constructor defaults for Dart/Swift types and cross-layer default policy stated (§2, §3).
3. NIT — Addressed: reminder/guidance coexistence wording corrected (§3).
4. NIT — Addressed: countdown "일" dependence on the 1 s transition noted in (d).


---

## 10. Open design-review findings carried into implementation (orchestrator addendum)

The design loop was closed after round 5 by the orchestrator (user asked for faster delivery). The final review
(`design-review.md` / `design-review.json`, verdict CHANGES_REQUESTED: 1 MEDIUM, 4 NIT) contains only implementation-level
fixes. They are BINDING for the planner and coder, and the final code reviewer must verify each one:

1. MEDIUM: Swift `let` properties with defaults are excluded from the synthesized memberwise init, so `validatePlan`
   could not set `guidanceText` / `guidanceCueEnabled`. Fix: declare them `var ... = default` and last in
   `WorkoutPhase` / `DecodedPlan` (or write explicit inits), pass them explicitly in `validatePlan`, and add a decode
   round-trip XCTest with `guidanceCueEnabled = false`.
2. NIT: `GuidanceSpeaker.output` must be `private weak var output: SpeechOutput?` like `ReminderSpeaker` (avoid a retain
   cycle with `VoiceGuide`).
3. NIT: name the exact test edits: the settings widget test (`reminder_mode_test.dart` around line 85), the order list in
   `app_test.dart` around line 296, and the `workout_test.dart` edits around lines 22-29 and 274-278.
4. NIT: in §4a the ordinal 열 is classified as both short and long. Mark it borderline and let the M1 device measurement decide.
5. NIT: the M1 fallback raises the existing rep-count speech rate. Record this as an intentional change to the rep voice.

The long-ordinal timing rows in §4a are estimates until the on-device check (M1) measures them; list that as a MANUAL check.
