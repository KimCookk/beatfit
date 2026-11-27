# rep_breath consolidated code review (HEAD a63a617)

Read-only merge of three area reviews: iOS native engine (A), Dart app (B), tests/build/housekeeping (C). No source file was modified.

**Verdict: CHANGES_REQUESTED.** There are 2 MEDIUM findings. Neither breaks a normal portrait workout, and nothing blocks using the current build. The reviewers found no confirmed bug that would break a workout. The MEDIUMs are a landscape layout problem in the new wheel sheet and a missing test for native settings validation.

Totals after de-duplication: 2 MEDIUM, 16 LOW, 7 NIT (0 HIGH). Labels: "confirmed" means verified by reading code. "possible" and "likely" mean not confirmed.

## Fix first (top 5)

1. MEDIUM, `lib/ui/settings_screen.dart:618`: the wheel sheet can clip its 완료 button in landscape (likely). Use `isScrollControlled: true` with a `SingleChildScrollView`, or lock portrait.
2. MEDIUM, `ios/Runner/AppDelegate.swift:620`: `validatedSettings` (legacy 2→3 beat migration, clamps) has no XCTest. A regression would silently reset settings on the phone. Make it a static pure function and test it.
3. LOW, `ios/Runner/AppDelegate.swift:1006`: after a pause during beat 0 of an inhale/exhale phase, resume plays a tick but no breathing cue. This is confirmed, and it is the phase an eyes-free user cannot see. Fire the cue when `k == 0`.
4. LOW, `lib/main.dart:94`: a stale error banner reappears after foreground resume (confirmed). Show it only when the error state is newly entered.
5. LOW, `lib/main.dart:163`: a failed settings save shows the audio error message and leaves the workout view (confirmed). Give `_change` its own catch and message.

## Ranked findings

### MEDIUM

**M1. Wheel sheet overflows in landscape; 완료 may be unreachable (likely)** — `lib/ui/settings_screen.dart:618` (content :693-720) [dart]
Why: Info.plist allows landscape and nothing locks orientation. The sheet is capped at about 226 pt tall in landscape, but its content needs about 330 pt, so the bottom is clipped and a swipe-dismiss discards the choice. The −/＋ buttons still work as a workaround. Not run in landscape.
Fix: `isScrollControlled: true` and wrap the sheet Column in `SingleChildScrollView` (or lock portrait).

**M2. Native settings validation/migration has no XCTest** — `ios/Runner/AppDelegate.swift:620` [infra]
Why: `validatedSettings` decides what saved settings look like after launch (legacy 2→3 `phaseBeatCounts`, clamps, key limits). Dart-side migration is tested, the native side is not, and the function is private and instance-bound.
Fix: make it a static pure function and add XCTests for legacy pair, triple, NaN/huge values and bool-as-number rejection.

### LOW

**L1. Resume at beat 0 plays the tick but not the breathing cue (confirmed)** — `ios/Runner/AppDelegate.swift:1006` [ios]
Why: if the user paused during the first beat of an inhale/exhale phase, the resumed phase has no spoken or sounded cue.
Fix: when `k == 0` and `breathingCueEnabled`, call `cuePlayer.fire(phase.breathingCue)` in the resume phase branch.

**L2. Stale error banner replays after foreground resume or reload (confirmed)** — `lib/main.dart:94` [dart]
Why: `_error` is only cleared inside `_perform`/`_load`, and native re-emits the same error snapshot on `requestSnapshot`.
Fix: show the banner only on entering the error state, or clear `_error` on idle/stopped.

**L3. Settings save failure reports an audio error and leaves the workout view (confirmed)** — `lib/main.dart:163` [dart]
Why: `_change` goes through `_perform`, whose catch says "오디오를 준비하지 못했어요" and sets `_workout = false`.
Fix: give `_change` its own catch with a settings message and keep `_workout` unchanged.

**L4. Picker result silently dropped when busy (possible)** — `lib/main.dart:163` [dart]
Why: `_change` returns early when `_busy`, so a 완료 pressed during a preview-stop or save is lost. The window is a few milliseconds.
Fix: queue the latest config while busy, or retry after the sheet closes.

**L5. After a settings load failure, Start overwrites saved settings with defaults (possible)** — `lib/main.dart:120` [dart]
Why: `_config` stays at defaults and `_start` saves it. No path that makes `loadSettings` throw was found.
Fix: disable Start, or skip `saveSettings`, until a load has succeeded.

**L6. Ratio summary and wheel items may overflow at maximum text scale (possible)** — `lib/ui/settings_screen.dart:181` [dart]
Why: the squat summary Text is not flexible, and 22 pt wheel items at 3x exceed the 44 pt row.
Fix: `Flexible` + `FittedBox(scaleDown)` for the summary and a `FittedBox` in each wheel item.

**L7. Row hints are hidden from screen readers; duplicate labels** — `lib/ui/settings_screen.dart:527` [dart]
Why: VoiceOver users never hear the '리듬 간격' and countdown hints, and the outer and inner labels repeat the value.
Fix: put the hint in the outer `Semantics hint:` and drop the duplicated value from one label.

**L8. Cached AVAudioPlayers not rebuilt after `mediaServicesWereReset` (possible)** — `ios/Runner/AppDelegate.swift:581` [ios]
Why: `MetronomePlayer.players` and the `BreathingCuePlayer` players survive a reset and would stay silent until relaunch. A reset was not reproduced.
Fix: in the reset observer, clear `MetronomePlayer.players` and re-preload the cue players.

**L9. `setActive(false)` failure swallowed with `try?` (possible)** — `ios/Runner/AppDelegate.swift:1064` [ios]
Why: a busy-session error is plausible right after `stopSpeaking`. `active` is cleared anyway, so other apps may not be notified.
Fix: log the error and keep `active = true` on failure so the next teardown retries.

**L10. `validatePlan` does not require a `completesRep` phase (confirmed)** — `ios/Runner/AppDelegate.swift:219` [ios]
Why: a non-preview plan with no such phase loops forever at 0 reps. Dart's `buildPlan` always sets it, so this is only reachable through a bad plan.
Fix: reject it as `.invalid("completesRep")`.

**L11. Rep-count voice starts together with the next phase's cue and tick (possible)** — `ios/Runner/AppDelegate.swift:940` [ios]
Why: for squat, "하나" plays over the bracing inhale cue. It is a design trade-off, and intelligibility needs a listening test.
Fix: listen on the phone first. If it is muddy, delay the cue slightly or skip the tick on that entry.

**L12. Engine paths untested: pause/resume/stop, squat prep phase-kind mapping, empty tick source** — `ios/RunnerTests/RunnerTests.swift:1` [ios, infra; merged]
Why: the riskiest recent logic (squat prep, pause/resume) is guarded only by reading. `WorkoutEngine` is private. Dart tests only check the UI with a fake and the plan contract (`metronomeTickSource: ''`).
Fix: add pure-function XCTests for phase-kind mapping, a `validatePlan` case with a `breathingPreparation` phase, and an empty tick source. Check pause/resume on the device. Consider an injectable clock/audio seam.

**L13. "Reminder present" predicate is untested natively; the Dart timeline mirror is checked only against itself** — `test/support/session_timeline.dart:63` (Swift copy at `ios/Runner/AppDelegate.swift:713`) [infra]
Why: parity between the Swift and Dart timelines is held by copy-paste, and the Swift predicate `reminderEnabled && !isPreview && !messages.isEmpty` has no XCTest.
Fix: extract it into `SessionTimeline` in Swift and cover it with an XCTest.

**L14. Source-text tests are brittle** — `test/exercise_reminders_test.dart:156` [infra]
Why: they grep `AppDelegate.swift` and fail on any comment that contains an exercise id such as `squat`.
Fix: drop the bare exercise-id substring check, or scope it to string literals.

**L15. `FakeWorkout` duplicated in four test files** — `test/app_test.dart:9` [infra]
Why: interface changes must be applied in four places, and the copies can drift.
Fix: move one `FakeWorkout` into `test/support/`.

**L16. Untracked `.agents` leftovers and tracked screenshots** — `.agents/tasks` [infra]
Why: 10 untracked entries, including the abandoned `phase-voice-cue/`. About 650 KB PNG screenshots are tracked, and the repo carries about 3 MB of review artifacts.
Fix: commit the useful review docs, delete `phase-voice-cue/`, and stop committing screenshots.

### NIT

**N1. Dead code in Swift** — `ios/Runner/AppDelegate.swift:129`. `Segment.capOnly`, `FrozenPosition.segment/elapsedNs`, the unreachable `.repCompleted` branches in `pause`/`resume`, and the unreachable `catch` in the channel handler. Fix: remove them.

**N2. Native clamp bounds are wider than Dart's** — `ios/Runner/AppDelegate.swift:219`. Native allows 0.2..5 s, 16 beats and a 60 s countdown. Dart allows 0.5..2, 5 and 15. This is harmless headroom. Fix: note it in the contract doc.

**N3. Clock queue uses default QoS; MPRemoteCommandCenter handlers are likely inert with `.mixWithOthers`** — `ios/Runner/AppDelegate.swift:1195`. Fix: use `.userInteractive` QoS, and verify the lock-screen controls or drop the handlers.

**N4. Single 1582-line file** — `ios/Runner/AppDelegate.swift:1`. Fix: split into Timeline, Engine, Clock and Audio files when convenient.

**N5. Ring not re-anchored on same-phase resync (possible)** — `lib/ui/session_screen.dart:310`. The comment overstates the behavior. Fix: add a resync marker to the ring key, or soften the comment.

**N6. `_ErrorCard` unreachable; test-only `fromMap` and `dispose`** — `lib/ui/session_screen.dart:368`. Fix: remove the branch, or route `error` to it.

**N7. Android stub differs from iOS** — `android/app/src/main/kotlin/io/github/kimcookk/rep_breath/WorkoutService.kt:27`. The default `exerciseId` differs, `applicationId` differs from the namespace, and the Android build was not run. No action required.

## Tool results (area C, run from the repo root; the tree was unchanged afterward)

- `fvm flutter analyze`: No issues found (1.1 s).
- `fvm flutter test`: all 133 tests passed (about 2 s). There is no `Future.delayed`, `Timer` or `DateTime.now` in `test/`, so timing flakiness is not a concern.
- `dart format --output=none --set-exit-if-changed lib test`: 0 changed, exit 0.
- Not run: Xcode XCTests (`RunnerTests.swift`, 637 lines) and any Gradle build.

## Verified OK (merged)

Native engine
- Clock queue ownership: segment, cursor, timer and token are touched only on the clock queue. There is no deadlock cycle with `main.async`.
- Stale guards: late or duplicate events are dropped through `segmentToken` and `StageTicket`, and every state-leaving path bumps them.
- Pause/resume/stop: tokens bumped, position frozen and clamped, audio torn down, session deactivated. Stop and fail are valid from any state.
- Interruption and route change handling: `.began` pauses, `.ended` is intentionally ignored, `oldDeviceUnavailable` pauses, and a reset fails cleanly. Observers use weak self.
- Arithmetic: saturating `deltaNs`, bounded additions, no unchecked trap found.
- `validatePlan`: NSNumber/Bool discrimination, NaN/infinity and clamp-before-Int are handled. Empty phases and missing keys give readable errors.
- Squat prep with an empty tick source is a silent no-op, and the breathing cue for prep still fires at entry.
- Reminder: 0.8 s gap except after the last cue, liveness checks, 300 s ceiling backstop.
- No retain cycles. Korean ordinals 1..20, then Sino-Korean, for rep count and countdown.
- Keep-alive: silent looping player, and `UIBackgroundModes: audio` is in Info.plist. Signing is untouched.

Dart app and contract
- The plan and settings keys, enum names and ranges match between Dart and Swift. Android stub keys, channel names and method set match `lib/workout.dart`.
- Settings persistence: Dart and Swift clamp identically. Legacy two-entry `phaseBeatCounts` migrate to prep=2 in both layers. Old duration keys are dropped.
- Integer-tenths interval math has no float artifacts. The squat ratio summary includes prep and matches the native duration math.
- Lifecycle: listeners and controllers are disposed and `mounted` is checked. There is no exercise-id branching in `lib/`, and no stray '박' in user-facing strings.
- Wheel picker: no stale closure, dismiss discards the choice, and initial item and range are correct.

Assets, build and tests
- Audio assets `exhale`, `inhale`, `tick_active` and `tick_return` exist under `assets/audio/rendered/`, and only `rendered/` is bundled. All requested `_dot.png`/`_glow.png` design assets exist.
- `.gitignore` covers signing material and build output. `pubspec` has only `flutter` and `flutter_lints`, with a lockfile.
- Tests cover the squat prep ratio and silent tick in the plan, stepper and wheel, legacy migration, foreground resume with a failing snapshot, audio failure retry, and back-press sending `stop`.
- The guidance feature (동작 안내) was removed from the Swift sources and tests, and `kBracingPrepMinTenthsOfSecond` is gone everywhere.

## Could not be verified

- On-device audio behavior: nobody ran the app on a device, so none of the following was verified.
  - Tick, cue and voice audibility and mixing.
  - Whether "하나" is intelligible over the squat bracing cue.
  - Audio-session activation and deactivation, and behavior after interruptions or a media-services reset.
- Screen-locked and background behavior: nobody could verify that the silent volume-0 keep-alive stream keeps the app running while the screen is locked or the app is backgrounded. Lock-screen Now Playing controls were not checked either.
- Pause/resume feel on a real device, including the resume-at-beat-0 cue gap (L1). It is confirmed by reading code only.
- Landscape rendering of the wheel sheet (M1), the large-text overflow (L6), and VoiceOver output (L7). These come from layout reading, not from a run.
- Foreground-resume ring drift (N5), which was not tested by backgrounding.
- Xcode XCTests were not executed. Only Dart `analyze`, `test` and `format` were run.
- Android: nothing was built or run. Gradle and Kotlin plugin wiring (AGP 9.0.1 built-in Kotlin) is a "probably fine" read-only judgment.
