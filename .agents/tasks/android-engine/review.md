# Android engine phase 1: pure Kotlin core, SettingsStore and fake-driven WorkoutEngine

Phase 1 (E0..E3) adds a Kotlin port of the iOS `SessionTimeline`, `ReminderSpeaker` and Korean number helpers, a `SettingsStore` behind the existing settings channel, and a `WorkoutEngine` + `PhaseClock` that run only against fakes. Shared JSON vectors (221 cases) are read by Kotlin JUnit, Swift XCTest and Dart. The shipped Android start path is untouched and still reports `unsupported`. I re-ran every check myself and all pass.

Watch for: (1) Swift `validatedSettings` accepts NSNumber 0/1 as booleans while Kotlin is strict (possible, recorded in verification.md, not user-visible because Dart sends real bools); (2) `phaseBeatCounts` key ordering uses UTF-16 order in Kotlin and Swift String order in Swift, which only matters with more than 32 keys including supplementary-plane characters (possible); (3) Swift/Kotlin equivalence of the Korean numbers rests on code reading, since Swift's helpers are file-private.

**Verdict**: APPROVED

## High-level view

The scope matches the brief. E0 adds JUnit 4.13.2 and a test-only `org.json` dependency, one `TTS_SERVICE` `<queries>` entry and the CI step. No foreground-service permission or service declaration was added, and `applicationId` (com.kts.beatfitapp) and `namespace` (io.github.kimcookk.rep_breath) are unchanged.

The Kotlin core is a faithful port. Times are `Long` ns with saturating add and multiply and a `deltaNs` that cannot overflow. Bool is rejected as a number, NaN and infinity fall back to defaults, and half-away-from-zero rounding matches Swift's `rounded()`. Reminder length is counted in grapheme clusters via `BreakIterator`, like Swift's `String.count`. Compared line by line, `validatedSettings`, `validatePlan`, `due`, `nextAnchor`, `breathingCueShouldFire`, `StageTicket` and the Korean helpers have no semantic differences beyond the notes above.

`SettingsStore` stores one `workoutConfig` string in the `settings` prefs file, and every load and save goes through `validatedSettings`, including `runningCadence`. The old stub keys and clamps are gone from `WorkoutService.kt`. `RepAudio.start/pause/resume/stop` remain stubs.

`WorkoutEngine` mirrors the Swift `start()` order: stop everything, validate the plan, check the Korean voice, then bump generation and segment token and enter the start stages. Reminder callbacks are guarded by a `StageTicket`, and clock events by the segment token. The snapshot carries every key the Swift snapshot emits, and pause and resume keep the Swift freeze/re-anchor semantics. The engine has no exercise-id branching: the only `exerciseId` use is the settings passthrough, and `runningState` is derived from phase position.

Repo hygiene is clean. Only `ios/RunnerTests/RunnerTests.swift` changed under `ios/`, as additions (210 insertions, 0 deletions). The six commits plus the docs commit contain no `.agents/tasks` leftovers and no `store/` files. `play-store-release/` and `store/review-notes-en.md` are still untracked. The repo has no remote, so nothing was pushed.

<details>
<summary>Issues (4)</summary>

1. **Bool-as-NSNumber leniency in Swift (possible)** — Swift `validatedSettings` treats `1`/`0` NSNumbers as Bool while Kotlin does not. It is recorded in verification.md and not user-visible. Fix iOS only if a non-Dart caller ever appears.
2. **Key sort order beyond 32 keys (possible)** — Kotlin `sorted()` orders by UTF-16 code unit and Swift orders by Unicode scalar. The kept 32 keys could differ only with more than 32 keys that include supplementary-plane characters. Add to the not-verified list or add a shared vector in phase 2.
3. **Korean numbers not Swift-tested (confirmed)** — The `sinoKorean` and `ordinal` vector groups are Kotlin-only. I compared the code and it is identical. Make the Swift helpers internal in a later iOS change if you want a shared test.
4. **Test device record mismatch (confirmed)** — verification.md names an iPhone 17 Pro Max destination. The requested UDID on iPhone 17 Pro also passes. Update the note in a later pass.

</details>

<details>
<summary>Details</summary>

## Check results re-run for this review

`fvm flutter analyze` reports no issues. `fvm flutter test` passes 168 tests. `dart format --output=none --set-exit-if-changed lib test` reports 0 changes. `./gradlew :app:testDebugUnitTest --rerun-tasks` passes 85 tests with 0 failures and 0 skipped: PhaseClock 12, ReminderSpeaker 10, SessionTimelineEdge 8, SessionTimelineVectors 14, SettingsStore 8, WorkoutEngine 33. `compileDebugKotlin` and `assembleDebug` both succeed. `xcodebuild test -only-testing:RunnerTests` on UDID 8E39496F-78DB-4BF8-9592-E3A4C56417D2 reports TEST SUCCEEDED with 74 pass lines and 0 failures. The 75th pass line was garbled by interleaved xcodebuild output, and the test-name diff shows it is `testValidValuesPassThrough`. The 12 `SharedVectorTests` all pass, including `testValidatedSettings` and `testValidatePlan`.

## Settings parity and the Bool/NSNumber asymmetry

Swift reads booleans with `as? Bool` on an `Any` that may be an `NSNumber`. A bridged 0 or 1 therefore reads as a Bool, while the Kotlin port accepts only a real `Boolean`. Dart always sends real bools, so this is not user-visible. The coder recorded it in verification.md instead of changing iOS, as required.

The legacy 2-entry to 3-entry `phaseBeatCounts` migration stays in Dart, as in Swift, so native code keeps pairs. verification.md notes the deviation from the brief's wording.

## Verification record

verification.md has real counts for Kotlin (85), Swift (75) and Dart (168), all of which I reproduced, plus a specific not-verified list. The list covers audio, real timers, TTS, foreground service, Doze and OEM policies, channel threading, R8 and the unrun CI step. The settings channel methods are compiled but have not run on a device. Android's own `org.json` may differ from the JVM `org.json:json:20240303` used in tests on edge cases such as lenient parsing. That risk belongs to the phase 2 device pass.

</details>

<details>
<summary>File map</summary>

- `.github/workflows/check.yml`: adds the `:app:testDebugUnitTest` step.
- `android/app/build.gradle.kts`: JUnit and test-only org.json.
- `android/app/src/main/AndroidManifest.xml`: TTS_SERVICE `<queries>` entry.
- `.../rep_breath/SharedPreferencesStorage.kt`: prefs wrapper for `workoutConfig`.
- `.../rep_breath/WorkoutService.kt`: stub settings code replaced by `SettingsStore`.
- `.../engine/SessionTimeline.kt`, `KoreanNumbers.kt`, `ReminderSpeaker.kt`: pure ports.
- `.../engine/SettingsStore.kt`, `Ports.kt`, `PhaseClock.kt`, `WorkoutEngine.kt`: settings and engine.
- `android/app/src/test/.../engine/*`: fakes, vector loader and six test classes.
- `ios/RunnerTests/RunnerTests.swift`: `SharedVectorTests` only (additions).
- `test/engine_vectors_test.dart`, `test/vectors/engine_vectors.json`: Dart consumer and shared vectors.
- `.agents/tasks/android-engine/plan.md`, `verification.md`: task records.

Full diff: `git diff 275718b..24c7a3a`.

</details>
