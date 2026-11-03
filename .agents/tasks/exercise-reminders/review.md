# Per-exercise reminder cues played natively and completed on the last utterance

The single placeholder reminder sentence per exercise is replaced by the verbatim spec §10–16 cues (3 per exercise, 4 for squat), modelled as `ReminderCue { id, text }` on `Exercise`. `buildPlan` ships them as an ordered `reminderMessages` array. The iOS engine queues them as back-to-back `AVSpeechUtterance`s through a new `ReminderSpeaker` and leaves the reminder stage only on the last utterance's real `didFinish`. The old length-derived cap timer is gone. A constant watchdog (30 s with no speech progress, 300 s ceiling) is the only fallback. The session screen shows the cue being spoken with an `n / N` indicator, fed by three new snapshot fields.

Watch for: spec case 36 (screen locked during the reminder) and every by-ear check are recorded as MANUAL — NOT RUN. That covers the §38 "Background에서도 Flow 지속" item and the audible half of case 35. The stop / late-callback guarantees are proven against a harness that reuses the production acceptance rule (likely), not against the private `WorkoutEngine` itself.

**Verdict**: APPROVED

## High-level view

The content lives in data. `lib/exercise.dart` owns the 22 cues, and `verify_cues.py` prints `22/22 identical` against spec.md (I re-ran it: exit 0). A Dart guard test reads `AppDelegate.swift` and fails if any cue text, exercise id or the legacy `reminderVoiceText` key appears there. The Swift validator only bounds count (≤ 8) and length (≤ 120 characters), so a new exercise needs only a catalog entry.

Completion follows spec §9 exactly. `ReminderSpeaker.didFinish` fires `finished` only for the last tracked handle, and the engine accepts it only if its `StageTicket` (generation + segment) still matches and the state is still `.reminder`. The stage sequence after that is unchanged: `startSequence` already produced afterReminder 1 s → countdown → beforeWorkout 1 s, or a single beforeWorkout 1 s when the countdown is 0. The watchdog is a lost-callback safety net with constants that don't depend on the text, so it isn't the estimated timer the spec forbids.

On stop, `stopEverything` bumps generation/segment, cancels the clock and goes through `teardownAudio → voice.stopSpeaking → reminder.stop()`. That clears tracking before it flushes the synthesizer, so the cancel/finish callbacks the flush produces find nothing to act on. Pause tears down the same way, and resume replays the cues from the first one.

Verification holds. I re-ran `fvm flutter analyze` (No issues found) and `fvm flutter test` (121 passed). verification.md records the iOS build, 48 XCTests and Android compile with commands and output lines. The F1–F5 commits map one-to-one to the plan, and F6 holds the evidence. `settings_screen.dart` is absent from every commit and its 2-line user edit is still uncommitted. None of the unrelated task files were committed.

<details>
<summary>Issues (3)</summary>

1. **Background reminder flow unverified** — §38 "Background에서도 Flow 지속" / spec case 36 has no automated or device evidence (correctly recorded as NOT RUN). Run case 36 on a real iPhone before release.
2. **Engine wiring covered only by harness** — the stop / late-`didFinish` XCTest drives `ReminderSpeaker` plus `acceptsReminderCallback` with a hand-bumped ticket, not the real `WorkoutEngine`. Confirm case 35 on device (speech stops, no countdown) along with case 36.
3. **By-ear checks pending** — case 31 timing (1 s gaps, no overlap) and the squat 4-cue → 숨 참기 준비 flow are unmeasured. The simulator run shows only that the stages advance. Do these together with the device pass.

</details>

<details>
<summary>Details</summary>

### §38 completion criteria, one by one

7개 운동별 Reminder 데이터 존재 / 운동별 3~4개 Cue: met (confirmed). `ExerciseRepository` gives each of the 7 exercises `reminders: const [ReminderCue…]`. `exercise_reminders_test.dart` asserts verbatim equality per exercise and in order, 3 each with squat exactly 4, and 22 unique snake_case ids. `verify_cues.py` → `22/22 identical`.

Reminder ON/OFF: met (confirmed). `buildPlan` fills `reminderMessages` only when `reminderEnabled && !isPreview`, otherwise `[]`. Native gates on `reminderEnabled && !isPreview && !reminderMessages.isEmpty`, so an empty list with the flag ON behaves as OFF. Covered in `build_plan_test`, `session_timeline_test` and `testReminderMessagesMissingOrNullIsEmpty`.

Reminder 완료 후 1초 Transition / Countdown 완료 후 1초 Transition / Reminder OFF 시 불필요한 Transition 없음 / Countdown 0초: met (confirmed). `startSequence` is untouched apart from a comment. `session_timeline_test` drives real catalog plans for spec cases 31–34 (afterReminder 1000 / countdown 5000 / beforeWorkout 1000 / `밀기`; no afterReminder when OFF; a single beforeWorkout for cd0). `testReminderCompletionAdvancesToTransition` checks that the last `didFinish` leads to `.afterReminder` (cd5) or `.beforeWorkout` (cd0).

Reminder 중 Stop 지원: met in logic (confirmed in code, likely end-to-end). `stopEverything` → `teardownAudio` → `voice.stopSpeaking()` → `reminder.stop()` clears handles/callbacks and then calls `stopSpeaking(at: .immediate)`. The generation/segment bump makes `accepts(ticket)` false for any closure still in flight. `testStopDuringReminderIgnoresLateCompletion` exercises exactly this order with a fake output. The engine itself is `private` and AVFoundation-bound, so the test can't drive it (Issue 2).

Background에서도 Flow 지속: not evidenced (Issue 1). The design is plausible. Completion comes from synthesizer delegate callbacks on the `.playback` session, and stall detection runs on the existing keep-alive heartbeat rather than the UI, so nothing depends on Flutter being in the foreground. Case 36 was not run, and verification.md says so plainly rather than claiming a pass.

운동별 Reminder가 실행 코드와 분리됨 / 신규 운동 추가 시 Engine 수정 없이 추가: met (confirmed). The Dart guard test asserts that `AppDelegate.swift` contains no cue text and no exercise id. The engine-side `exerciseId` fallback changed from `"chestPress"` to `""` (resolved to the first catalog entry on the Dart side) so that assertion holds. Android is still the compile-only stub that design.md scopes it as, and it holds no reminder text.

### Completion path and the watchdog

```
enterStage(.reminder)
  arm(ceiling 300 s, capOnly)  ── ticket = (generation, segment)
  ReminderSpeaker.play(msgs) ── enqueue u0,u1,u2 (pre/post delay 0)
        didStart(ui)      → cueIndex = i, emit, lastActivity = now
        willSpeakRange    → lastActivity = now
        didFinish(u_last) → accepts(ticket)? → reminderDidFinish → advanceStage(now)
  heartbeat: now − lastActivity > 30 s → watchdog("stalled") → stopSpeaking, advance
  segmentEnd at 300 s              → watchdog("ceiling")   → stopSpeaking, advance
```

The 300 s ceiling and 30 s stall window are constants and don't depend on the text, so the normal path is always the callback. Both watchdog exits are fail-open: the session moves on to the countdown rather than erroring. The `os_log` error line is the only signal that a watchdog fired. The pure functions are tested at the 30 s boundary. Whether a stall ever fires in practice is part of the unrun device check.

`ReminderSpeaker.play` flushes once before it enqueues, and `didCancel` is deliberately ignored. A spontaneous system cancel (for example an audio interruption) therefore surfaces only through the 30 s stall path. In that case the user hears up to 30 s of silence before the countdown, which is worth noticing during the device pass (likely, by design).

### Commit hygiene

F1 `d2334d1`, F2 `14adfb0`, F3 `0948dbb`, F4 `7999c17`, F5 `0e7b18c` and F6 `4fea252` match plan.md's commit list. Committing `verify_cues.py` in F1 follows plan step 1.4. `git log 8ed7189..HEAD -- lib/ui/settings_screen.dart` is empty, and `git diff` still shows the user's 2-line edit there. The pre-existing `ring-review.*` modifications and untracked `i18n/`, `reminder-mode/review.*`, `ring-reverse-review.*` and `scroll-affordance-review.*` stay outside every commit. `__pycache__/` is absent.

</details>

<details>
<summary>File map</summary>

- `lib/exercise.dart` — `ReminderCue`, `Exercise.reminders` / `reminderMessages`, 22 verbatim cues.
- `lib/session_plan.dart` — `reminderMessages` in the plan wire map; snapshot cue fields.
- `lib/ui/session_screen.dart` — cue text and `n / N` body in the reminder layout.
- `ios/Runner/AppDelegate.swift` — `reminderMessages` validation, `StageTicket`, `ReminderSpeaker`, queued utterances, last-`didFinish` completion, watchdog, snapshot fields.
- `ios/RunnerTests/RunnerTests.swift` — `ReminderSpeakerTests`, plan-validation tests.
- `test/*` — cue content and engine-separation guards, plan/timeline/UI tests.
- `.agents/tasks/exercise-reminders/` — `verify_cues.py`, `plan.md`, `verification.md`, `reminder-stage.png`.

Full diff: `git diff 8ed7189..HEAD`.

</details>
