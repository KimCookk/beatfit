# Design Review — exercise-reminders (iteration 3)

Reviewed: `.agents/tasks/exercise-reminders/design.md` (revised, including "Responses to design
review (iteration 2)") against `spec.md` (authoritative), `requirements.md`, and the code at
`main` `8ed7189`: `lib/exercise.dart`, `lib/session_plan.dart`, `lib/ui/session_screen.dart`,
`ios/Runner/AppDelegate.swift`, `ios/RunnerTests/RunnerTests.swift`,
`test/support/session_timeline.dart`, the Dart tests the design lists, and the pinned Flutter SDK
(`.fvmrc` → 3.44.4).

**Verdict: APPROVED** (0 HIGH, 0 MEDIUM, 2 NIT)

## Prior findings (iteration 2): all resolved

| # | Prior finding | Status |
|---|---|---|
| 1 | MEDIUM: §9.1 #9 used deprecated `hasFlag` (fails `flutter analyze`) | Resolved. §9.1 #9 now walks `node`/`node.parent` and asserts `getSemanticsData().flagsCollection.isLiveRegion` is false. A rule after #10 bans `hasFlag`/`SemanticsFlag` bit tests. I re-checked the SDK: `SemanticsData.flagsCollection` (`semantics.dart:1122`), `SemanticsNode.parent` (`:3142`) and `SemanticsFlags.isLiveRegion` (`dart:ui semantics.dart:1395`) all exist. |
| 2 | NIT: `RunnerTests.swift:372` missed | Resolved. §9.2 #9 and §10 list :278, :322–323 and :372, with the exact replacement line. |
| 3 | NIT: ill-typed cue ints claimed to default | Resolved. §6.1 pins the decode (`intOf` ×2, `is String ? … : null`). §7 is split into the two rows. §9.1 #8 asserts only the defined behaviour. |
| 4 | NIT: `now` undefined | Resolved. §5.2 step 5 and §5.3 define `now` as `DispatchTime.now().uptimeNanoseconds` on main, show the `.heartbeat` case computing it, and forbid other clocks in the reminder path. |

Iteration-1 findings were already resolved and are not re-opened.

## Brief checklist (re-verified)

- **Completion on the real callback.** The reminder stage ends only via `finished`, which fires on
  the last tracked utterance's `didFinish` (§4.3, §5.2). The length-derived cap
  (`AppDelegate.swift:594`) is deleted. The fallback is a 30 s no-progress stall check plus a
  constant 300 s ceiling. Neither depends on text length, and both are justified as lost-callback
  safety nets (§5.3), logged at `.error`.
- **Cues.** `ReminderCue {id,text}` ordered list on `Exercise.reminders`. The plan ships ordered
  texts as `reminderMessages`. Not shipping cue ids or `exerciseId` is justified (§2.2).
- **Verbatim copy.** The §1.3 table matches spec §10–16 (22 rows, squat 4). The §9.4 script diff
  and the §9.1 #1 literal test make sure the catalog matches too.
- **Stale callbacks.** Rejected twice: untracked handles inside `ReminderSpeaker` (clear-then-flush
  order), and the pure `acceptsReminderCallback` with the `(generation, segment)` ticket plus
  `inReminder`. Both are unit-tested (§9.2 #2, #4, #4a, #5).
- **Reminder-OFF / countdown-0.** `startSequence` is unchanged, the four §22 sequences hold, and
  there is never a double transition. An empty list counts as OFF.
- **Exercise ids.** Existing camelCase ids kept, with a reason (persisted keys).
- **`transitionIntervalSeconds`.** Stays a non-exposed Dart constant written into the plan.
- **No Dart-side player.** Confirmed by §4.1.
- **UI.** The reminder view keeps today's label and helper. It adds the cue text (no live region)
  and an `n / N` indicator, with a fallback when the fields are missing.
- **Squat `breathingPreparation`.** Untouched (§5.6).
- **Engine exercise-agnostic.** The only id literal (`"chestPress"`, `AppDelegate.swift:481`) is
  removed. Dart's `resolveId('')` falls back to the first entry (`lib/exercise.dart:252–253`). A
  guard test scans the Swift source.
- **Tests.** Spec 31–34 have concrete `startSequenceForPlan` expectations on real catalog plans.
  35 is covered by XCTest #4/#4a plus manual. 36 is manual. The XCTest plan uses only pure,
  AVFoundation-free types.

---

## Findings

### 1. NIT: §9.2 #8 margin assertions mix units and an unnamed rate constant

Where: §9.2 #8. "`reminderMaxMessages × reminderMaxMessageChars × 150 ms` < `reminderCeilingMs /
2`" and "`reminderMaxMessageChars × 150 ms` < the stall timeout". `reminderStallTimeoutNs` is in
ns and `reminderCeilingMs` is in ms. The 150 ms/char rate isn't a named constant.

Fix: write the assertions with explicit units, for example:

```swift
let msPerChar: UInt64 = 150   // measured ko-KR rate at 0.5 (design §5.3); test-local
XCTAssertLessThan(UInt64(SessionTimeline.reminderMaxMessages * SessionTimeline.reminderMaxMessageChars) * msPerChar,
                  UInt64(SessionTimeline.reminderCeilingMs) / 2)
XCTAssertLessThan(UInt64(SessionTimeline.reminderMaxMessageChars) * msPerChar * 1_000_000,
                  SessionTimeline.reminderStallTimeoutNs)
```

### 2. NIT: length unit differs between Dart (UTF-16) and native (`Character`)

Where: §1.4 / §9.1 #2 (`length <= 120`, UTF-16 units) vs §3 rule 6 (`count` in Swift
`Character`s). For any string, the UTF-16 length is at least the `Character` count, so the Dart
check is the stricter one and nothing can pass Dart and then fail native. The two rules just read
as though they were the same.

Fix: add one sentence to §3 rule 6: "The Dart check (UTF-16 length ≤ 120) is never looser than
this one, so a catalog that passes the Dart test always passes native."

---

## Verified assumptions

- **Old reminder path.** The current single-utterance path and the text-length cap
  (`AppDelegate.swift:589–602`), `reminderDidFinish` (:629–633) and the cap branch of
  `handleSegmentEnd` (:672–676) are as described. The design deletes or replaces each one.
- **Multi-utterance blocker.** `VoiceGuide.speak()` calls `stopSpeaking(at: .immediate)` before
  each utterance (:1279–1289). `stopSpeaking()` clears the reminder fields, then flushes
  (:1272–1276). There is no `didCancel` handler today.
- **Heartbeats.** `due()` step 5 sends a heartbeat at ≥1 Hz in every armed segment, including the
  beat-less cap-only one (:229–233, `nextDeadline` :189). `PhaseClock.fire()` posts every
  non-`.none` event to main with the token (:1063–1075), and `handle` drops stale tokens
  (:637–638). So the stall check in `.heartbeat` has a host, and stale heartbeats are dropped.
- **`handle` signature.** `handle(_ event: DueEvent, seg: UInt64)` has no `now` parameter
  (:637), so the design's local `let now` is needed and correct.
- **Ticket capture.** `arm` bumps `segmentToken` before `armSegment` (:573–578), so a ticket
  captured after `arm` matches the live segment.
- **Snapshot emit.** `emit()` builds `values` with per-state optional keys (:903–950). Adding
  three keys under `state == .reminder` fits that pattern.
- **Dart snapshot decode.** `SessionSnapshot.fromMap` uses a local
  `intOf = (map[key] as num?)?.toInt() ?? 0` (`lib/session_plan.dart:201`). The pinned §6.1 decode
  is accurate.
- **`SessionPlan`.** It has no `==`/`hashCode` (`lib/session_plan.dart:92–140`), so changing the
  field to a `List<String>` needs no equality update. `buildPlan` gates the reminder on
  `cfg.reminderEnabled && !isPreview` (:265).
- **`Exercise`.** It is `@immutable` with a `const` constructor and imports
  `package:flutter/foundation.dart`, so the `@immutable const ReminderCue` and `const [...]`
  catalog lists compile. The seven old strings are at `lib/exercise.dart:176–243`.
- **Old-copy and old-field references.** Every one is in the §9.1/§9.2/§10 update lists:
  `test/build_plan_test.dart:129–151`, `test/session_plan_test.dart:177`,
  `test/session_timeline_test.dart:108–114`, `test/workout_test.dart:277,284,311`,
  `test/support/session_timeline.dart:72`, `RunnerTests.swift:278,323,372`.
- **Exercise ids in Swift.** A case-insensitive search of `AppDelegate.swift` for all seven ids
  finds only `"chestPress"` at :481.
- **Session screen.**
  - The reminder branch matches the design (`session_screen.dart:166–178`).
  - The non-number spacer is `SizedBox(height: 28)` (:511).
  - No ancestor of `_phaseView` uses `excludeSemantics` or `liveRegion`. The only live regions are
    the error and unsupported cards (:295–296, :335–336).
  - So the cue node gets its own semantics node, and the ancestor walk in §9.1 #9 is meaningful.
- **Validation helpers.** `present()` treats `NSNull` as missing (:320–323), so the new `NSNull →
  []` rule fits. `transitionIntervalSeconds` behaves as stated: missing → 1.0, ≤0 or non-finite →
  invalid, clamped to [0.2, 3.0] (:298–302).
- **SDK APIs used by tests.** `flagsCollection`, `SemanticsFlags.isLiveRegion` and
  `SemanticsNode.parent` exist in 3.44.4.

## Unverified / wrong assumptions

- **Unverified (device).** `willSpeakRangeOfSpeechString` fires for the ko-KR voice. The design
  doesn't depend on it: per-utterance `didStart`/`didFinish` alone fit the 30 s stall window.
- **Unverified (device).** Queued utterances keep delivering delegate callbacks with the screen
  locked (spec §30/§36). This is the same mechanism as today and is manual-only (§9.3).
- **Unverified (device).** The ≈150 ms/char ko-KR rate behind the watchdog margins comes from
  earlier notes and was not re-measured. Even at 2× that rate, the 120-char utterance (≈36 s)
  would only reach the stall timeout if no `willSpeakRange` events arrive. The design records this
  as an assumption.
- **No wrong assumptions found** in this iteration.
