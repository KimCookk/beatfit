# Implementation Plan — exercise-reminders

Source of truth, in priority order: `spec.md` (authoritative) > `design.md` (APPROVED, iteration 3) >
`requirements.md`. Where requirements.md and design.md differ, follow design.md ("Supersedes
requirements.md" table). In particular: **do not implement `reminderCapMs`** or any length-derived
duration, **reject, never truncate** over-long/too-many messages, and use the AVFoundation-free
`ReminderSpeaker` (no `speakReminder`/`reminderUtterance`).

Repo root (all paths below are absolute): `/Users/kts/Desktop/TigerCompany/Project/rep_breath`
(below abbreviated `R` only inside this note; every item spells out the full path).
Baseline: `main` @ `8ed7189`. Toolchain: `fvm` with Flutter 3.44.4 (`.fvmrc`).

## Ground rules for every item

- Work on `main`, commit locally after each feature (F1–F6) with the message given. **Never push.**
- Stage files by explicit path only. **Never stage `lib/ui/settings_screen.dart`** (pre-existing
  uncommitted user edit; do not touch it), nor the unrelated untracked/modified files under
  `.agents/tasks/` (`ring-review.*`, `i18n/`, `reminder-mode/review.*`, `ring-reverse-review.*`,
  `scroll-affordance-review.json`).
- Each commit must leave Dart (`fvm flutter analyze` + `fvm flutter test`) and iOS (`xcodebuild ...
  build`) compiling and green. The order below is chosen so that is true at every step.
- Do not retype the Korean cue sentences. Extract them from `spec.md` §10–16 with the script in
  item 1.1 and paste.
- New/edited Swift comments must not name any exercise or quote any cue (design §5.7; the guard
  test in item 4.6 scans comments too).
- No `hasFlag` / `SemanticsFlag` in Dart tests (deprecated → analyze fails). Use
  `getSemanticsData().flagsCollection.isLiveRegion`.
- Standard Dart gate (referred to below as **DART GATE**):
  ```sh
  cd /Users/kts/Desktop/TigerCompany/Project/rep_breath
  fvm dart format --output=none --set-exit-if-changed lib test   # exit 0
  fvm flutter analyze                                            # "No issues found!"
  fvm flutter test                                               # "All tests passed!"
  ```
- Standard iOS gate (**IOS GATE**):
  ```sh
  cd /Users/kts/Desktop/TigerCompany/Project/rep_breath/ios
  xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Debug -sdk iphonesimulator build CODE_SIGNING_ALLOWED=NO   # ** BUILD SUCCEEDED **
  xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'id=8E39496F-78DB-4BF8-9592-E3A4C56417D2' -only-testing:RunnerTests -parallel-testing-enabled NO   # ** TEST SUCCEEDED **
  ```
  (If `xcodebuild test` needs the Flutter build artefacts, run `fvm flutter build ios --simulator --debug --no-codesign` once first from the repo root.)

---

## F1 — Data model + verbatim cues (additive)

Commit: `feat: add ReminderCue model and verbatim spec reminder cues per exercise`

- [x] 1.1 Create the spec-extraction / diff script (one-off tool, task artifact, not a Dart test).
      Python 3 script that reads `spec.md` from `# 10.` up to `# 17.`, takes lines matching
      `^[1-4]\. ` that follow each `Reminder:` / `Reminder (4문장):` line, strips the `N. ` prefix,
      and (a) with `--emit` prints them grouped per section as Dart `ReminderCue(id: ..., text: '...')`
      literal text for pasting; (b) by default parses every `text: '...'` literal inside
      `ReminderCue(` in `lib/exercise.dart` in file order and compares byte-for-byte, printing each
      mismatching pair with its index, then `N/22 identical`; exit 0 only when output is exactly
      `22/22 identical`.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/.agents/tasks/exercise-reminders/verify_cues.py
      Verify: `python3 /Users/kts/Desktop/TigerCompany/Project/rep_breath/.agents/tasks/exercise-reminders/verify_cues.py --emit`
      prints 22 sentences (3,3,3,3,3,3,4) whose text matches design §1.3 table; default mode
      currently reports `0/22 identical` and exits non-zero (no cues yet).

- [x] 1.2 Add `ReminderCue` and `Exercise.reminders` to the content model, keeping `reminderText`
      for now (it is removed in F2 so this commit stays buildable).
      - Add `@immutable class ReminderCue { const ReminderCue({required this.id, required this.text}); final String id; final String text; ==, hashCode (Object.hash), toString 'ReminderCue($id)' }`
        next to `ExercisePhase`, with the doc comment from design §1.1.
      - In `Exercise` add `this.reminders = const <ReminderCue>[]` / `final List<ReminderCue> reminders;`
        and the getter `List<String> get reminderMessages => List.unmodifiable([for (final c in reminders) c.text]);`.
      - In each of the 7 `ExerciseRepository.items` entries add `reminders: const [ReminderCue(...), ...]`
        with exactly the ids and texts of design §1.3 (ids: `chest_press_back_on_pad`,
        `chest_press_wrist_elbow_line`, `chest_press_elbow_push_wall`, `lat_pulldown_setup_chest`,
        `lat_pulldown_shoulders_down`, `lat_pulldown_elbows_down`, `shoulder_press_brace_core`,
        `shoulder_press_ribs_down`, `shoulder_press_push_ceiling`, `leg_press_hips_on_pad`,
        `leg_press_feet_knees`, `leg_press_push_plate`, `leg_curl_knee_axis`, `leg_curl_hips_down`,
        `leg_curl_heels_to_glutes`, `bicep_curl_elbows_fixed`, `bicep_curl_wrist_neutral`,
        `bicep_curl_forearm_curl`, `squat_foot_pressure`, `squat_bracing`, `squat_knee_direction`,
        `squat_head_up`), texts pasted from the item 1.1 `--emit` output. Keep exercise ids
        camelCase, display names and phase labels unchanged.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/exercise.dart
      Verify: `python3 .../verify_cues.py` → exactly `22/22 identical`, exit 0; `fvm flutter analyze` clean.

- [x] 1.3 Add the catalog content tests (design §9.1 items 1–2; items 3–4 come in F4 once the old
      strings are gone everywhere).
      - Literal expected map `exerciseId → List<(String, String)>` (the 22 rows, texts pasted from
        the script output). Assert `ExerciseRepository.byId(id).reminders` `==`
        `[for (final (i, t) in expected[id]!) ReminderCue(id: i, text: t)]` for all 7, in order.
      - Shape: every exercise 3..4 cues; `squat` exactly 4, the other six exactly 3; ids match
        `^[a-z]+(_[a-z]+)+$` and are unique across the catalog; each text non-blank, ends with `.`,
        `length <= 120`; `reminderMessages` equals `reminders.map((c) => c.text).toList()` and
        `reminderMessages.add('x')` throws `UnsupportedError`.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/exercise_reminders_test.dart (new)
      Verify: `fvm flutter test test/exercise_reminders_test.dart` passes; then full DART GATE passes.

- [x] 1.4 Commit F1: stage `lib/exercise.dart`, `test/exercise_reminders_test.dart`,
      `.agents/tasks/exercise-reminders/verify_cues.py`.

---

## F2 — SessionPlan contract (`reminderMessages`) + snapshot cue fields (Dart)

Commit: `feat: ship ordered reminderMessages in SessionPlan and decode reminder cue snapshot fields`
Depends on F1.

- [x] 2.1 Remove the placeholder `reminderText` and switch the plan contract.
      - `lib/exercise.dart`: delete `this.reminderText` / `final String? reminderText` and the seven
        `reminderText: '...'` catalog lines (old strings `가슴을 펴고 바를 밀어낼 준비를 하세요` …
        `숨을 들이마시고 앉을 준비를 하세요` disappear from `lib/`).
      - `lib/session_plan.dart` `SessionPlan`: replace `final String? reminderVoiceText` with required
        `final List<String> reminderMessages` (empty when OFF/preview); `toMap()` writes
        `'reminderMessages': List<String>.of(reminderMessages)` in place of `'reminderVoiceText'` (key
        always present); `fromMap` reads
        `(map['reminderMessages'] as List?)?.whereType<String>().toList() ?? const []` and ignores a
        legacy `reminderVoiceText`. `buildPlan`: `reminderMessages: resolveReminder ? exercise.reminderMessages : const []`
        (gate `cfg.reminderEnabled && !isPreview` unchanged); doc bullet → "`reminderMessages` is filled only when…".
        `workoutTransitionInterval` stays the only source of `transitionIntervalSeconds`.
      - `SessionSnapshot`: add `final int reminderCueIndex` (default 0), `final int reminderCueCount`
        (default 0), `final String? reminderCueText` (default null) to the const constructor; in
        `fromMap` add exactly
        `reminderCueIndex: intOf('reminderCueIndex'), reminderCueCount: intOf('reminderCueCount'), reminderCueText: map['reminderCueText'] is String ? map['reminderCueText'] as String : null,`.
      - `test/support/session_timeline.dart`: `reminderPresent` →
        `plan.reminderEnabled && !plan.isPreview && plan.reminderMessages.isNotEmpty`; doc "voice text
        is non-empty" → "messages list is non-empty"; `StartStage.reminder` doc "capped natively" →
        "ends on the last utterance's completion natively (watchdog-bounded)".
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/exercise.dart,
      /Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/session_plan.dart,
      /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/support/session_timeline.dart
      Verify: `fvm flutter analyze` shows only errors in the test files fixed in 2.2 (none in `lib/`).

- [x] 2.2 Mechanically update existing tests to the new field/key and add contract tests
      (design §9.1 items 5–8).
      - `test/build_plan_test.dart` (≈:129–153): preview → `plan.reminderMessages` is `[]` and
        `reminderEnabled` still true; ON → equals the 3 chest texts in order. Add: squat ON → its 4
        texts in order; reminder OFF → `[]`.
      - `test/session_plan_test.dart` (≈:166–200, :177): wire maps use `'reminderMessages': [3 bicep texts]`.
        Add: `buildPlan(chestPress, ON, cd 5).toMap()` key set is exactly
        `{beatIntervalSeconds, countdownSeconds, transitionIntervalSeconds, breathingCueEnabled, reminderEnabled, reminderMessages, isPreview, phases}`
        (no `reminderVoiceText`), `reminderMessages` equals chest texts in order, and
        `SessionPlan.fromMap(plan.toMap()).reminderMessages` preserves order (also for squat's 4);
        OFF → key present with `[]`. Snapshot decode: map with the three cue keys decodes them;
        without → 0/0/null; `reminderCueText: 42` → null (no test for non-numeric ints).
      - `test/workout_test.dart` (≈:271–284, :301–314): expected key set uses `reminderMessages`;
        `sent['reminderMessages']` equals the 3 bicep texts; preview sends `[]`.
      - `test/session_timeline_test.dart` (≈:106–117): convert "empty text treated as OFF" to
        "empty `reminderMessages` with reminderEnabled true is treated as OFF" (`reminderMessages: const []`).
        Add spec cases 31–34 via `startSequenceForPlan(buildPlan(...))` on real catalog plans:
        31 chestPress ON cd5 → `[reminder, transition(afterReminder,1000), countdown(5000), transition(beforeWorkout,1000)]`
        and `plan.phases.first.displayName == '밀기'`; 32 OFF cd5 → `[countdown(5000), transition(beforeWorkout,1000)]`
        with no `afterReminder`; 33 ON cd0 → `[reminder, transition(beforeWorkout,1000)]`;
        34 OFF cd0 → `[transition(beforeWorkout,1000)]`; squat ON cd5 → same 4 stages and
        `phases.first.type` is the breathingPreparation type. Use the existing `StartStage`
        constructors/equality in `test/support/session_timeline.dart`.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/build_plan_test.dart,
      /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/session_plan_test.dart,
      /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/workout_test.dart,
      /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/session_timeline_test.dart
      Verify: DART GATE passes. `grep -rn reminderVoiceText lib test` returns nothing (sanity only;
      the gate is the verification).

- [x] 2.3 Commit F2: stage the 7 files from 2.1–2.2. (Between F2 and F4 native still reads
      `reminderVoiceText`, so a device build would run without a reminder; both sides compile.)

---

## F3 — iOS pure reminder types + XCTests (additive, no engine change yet)

Commit: `feat(ios): add ReminderSpeaker, StageTicket and reminder watchdog primitives with XCTests`
Independent of F1/F2 (Swift only); placed here to keep the iOS diff reviewable.

- [x] 3.1 Add AVFoundation-free types in `AppDelegate.swift`.
      - In the `SessionTimeline` section: `struct StageTicket: Equatable { let generation: UInt64; let segment: UInt64 }`;
        `extension SessionTimeline` with `static func acceptsReminderCallback(_ ticket: StageTicket, current: StageTicket, inReminder: Bool) -> Bool { ticket == current && inReminder }`;
        constants `static let reminderMaxMessages = 8`, `static let reminderMaxMessageChars = 120`,
        `static let reminderStallTimeoutNs: UInt64 = 30_000_000_000`, `static let reminderCeilingMs = 300_000`;
        `static func reminderStalled(lastActivityNs: UInt64, nowNs: UInt64) -> Bool` = `deltaNs(now, last) > stallTimeout`
        using the existing signed/saturating `deltaNs`, returning false when `now < last`.
      - New `// MARK: - ReminderSpeaker` section after `SessionTimeline`: `protocol ReminderSpeechOutput: AnyObject { func stopImmediately(); func enqueue(_ text: String) -> AnyObject }`,
        `struct ReminderCallbacks { cueStarted: (Int) -> Void; progressed: () -> Void; finished: () -> Void }`,
        and `final class ReminderSpeaker` (weak `output`, `private(set) var isPlaying`, `handles: [AnyObject]`,
        `callbacks`) implementing design §4.3 exactly: `play` = `stop()` then (empty → return) enqueue all
        in order with no stop between, store state; `stop` = clear state **then** `output?.stopImmediately()`;
        `didStart` tracked → `cueStarted(i)` + `progressed()`; `didProgress` tracked → `progressed()`;
        `didFinish` untracked → ignore, tracked non-last → `progressed()`, last → capture callbacks,
        clear state, call `finished()` once; `didCancel` ignored.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/ios/Runner/AppDelegate.swift
      Verify: IOS GATE build step → `** BUILD SUCCEEDED **`.

- [x] 3.2 Add `ReminderSpeakerTests` + `FakeSpeechOutput` (design §9.2 items 1–8).
      `FakeSpeechOutput` exactly as design §9.2. Tests:
      1 order + `stopCount == 1`; 2 completion only on last `didFinish` (`cueStarted == [0]`, then
      `[0,2]`, `finished` once, duplicate `didFinish`/`didCancel` still once);
      3 **reminder completion → transition**: stages from
      `SessionTimeline.startSequence(reminderPresent: true, countdownSeconds: 5, transitionMs: 1000, isPreview: false)`,
      callbacks guarded by the production `SessionTimeline.acceptsReminderCallback`, `finished` records
      `stages[1]`; firing every handle's `didFinish` yields exactly one advance to
      `.transition(.afterReminder, durationMs: 1000)`; repeat with countdown 0 →
      `.transition(.beforeWorkout, durationMs: 1000)` (use the real enum case spelling from the file);
      4 **stop during reminder ignores late completion**: play 3, `didStart(h0)`, `stop()` →
      `stopCount == 2`, `isPlaying == false`; bump `current` ticket (generation+1, segment+1); deliver
      `didFinish(h2)` and `didCancel(h0)` → `finished` never called, no advance; and
      `acceptsReminderCallback(old, current: bumped, inReminder: false) == false`;
      4a truth table with `StageTicket(generation: 3, segment: 7)` (match → true; gen 4 → false;
      seg 8 → false; inReminder false → false); 5 replay after stop (A's late last `didFinish` ignored,
      B completes once); 6 single message completes; 7 empty `play` no-op;
      8 watchdog: `reminderStalled` false at exactly 30 s, true at 30 s + 1 ns, false when
      `now < last`; `reminderCeilingMs == 300_000`; margins with explicit units (review NIT 1):
      `let msPerChar: UInt64 = 150` then
      `XCTAssertLessThan(UInt64(reminderMaxMessages * reminderMaxMessageChars) * msPerChar, UInt64(reminderCeilingMs) / 2)` and
      `XCTAssertLessThan(UInt64(reminderMaxMessageChars) * msPerChar * 1_000_000, reminderStallTimeoutNs)`.
      Test strings in this file are neutral placeholders (`"a"`, `"b"`), not cue copy.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/ios/RunnerTests/RunnerTests.swift
      Verify: IOS GATE → BUILD SUCCEEDED and TEST SUCCEEDED; new `ReminderSpeakerTests` cases listed
      as passed (existing TC3/4/5/7 and TC9 untouched and passing).

- [x] 3.3 Commit F3: stage the 2 Swift files.

---

## F4 — iOS engine: plan validation, reminder completion on last didFinish, stop, watchdog, snapshot

Commit: `feat(ios): play reminder cues as queued utterances and complete on last didFinish`
Depends on F2 (wire key) and F3 (types).

- [x] 4.1 Plan decode/validation. `DecodedPlan.reminderVoiceText: String?` → `reminderMessages: [String]`
      (still `Equatable`). In `validatePlan` replace `reminderVoiceText: try string(map, "reminderVoiceText")`
      with the design §3 rules in order: missing / `NSNull` (use existing `present()`) → `[]`; not
      `[Any]` → `.invalid("reminderMessages")`; non-String element → invalid; trim
      `.whitespacesAndNewlines`, drop blanks; > `reminderMaxMessages` → invalid; any `count` >
      `reminderMaxMessageChars` → invalid; keep order. Legacy key not read. Add to the §3 rule-6 doc:
      "The Dart check (UTF-16 length ≤ 120) is never looser than this one, so a catalog that passes the
      Dart test always passes native." (review NIT 2). `validatePlan` stays pure.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/ios/Runner/AppDelegate.swift

- [x] 4.2 `VoiceGuide` adapter (design §4.4): conform to `ReminderSpeechOutput`
      (`stopImmediately` → `speech.stopSpeaking(at: .immediate)`; `enqueue` builds `AVSpeechUtterance`
      ko-KR, rate 0.5, volume 1, `preUtteranceDelay = 0`, `postUtteranceDelay = 0`, `speech.speak(u)`,
      returns `u`); `lazy var reminder = ReminderSpeaker(output: self)`; delete `reminderUtterance`,
      `onReminderFinish`, `speakReminder(_:onFinish:)`; `stopSpeaking()` → `reminder.stop()`;
      countdown/rep `speak()` unchanged; delegate `didStart`/`willSpeakRangeOfSpeechString`/`didFinish`/`didCancel`
      each only `DispatchQueue.main.async { [weak self] in self?.reminder.didX(utterance) }`
      (add `willSpeakRange` and `didCancel` delegate methods).
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/ios/Runner/AppDelegate.swift

- [x] 4.3 Engine wiring (design §5.1–5.4, §5.7, §6.1).
      - `start(_:)`: `reminderPresent: decoded.reminderEnabled && !decoded.isPreview && !decoded.reminderMessages.isEmpty`
        (≈:551–553); `startSequence` untouched.
      - Fields `reminderCueIndex: Int = 0`, `reminderLastActivityNs: UInt64 = 0`, reset in `stopEverything`;
        computed `currentTicket`; private `accepts(_:)` calling `SessionTimeline.acceptsReminderCallback(t, current: currentTicket, inReminder: state == .reminder)`.
      - `enterStage(.reminder)` (≈:589–602): set state/fields; `arm(startNs: anchorNs, intervalNs: ceilNs, beats: 0, endNs: anchorNs + ceilNs, capOnly: true)`
        with `ceilNs = UInt64(SessionTimeline.reminderCeilingMs) * 1_000_000`; capture ticket after `arm`;
        `emit()`; `voice.reminder.play(plan.reminderMessages, callbacks:)` with each closure starting
        `guard let self, self.accepts(ticket) else { return }` and `let now = DispatchTime.now().uptimeNanoseconds`:
        `cueStarted(i)` → activity = now, if index changed set + `emit()`; `progressed` → activity = now;
        `finished` → existing `reminderDidFinish()`. Delete `capMs` line.
      - `private func reminderWatchdogFired(_ reason: String)`: `os_log("reminder watchdog fired: %{public}@", log: engineLog, type: .error, reason)`,
        `voice.stopSpeaking()`, `segmentToken += 1; clock.cancel()`, `advanceStage(at: DispatchTime.now().uptimeNanoseconds)`.
        `handleSegmentEnd` `.reminder` → `reminderWatchdogFired("ceiling")` (delete `reminder cap reached`).
        `.heartbeat`: keep `assertKeepAlive`, then compute `now` and if `state == .reminder && reminderStalled(...)`
        → `reminderWatchdogFired("stalled")`.
      - `emit()`: only when `state == .reminder` add `reminderCueIndex`, `reminderCueCount`
        (`plan.reminderMessages.count`), `reminderCueText` (`plan.reminderMessages[reminderCueIndex]`, bounds-guarded).
      - `validatedSettings` (≈:481): default `"exerciseId"` `"chestPress"` → `""`.
      - Doc comments: rewrite every old-cap comment listed in design §10 (Segment doc ≈:121–123 incl.
        "reminder ceiling = 300 000 ms", startSequence ≈:155, WorkoutEngine header ≈:366–367,
        reminderDidFinish ≈:628, handleSegmentEnd ≈:673, resume ≈:804 "replays from the first cue
        under a fresh watchdog", stopEverything ≈:857, VoiceGuide header ≈:1241). No exercise names.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/ios/Runner/AppDelegate.swift
      Verify (4.1–4.3 together): IOS GATE build → BUILD SUCCEEDED once 4.4 is applied (the test
      target references the old field until then).

- [x] 4.4 Update the three old-field XCTest call sites and add validation tests (design §9.2 #9).
      `bicepPlan()` (≈:278) sends `"reminderMessages": [3 verbatim bicep texts]`;
      `testTC9_acceptsBicepWireMap` (≈:322–323) expects `reminderMessages: [3 bicep texts]`;
      `testTC9_clampsAndDefaults` (≈:372) →
      `XCTAssertEqual(decoded(plan("reminderMessages", NSNull()))?.reminderMessages, [])`.
      New: missing / NSNull → `[]`; `"text"` → `.invalid("reminderMessages")`; `["a", 1]` → invalid;
      `["  a ", " ", ""]` → `["a"]`; 9 messages invalid, 8 accepted; 121-char invalid, 120 accepted;
      4 squat texts order preserved; legacy `reminderVoiceText` alone → `[]`.
      (RunnerTests.swift is not scanned by the Dart engine-separation guard, so verbatim texts are allowed
      here; the old bicep placeholder must be gone.)
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/ios/RunnerTests/RunnerTests.swift
      Verify: IOS GATE → BUILD SUCCEEDED + TEST SUCCEEDED (all ReminderSpeakerTests, SessionTimelineTests,
      TC9 tests pass).

- [x] 4.5 Android regression compile (no Android source change).
      Verify: `cd /Users/kts/Desktop/TigerCompany/Project/rep_breath/android && ./gradlew :app:compileDebugKotlin` → `BUILD SUCCESSFUL`.

- [x] 4.6 Add the cross-tree guard tests (design §9.1 items 3–4) to the Dart test file.
      - Old copy gone: none of the seven old placeholder strings occurs in any file under `lib/`,
        `test/` (excluding `test/exercise_reminders_test.dart` itself) or `ios/` (walk `ios/Runner` and
        `ios/RunnerTests`, `*.swift` files; read with `dart:io`, paths relative to the test cwd = repo root).
      - Engine separation: `ios/Runner/AppDelegate.swift` contains none of the 22 cue texts, none of
        the 7 exercise ids (`chestPress`, `latPulldown`, `shoulderPress`, `legPress`, `legCurl`,
        `bicepCurl`, `squat`; case-sensitive substring scan), and no `reminderVoiceText`.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/exercise_reminders_test.dart
      Verify: DART GATE passes (if the id scan hits a comment, reword the Swift comment, not the test).

- [x] 4.7 Commit F4: stage `ios/Runner/AppDelegate.swift`, `ios/RunnerTests/RunnerTests.swift`,
      `test/exercise_reminders_test.dart`.

---

## F5 — Session UI: current cue text + `n / N` indicator

Commit: `feat: show current reminder cue and progress on the session screen`
Depends on F2 (snapshot fields).

- [x] 5.1 Reminder body in the session screen (design §6.2).
      - `_PhaseLayout`: add optional `Widget? body`; when `showNumber` is false and `body != null`,
        replace the plain `SizedBox(height: 28)` (≈:511) with `SizedBox(height: 28)`, `body`,
        `SizedBox(height: 20)`. Nothing else in `_PhaseLayout` changes.
      - Reminder branch of `_phaseView` (≈:166–178): keep label (exercise name), `showNumber: false`,
        helper `자세를 준비하세요`. When `snapshot.reminderCueText` is non-empty pass a body:
        horizontal padding 22, `Semantics(container: true, child: Text(cue, key: ValueKey('reminder-cue-text'), textAlign: center, style: fontSize 22, w600, height 1.4, RepTheme.foreground))`
        — **no liveRegion**; plus, when `reminderCueCount > 0`, an indicator
        `'${reminderCueIndex + 1} / $reminderCueCount'` with `key: ValueKey('reminder-cue-indicator')`,
        13 pt w600 muted, tabular figures, same style as the existing beat indicator, wrapped in
        `Semantics(label: '$count개 중 ${index + 1}번째 안내', excludeSemantics: true)` (follow how the beat
        indicator sets its semantics). Null/empty text → exactly today's layout.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/lib/ui/session_screen.dart

- [x] 5.2 Widget tests (design §9.1 items 9–10), following the `SessionSnapshot(state: SessionState.reminder)`
      pattern at `test/reminder_mode_test.dart:124–131`.
      - Snapshot `state: reminder, reminderCueText: <chest cue 2>, reminderCueIndex: 1, reminderCueCount: 3`
        renders the exact text (key `reminder-cue-text`), `2 / 3` (key `reminder-cue-indicator`), the
        exercise name and `자세를 준비하세요`; no `workout-count` key and no ring; `tester.takeException()` null.
      - Same at `MediaQuery(textScaler: TextScaler.linear(2.0))` → no overflow exception.
      - No live region: `ensureSemantics()`, walk `tester.getSemantics(find.byKey(...))` and `.parent`
        asserting `getSemanticsData().flagsCollection.isLiveRegion` is false; label contains the cue;
        `handle.dispose()`.
      - Existing reminder tests without cue fields stay unchanged and green (fallback). Add one
        reminder-snapshot assertion in `test/app_test.dart` only if it already has a reminder-state
        case to extend; otherwise leave it unchanged.
      Files: /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/reminder_mode_test.dart
      (and /Users/kts/Desktop/TigerCompany/Project/rep_breath/test/app_test.dart only if extended)
      Verify: DART GATE passes.

- [x] 5.3 Commit F5: stage `lib/ui/session_screen.dart`, `test/reminder_mode_test.dart`
      (+ `test/app_test.dart` if changed). Confirm `git status` still shows
      `lib/ui/settings_screen.dart` as modified-unstaged.

---

## F6 — Integration verification + evidence

Commit: `chore: exercise-reminders verification record`
Depends on F1–F5.

- [x] 6.1 Run the full verification checklist below from a clean state and record, in
      `/Users/kts/Desktop/TigerCompany/Project/rep_breath/.agents/tasks/exercise-reminders/verification.md`,
      each command, its key output line, pass/fail, and the commit hash tested (`git rev-parse HEAD`).
      Fix any failure in the owning feature's files and commit the fix as `fix: ...` before recording.

- [x] 6.2 Optional simulator run: `xcrun simctl boot 8E39496F-78DB-4BF8-9592-E3A4C56417D2` (ignore
      "already booted"), `fvm flutter run -d 8E39496F-78DB-4BF8-9592-E3A4C56417D2`, enable 리마인더 in
      settings, start, and during the reminder stage capture
      `xcrun simctl io 8E39496F-78DB-4BF8-9592-E3A4C56417D2 screenshot /Users/kts/Desktop/TigerCompany/Project/rep_breath/.agents/tasks/exercise-reminders/reminder-stage.png`.
      Check the screenshot shows exercise name, cue text, `1 / 3` (or later) and `자세를 준비하세요`.
      If the UI cannot be driven non-interactively, record "simulator run — NOT RUN (reason)". Stop the
      `flutter run` process afterwards.

- [x] 6.3 Commit F6: stage `verification.md`, `reminder-stage.png` (if captured) and this `plan.md`
      with checkboxes ticked. Do not stage other `.agents/tasks/` files.

---

## Full verification checklist (record every line in verification.md)

| # | Check | Command (from repo root unless noted) | Expected |
|---|---|---|---|
| V1 | Dart format | `fvm dart format --output=none --set-exit-if-changed lib test` | exit 0, no files changed |
| V2 | Analyze | `fvm flutter analyze` | `No issues found!` |
| V3 | Flutter tests | `fvm flutter test` | `All tests passed!`, including: 7 exercises' cue texts exactly equal spec §10–16 (3 each, squat 4) in `test/exercise_reminders_test.dart`; SessionPlan serializes cues in order (`test/session_plan_test.dart`, `test/build_plan_test.dart`, `test/workout_test.dart`); start-flow sequences for spec cases 31–34 (`test/session_timeline_test.dart`); old copy gone + engine separation guard; snapshot decode; reminder cue widget/semantics tests |
| V4 | Verbatim spec diff | `python3 .agents/tasks/exercise-reminders/verify_cues.py` | exactly `22/22 identical`, exit 0 (paste full output) |
| V5 | iOS build | `cd ios && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Debug -sdk iphonesimulator build CODE_SIGNING_ALLOWED=NO` | `** BUILD SUCCEEDED **` |
| V6 | XCTests | `cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'id=8E39496F-78DB-4BF8-9592-E3A4C56417D2' -only-testing:RunnerTests -parallel-testing-enabled NO` | `** TEST SUCCEEDED **`; includes reminder-completion → transition (`.afterReminder` with cd 5, `.beforeWorkout` with cd 0) and stop-during-reminder ignoring a late `didFinish` callback, the `acceptsReminderCallback` truth table, watchdog and validatePlan `reminderMessages` tests; list test counts |
| V7 | Android | `cd android && ./gradlew :app:compileDebugKotlin` | `BUILD SUCCESSFUL` |
| V8 | Simulator (optional) | item 6.2 | screenshot at `.agents/tasks/exercise-reminders/reminder-stage.png`, or NOT RUN with reason |
| V9 | Manual on real iPhone (design §9.3) | #31 by ear (3 chest sentences back-to-back, ~1 s, 오…일, ~1 s, 밀기, no overlap); #35 stop during sentence 2; **#36 screen lock during reminder**; squat 4 sentences → 숨 참기 준비 → 내려가기; console has no `reminder watchdog fired` | Record as **MANUAL — NOT RUN** (case 36 and all audible checks) unless actually performed |

## Gaps / assumptions noted

- `xcodebuild test` on the simulator may require Flutter's generated iOS artefacts; run
  `fvm flutter build ios --simulator --debug --no-codesign` first if the test build fails on missing
  `Generated.xcconfig`/framework (same approach as the beat-rhythm task).
- The exact Swift enum case spellings (`.transition(.afterReminder, durationMs:)`) and Dart
  `StartStage` constructors must be taken from the existing code/tests (`RunnerTests.swift` TC3–7,
  `test/support/session_timeline.dart`); the plan names the intent, not new APIs.
- Between F2 and F4 the Dart and native sides disagree on the reminder key (native ignores it); every
  commit still builds and tests green, and only the final state is shipped.
- `test/app_test.dart` is only touched if it already covers the reminder state (design lists it as optional).

## Completion status
- **COMPLETED** on 2026-11-03. Review verdict: **APPROVED** (`review.json` / `review.md`, 3 non-blocking findings).
- Feature commits on `main` (`8ed7189..HEAD`, not pushed):
  - `d2334d1` feat: add ReminderCue model and verbatim spec reminder cues per exercise
  - `14adfb0` feat: ship ordered reminderMessages in SessionPlan and decode reminder cue snapshot fields
  - `0948dbb` feat(ios): add ReminderSpeaker, StageTicket and reminder watchdog primitives with XCTests
  - `7999c17` feat(ios): play reminder cues as queued utterances and complete on last didFinish
  - `0e7b18c` feat: show current reminder cue and progress on the session screen
  - `4fea252` chore: exercise-reminders verification record
- Still open: V9 on a real iPhone — spec case 36 (screen lock / background during reminder) and all
  audible checks (#31 timing, #35 on device, squat flow, no watchdog log) are **MANUAL — NOT RUN**.
