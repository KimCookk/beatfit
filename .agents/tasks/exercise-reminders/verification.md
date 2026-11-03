# Verification — exercise-reminders

Tested commit: `0e7b18ca197e97f23045b4b7b54e0f09fab6a0fd` (F1–F5 on `main`; F6 adds only this file,
`reminder-stage.png` and the ticked `plan.md`). Toolchain: `fvm` Flutter 3.44.4. Commands run from the
repo root `/Users/kts/Desktop/TigerCompany/Project/rep_breath` unless noted. `lib/ui/settings_screen.dart`
keeps its unrelated uncommitted user edit; it was never staged or reformatted.

## Feature commits

| Feature | Commit |
|---|---|
| F1 | `d2334d1` feat: add ReminderCue model and verbatim spec reminder cues per exercise |
| F2 | `14adfb0` feat: ship ordered reminderMessages in SessionPlan and decode reminder cue snapshot fields |
| F3 | `0948dbb` feat(ios): add ReminderSpeaker, StageTicket and reminder watchdog primitives with XCTests |
| F4 | `7999c17` feat(ios): play reminder cues as queued utterances and complete on last didFinish |
| F5 | `0e7b18c` feat: show current reminder cue and progress on the session screen |

F1 started from uncommitted work left by an aborted earlier run (`ReminderCue`, catalog cues, test
file, `verify_cues.py`). I checked it against design §1.1–1.3 and plan F1, found it correct, and
committed it unchanged once the gate passed.

## Checklist

| # | Check | Command | Result |
|---|---|---|---|
| V1 | Dart format | `fvm dart format --output=none --set-exit-if-changed lib test` | `Formatted 18 files (0 changed)`, exit 0 — PASS |
| V2 | Analyze | `fvm flutter analyze` | `No issues found!` — PASS |
| V3 | Flutter tests | `fvm flutter test` | `+121: All tests passed!` — PASS (details below) |
| V4 | Verbatim spec diff | `python3 .agents/tasks/exercise-reminders/verify_cues.py` | full output: `22/22 identical`, exit 0 — PASS |
| V5 | iOS build | `cd ios && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Debug -sdk iphonesimulator build CODE_SIGNING_ALLOWED=NO` | `** BUILD SUCCEEDED **` — PASS |
| V6 | XCTests | `cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'id=8E39496F-78DB-4BF8-9592-E3A4C56417D2' -only-testing:RunnerTests -parallel-testing-enabled NO` | `Executed 48 tests, with 0 failures`, `** TEST SUCCEEDED **` — PASS (10 ReminderSpeakerTests + 38 SessionTimelineTests) |
| V7 | Android | `cd android && ./gradlew :app:compileDebugKotlin` | `BUILD SUCCESSFUL` — PASS (no Android source change) |
| V8 | Simulator | see below | screenshot `reminder-stage.png` captured — PASS (visual only) |
| V9 | Manual on a real iPhone | design §9.3 | **MANUAL — NOT RUN** |

### V3 coverage (Dart)

- `test/exercise_reminders_test.dart`: all 7 exercises' cues equal spec §10–16 verbatim and in order
  (3 each, squat 4). Ids are snake_case and unique (22). Texts are non-blank, end with `.`, ≤ 120 units.
  `reminderMessages` mirrors the texts and is unmodifiable. None of the 7 old placeholder strings
  appears in `lib/`, `test/` or `ios/` Swift. `AppDelegate.swift` contains no cue text, no exercise id
  and no `reminderVoiceText`.
- SessionPlan cue order: `test/session_plan_test.dart` (exact key set incl. `reminderMessages`, chest
  order, squat 4 round-trip, OFF → key present with `[]`, legacy key ignored, snapshot cue-field decode
  incl. 0/0/null and non-string → null), `test/build_plan_test.dart` (chest/squat order, OFF/preview `[]`),
  `test/workout_test.dart` (method-channel wire map sends the 3 bicep texts; preview sends `[]`).
- Start flow, spec cases 31–34 (`test/session_timeline_test.dart`, real catalog plans): 31 ON/cd5 →
  reminder, afterReminder 1000, countdown 5000, beforeWorkout 1000, first phase `밀기`; 32 OFF/cd5 → no
  afterReminder; 33 ON/cd0 → reminder, beforeWorkout 1000; 34 OFF/cd0 → beforeWorkout 1000; squat ON/cd5
  → same 4 stages then `breathingPreparation`; empty `reminderMessages` with reminder ON acts as OFF.
- UI (`test/reminder_mode_test.dart`, `test/app_test.dart`): cue text + `2 / 3` + name + `자세를 준비하세요`,
  no number/ring; no overflow at textScaler 2.0; the cue node and its ancestors are not live regions
  (`flagsCollection.isLiveRegion`); the fallback without cue fields is unchanged.

### V6 coverage (XCTest, AVFoundation-free)

`ReminderSpeakerTests`: plays all messages in order with one flush; completion only on the last
`didFinish` (duplicate finish/cancel ignored); **reminder completion → transition** (`.afterReminder`
1000 with countdown 5, `.beforeWorkout` 1000 with countdown 0, guarded by the production
`acceptsReminderCallback`); **stop during reminder ignores a late `didFinish`/`didCancel`** (stopCount
2, no `finished`, no advance, stale ticket rejected); the `acceptsReminderCallback` truth table; replay
after stop; single message; empty play is a no-op; progress only for tracked handles; watchdog pure
functions (false at exactly 30 s, true at 30 s + 1 ns, false when now < last) and unit-explicit margins
(review NIT 1). `SessionTimelineTests` (validatePlan `reminderMessages`): missing/null → `[]`, non-array
and non-string element → invalid, trim + drop blanks, 8 ok / 9 invalid, 120 ok / 121 invalid, order of
4 preserved, legacy `reminderVoiceText` ignored, plus the three updated TC9 call sites.

Review NIT 2 (Dart UTF-16 vs Swift `Character` length) is addressed in the `messages(_:_:)` doc
comment in `AppDelegate.swift`.

### V8 simulator run (iOS 26.4, iPhone 17 Pro, `8E39496F-…`, already booted)

- `fvm flutter build ios --simulator --debug --no-codesign` → `✓ Built build/ios/iphonesimulator/Runner.app`;
  `xcrun simctl install …`.
- `simctl` can't tap, and System Events was refused (`osascript에 보조 접근이 허용되지 않습니다 (-1719)`).
  So: I backed up the app's prefs plist and set `workoutConfig.reminderEnabled = YES`,
  `countdownSeconds = 5`. Then I ran `fvm flutter run -d 8E39496F-… -t tmp_sim_drive_main.dart`, a
  temporary uncommitted entrypoint that calls the real `main()` and, after 6 s, sends one synthetic
  pointer down/up on the `운동 시작` button (`SIMDRIVE: tapping at Offset(201.0, 803.0)`).
- `xcrun simctl io … screenshot .agents/tasks/exercise-reminders/reminder-stage.png` → 1206×2622. It
  shows `체스트 프레스`, the cue `손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.`, `2 / 3`,
  `자세를 준비하세요`, and the 일시정지/정지 buttons. There is no number and no ring.
- About 5 s later a second capture (not kept) showed cue 3 `손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고
  생각해주세요.` with `3 / 3`: native advanced the cue on `didStart` of the queued utterances. About 6 s
  after that, a third capture (not kept) showed the workout running (`돌아오기`, rep 10, `1 / 2박`).
  So the session left the reminder stage and continued through the flow. `grep -i watchdog` on the
  `flutter run` log found nothing.
- The app showed 체스트 프레스, not the `legCurl` in the plist. The app's in-memory/cached settings won
  over the plist edit for that key, but `reminderEnabled` took effect. This run does **not** measure
  the 1 s transition timings or the audio. Those are covered by the tests above and the manual checks
  below.
- Cleanup: stopped `flutter run`, restored the original prefs plist (re-read: `reminderEnabled => false`,
  `countdownSeconds => 2`, `exerciseId => legCurl`), deleted the temp entrypoint and the extra captures.

### V9 manual (real iPhone) — MANUAL — NOT RUN

- #31 by ear (3 chest sentences back to back, ~1 s, 오…일, ~1 s, 밀기 with metronome, no overlap): NOT RUN.
- #35 stop during sentence 2 (speech stops at once, nothing further plays): NOT RUN on device
  (automated logic covered by XCTest `testStopDuringReminderIgnoresLateCompletion`).
- **#36 screen locked / background during the reminder: NOT RUN.**
- Squat 4 sentences → 숨 참기 준비 → 내려가기 by ear: NOT RUN.
- Console has no `reminder watchdog fired` on a real device: NOT RUN (only the simulator log was checked, see V8).

## Final status
- 2026-11-03: review **APPROVED** (`review.json` / `review.md`). Automated checks V1–V8 recorded above.
- V9 (real iPhone) remains **MANUAL — NOT RUN**, including spec case 36 and all audible checks; run before release.

## Follow-up: gap between reminder cues (user request)
- User feedback from device testing: reminder sentences played back to back; they asked for a short
  pause between sentences. This deliberately overrides spec §8 ("no extra delay between sentences").
- Change: internal constant `SessionTimeline.reminderCueGapSeconds = 0.8` (ios/Runner/AppDelegate.swift,
  next to the other reminder bounds). Not user-exposed, not in SessionPlan or settings.
- `ReminderSpeaker.play` sets `postUtteranceDelay = 0.8` on every cue except the last (last = 0), so
  the last cue's didFinish → 1 s transition timing is unchanged. Apple documents postUtteranceDelay as the
  wait after an utterance before the next queued one starts. Whether didFinish for that utterance fires
  before or after the wait is not documented, so the last cue is excluded on purpose.
- Completion is still the last utterance's real didFinish. Stop/flush and the ticket guard are unchanged.
  The `n / N` index still advances on the next cue's didStart, which comes after the gap.
- Stall watchdog: the gap (0.8 s) is far below 30 s, and didStart/didFinish of tracked cues refresh
  lastActivity too (via `progressed`), not just willSpeakRange.
- Pause/resume unchanged (resume replays from the first cue). Android unchanged: no shared contract changed.
- XCTests: `testGapOnEveryCueExceptLast`, `testSingleCueHasNoGap`.
- Audible check of the gap on device: MANUAL — NOT RUN.
