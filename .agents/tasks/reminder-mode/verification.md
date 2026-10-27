# Verification — 리마인더 모드 (Reminder Mode)

First implementation iteration (no `review.json` present — only `design-review.*`, which
pertained to the design phase and was already resolved in `design.md`). The feature was
implemented from scratch per `plan.md`.

Toolchain: `fvm` Flutter 3.44.4 stable / Dart 3.12.2 (matches `.fvmrc`).

## `fvm flutter analyze`

```
No issues found! (ran in 2.5s)
```

Zero errors, zero warnings. One `use_null_aware_elements` info was raised initially on the
guidance start-arg spread and fixed by using the null-aware map element form
(`'guidance': ?guidance`) in `NativeWorkoutPlatform.start`.

## `fvm dart format lib test`

```
Formatted 8 files (2 changed) in 0.06 seconds.
```

Only the two new/edited test files needed formatting; a re-run leaves no residual diffs.
`fvm flutter analyze` re-run after formatting still reports `No issues found!`.

## `fvm flutter test`

Full suite result: `+19 -2`. The only two failing tests are the pre-existing
settings-viewport hit-test failures, confirmed to fail identically on the clean baseline
(verified by stashing the implementation and re-running):

```
Failing tests:
  test/app_test.dart: audio failure returns to setup and allows a retry
  test/app_test.dart: preview, start, interruption, resume and stop preserve settings
```

These fail at `HEAD` without any of this change (both mis-hit-test list items in the default
800x600 harness viewport). They did NOT newly break. All other existing tests pass.

New/extended tests — all passing:

- `test/workout_test.dart`
  - extended `a new installation starts with the agreed breathing rhythm` to assert the default
    `toMap()` equals exactly the four timing keys + `mode: 'preparation'`, `exerciseId: 'ex1'`
  - `reminder mode + exercise survive a fromMap/toMap round-trip`
  - `legacy settings without mode/exercise fall back safely`
  - `copyWith updates mode and exerciseId independently`
  - `exercise catalog holds exactly the three test items` (운동1/운동2/운동3, 운동 1/운동 2/운동 3,
    `byId('bogus')`→first, `resolveId(null)`→'ex1')
  - start-arg group: guidance present for reminder+non-preview (`'운동 2'`), absent for
    preparation, absent for reminder+preview (mock `MethodChannel('rep_breath/control')`)
- `test/reminder_mode_test.dart` (new; self-contained `FakeWorkout`/`tapVisible`, tall viewport
  to avoid the known small-harness hit-test issue)
  - mode toggle defaults to 준비 모드, switches to 리마인더 모드 on tap, same
    `Semantics(selected:, inMutuallyExclusiveGroup:)` treatment as 시작 순서, 45px+ target
  - dropdown `onChanged == null` in preparation mode / non-null in reminder mode; exactly three
    items (`ex1`/`ex2`/`ex3`)
  - guidance phase render: label `운동1` + helper `자세를 준비하세요`, `ValueKey('workout-count')`
    `findsNothing`, `ValueKey('phase-progress-ring')` `findsNothing`, no exception

## iOS simulator build (full rebuild)

```
fvm flutter build ios --simulator
✓ Built build/ios/iphonesimulator/Runner.app   (Xcode build done, 17.4s)
```

Device `8E39496F-78DB-4BF8-9592-E3A4C56417D2` (iPhone 17 Pro) was already booted. Native Swift
changes (AVSpeechSynthesizerDelegate conformance, playGuidance/speakKorean, storage keys)
compiled cleanly. The app was installed and launched on the device.

### Simulator evidence (screenshots under this directory)

- `settings-preparation-mode.png` — settings screen, 모드 segment with 준비 모드 selected /
  리마인더 모드 available, exercise dropdown (disabled in prep mode) visible below it.
- `settings-reminder-mode.png` — settings screen with 리마인더 모드 selected (restored from
  persisted iOS `workoutSettings` after setting `mode=reminder` — confirms the native
  storage round-trip of the new keys).
- `session-guidance-phase.png` — the live reminder-mode guidance phase on device: exercise
  name `운동1` with helper `자세를 준비하세요`, no ring, no number, confirming the native guidance
  stage runs and then chains into the existing preparation countdown (observed `준비 2` on a
  prior frame).

Persisted plist inspected mid-run showed the new keys stored correctly:
`workoutSettings = { preparation=3, contractionHalf=2, releaseHalf=6, contractionFirst=true,
mode=…, exerciseId=ex2 }` — proving `validatedForStorage`'s six-key contract and
`saveSettings`/`loadSettings` round-trip for mode/exerciseId.

## Preparation-mode preservation

No change to `prepare`/`tick`/`playPhase`/number-speak paths on either platform. Guidance is
null/absent unless `mode == reminder && !preview`, so the preparation path is byte-for-byte
the prior flow. The extended default `toMap()` adds exactly `mode`/`exerciseId` and no other
keys; `guidance`/`preview` are never persisted.

## Follow-up requirement — short silent gap after guidance (reminder mode only)

User feedback: the preparation countdown started immediately after the Korean guidance TTS,
feeling rushed. Added a short silent gap (~1.0s) between the guidance utterance completion and
the preparation countdown. Flow is now: guidance TTS → (silent gap) → prep countdown (existing
tick/start beats + number voice) → main workout.

Tunable named constants, kept in parity:
- iOS `AppDelegate.swift`: `private static let guidanceGapSeconds = 1.0`
- Android `WorkoutService.kt`: `private const val GUIDANCE_GAP_MS = 1000L`

Code-path proof that the gap is reminder-only and leaves preparation-mode timing unchanged:

- The gap lives exclusively in the guidance-completion callback —
  `AVSpeechSynthesizerDelegate.speechSynthesizer(_:didFinish:)` (iOS) and the
  `UtteranceProgressListener.onDone` guidance branch (Android). Both callbacks only do work
  when the finished utterance is the guidance utterance (`currentPhase == "guidance"`, and on
  Android `id == guidanceUtteranceId && generation == guidanceToken`).
- In preparation mode `guidance` is `null`, so `playGuidance`/`speakGuidance` never runs, no
  `"guidance"` phase is ever entered, and the completion callback's guidance branch is
  unreachable. `prepare(...)` is reached by the exact pre-existing path with no delay inserted.
- The delay is a scheduled block (`DispatchQueue.main.asyncAfter` / `handler.postDelayed`)
  guarded by `status == "preparing" && currentPhase == "guidance"` (plus the Android
  generation token). A pause during the gap flips `status` to `"paused"` (and bumps
  `generation` on Android), so the delayed block no-ops and, because `currentPhase` is
  `"guidance"` not `"preparation"`, resume uses the standard fixed 3s countdown — exactly the
  existing mid-guidance pause rule, now also covering the gap window.

Re-verified after this change: `fvm flutter analyze` → `No issues found!`; `fvm flutter test`
→ `+19 -2` (same two pre-existing viewport failures only); `fvm flutter build ios --simulator`
→ `✓ Built` (full rebuild, 13.6s).

## Android build — environment blocker

`fvm flutter build apk --debug` could not complete in this environment: the disk is at 99%
(`df -h /` shows ~134Mi free), and Gradle failed at `mergeDebugNativeLibs` /
lock-file writes with "No space left on device" — not a code error (it progressed past Kotlin
compilation). Per the task's fallback guidance, native verification relies on the iOS simulator
build (which succeeds) plus analyze + tests. The Kotlin changes are standard (`private const
val` in the `RepAudio` object, a guarded `handler.postDelayed`) and mirror the iOS logic for
parity.
