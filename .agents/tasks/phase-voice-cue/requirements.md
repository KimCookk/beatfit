# 동작 안내 (Phase Voice Cue) — Requirements

## Summary
During a session the app speaks a short Korean cue at the start of every phase so a user who is not looking at the screen knows where they are in the cycle. Squat: 준비 → 내려가기 → 올라오기 → 하나 → 준비 …; two-phase exercises: first-phase name → second-phase name → 하나 → first-phase name … A new, separately switchable setting "동작 안내" (default ON) controls it. Applies to all 7 exercises through catalog data; the native engine stays exercise-agnostic.

## Functional Requirements
- FR-1 Every catalog phase carries spoken text (`guidanceText`), shipped to native in `SessionPlan.phases[]`. Wording is data, not code.
- FR-2 New setting `guidanceCueEnabled` (label "동작 안내", default ON), independent of 호흡 안내 and 리마인더. Persisted on iOS and in the Android stub; an existing install without the key reads as ON. Shown in settings directly after 호흡 안내 with the same toggle style.
- FR-3 When ON, the cue is spoken at the start of each phase, including the first phase after its 1 s pre-workout transition. Not spoken in reminder, transition or countdown stages.
- FR-4 When 호흡 안내 is also ON, the breathing sound and the cue start together at phase start; neither waits for the other. All four toggle combinations work. The metronome tick keeps its own schedule.
- FR-5 The cue is fire-and-forget: it never enters time math, never gates phase advance or rep counting. The Phase Clock remains the only source of truth.
- FR-6 The rep count ("하나", "둘" …) is still spoken right after the rep-completing phase ends, before the next phase's cue. The rep count is never swallowed or reordered, and always has priority over cues.
- FR-7 A cue never plays after its phase ended (no stale/late cue over a later phase).
- FR-8 Stop and pause silence the cue immediately; late speech callbacks are ignored. Resume continues at the correct phase without replaying stale cues.
- FR-9 The squat preparation phase is spoken as "준비". Its visible label changes from "숨 참기 준비" (wrong: that phase is the inhale) to "숨 들이쉬기 준비".
- FR-10 Preview ("한 번 미리 듣기") honours the toggle and speaks cues; it does not speak rep counts (unchanged).

## Non-Functional Requirements
- NFR-1 Plan validation bounds the cue text (≤ 24 characters native, ≤ 20 in the Dart catalog); over-long text rejects the plan, never truncated (same style as reminder messages).
- NFR-2 No change to the audio session category/options, the background keep-alive, or the reminder's "last utterance didFinish" completion rule.

## Acceptance Criteria
1. Each of the 7 catalog exercises' phases has non-blank `guidanceText` ≤ 20 Unicode characters (runes); `buildPlan` copies it per phase in template order.
2. Final strings (data): chestPress 밀기/돌아오기; latPulldown 당기기/돌아오기; shoulderPress 밀어올리기/내려오기; legPress 밀기/돌아오기; legCurl 다리 접기/다리 펴기; bicepCurl 팔 접기/팔 내리기; squat 준비/내려가기/올라오기.
3. `ExerciseSessionConfiguration` defaults `guidanceCueEnabled` to true; `fromMap` without the key yields true; non-bool yields true; `toMap`/`copyWith`/`withPhaseBeats` round-trip it.
4. `SessionPlan.toMap` contains `guidanceCueEnabled` and each phase's `guidanceText`; `fromMap` round-trips.
5. Settings screen shows a "동작 안내" toggle immediately after "호흡 안내"; toggling calls `onChange` with `guidanceCueEnabled` changed and no other field changed.
6. Native `validatePlan` accepts a plan with guidance, rejects a `guidanceText` > 24 characters or a non-String value (`.invalid("guidanceText")`), treats missing/blank as "no cue", and rejects a non-Boolean `guidanceCueEnabled`.
7. Native settings load/save persists `guidanceCueEnabled` (default true); Android stub `loadSettings`/`saveSettings` carry the key and compile.
8. With guidance ON at phase start the cue is requested exactly once per phase entry; with OFF never. Breathing cue firing is identical in all four toggle combinations.
9. Rep-completing phase end: rep count is spoken first and the next phase's cue is started only after the rep utterance finished and only if that phase is still current with ≥ 300 ms remaining; otherwise it is dropped.
10. A cue still speaking when the next phase begins is interrupted by the next cue; a rep-count utterance is never interrupted by a cue.
11. After stop/pause no guidance utterance is started or promoted; a late didFinish/didCancel for an old utterance changes nothing.
12. Reminder tests unchanged and green: the reminder still completes only on its last utterance's didFinish, and guidance utterance handles are ignored by `ReminderSpeaker`.
13. `fvm flutter analyze` and `fvm flutter test` pass; the iOS RunnerTests build/pass; Android stub compiles.
14. Manual step M1 (includes: ordinals 1..20 + 이십일 spoken-length measurement; at 1.0 s with 1:2 the first-phase cue is audible on ≥ 75% of reps for counts 1..20, else the single fallback in design §4a applies; breathing/speech start offset ≤ 300 ms) on device (not automatable; also the verification for the engine-level behaviours in AC 8-11, which the coder must additionally confirm by code review of `enterPhase`/`handlePhaseElapsed` because the engine is private and non-injectable): cue is audible together with the breathing sound and metronome, neither muted; works with the screen locked.

## Out of Scope
- Changing the settings summary "3 : 1 · 1회 6.0초" (pending separate decision).
- Visible session-screen changes; user-editable wording UI; additional languages.
- Pre-recorded audio for cues; ducking/muting of other apps' audio.
- Spoken cue on resume mid-phase; cue for reminder/countdown/transition stages.
- Android real engine (stub only).

## Assumptions
- Estimated utterance lengths at rate 0.5 (to be measured on device): rep count 0.4–0.8 s, cues 0.4–1.0 s.
- The "unsupported" Android stub never speaks.
