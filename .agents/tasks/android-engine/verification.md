# Android engine phase 1: verification

Base HEAD 275718b. Commits: 95cc8a2 (F1), e7f95c0 (F2), cfc3f26 (F3), 9ea3faa (F4), 0dff9d9 (F5), 7bb6a3e (F6).

## Results

| Check | Command | Result |
|---|---|---|
| Kotlin JUnit | `cd android && ./gradlew :app:testDebugUnitTest` | BUILD SUCCESSFUL, 85 tests, 0 failures |
| Swift XCTest | `xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'platform=iOS Simulator,id=<iPhone 17 Pro Max>' -only-testing:RunnerTests CODE_SIGNING_ALLOWED=NO` (in `ios/`) | TEST SUCCEEDED, 75 tests passed (63 existing + 12 new vector tests) |
| Dart | `fvm flutter test` | 168 passed (164 existing + 4 vector tests) |
| Analyze / format | `fvm flutter analyze`, `dart format --output=none --set-exit-if-changed lib test` | no issues, no changes |
| Android compiles | `fvm flutter build apk --debug` | built `app-debug.apk` |

Kotlin JUnit breakdown: SessionTimelineVectorsTest 14, ReminderSpeakerTest 10, SessionTimelineEdgeTest 8,
SettingsStoreTest 8, PhaseClockTest 12, WorkoutEngineTest 33.

Shared vectors: `test/vectors/engine_vectors.json`, 221 cases in 13 groups (startSequence 7, phaseDurationMs 7,
beatDeadlines 6, due 15, nextAnchor 6, beatIndex 6, breathingCueShouldFire 6, acceptsReminderCallback 4,
reminderStalled 5, validatePlan 68, validatedSettings 48, sinoKorean 18, ordinal 25) plus a constants block.
Consumers: Kotlin (all groups), Swift (all except sinoKorean/ordinal), Dart (startSequence, phaseDurationMs,
beatDeadlines, the only groups `test/support/session_timeline.dart` mirrors). Expected values were written by hand,
and Kotlin and Swift agreed on all of them on the first run.

## Findings (no iOS runtime code was changed)

1. Swift `validatedSettings` accepts `reminderEnabled: 1` / `breathingCueEnabled: 0` as booleans when the value is an
   `NSNumber` (Swift `as? Bool` bridges 0/1 numbers). A probe vector run through the Swift test failed that way. The
   Kotlin port is strict (`Boolean` only) and falls back to defaults, which is what the existing Swift test
   `testWrongTypedTogglesFallBackToDefaults` expects for native Swift ints. Not user-visible: Dart always sends real
   bools. The probe was not kept in the vectors. Not an iOS fix candidate unless the Dart contract changes.
2. The legacy 2-entry to 3-entry `phaseBeatCounts` migration (prep default 2) lives in Dart
   (`ExerciseSessionConfiguration.fromMap`). Swift and the Kotlin port both keep pairs unchanged. This deviates from
   the brief's wording, which listed the migration under `validatedSettings`, and matches iOS.
3. `VoiceGuide.sinoKorean/ordinal` are file-private in `AppDelegate.swift`, so Swift cannot consume the
   `sinoKorean`/`ordinal` vector groups without a runtime change. Kotlin does. Swift/Kotlin equivalence of the Korean
   numbers is therefore by code reading only.
4. Clock times are `Long` (Swift `UInt64`). Vectors stay within `Long` range. Saturation at the `Long` limits is covered
   by Kotlin-only tests. Swift saturates at `UInt64.max` instead, so such results are not shared vectors.
5. Character counting for the 120-character reminder limit uses grapheme clusters (`BreakIterator`), like Swift's
   `String.count`. Vectors pin Hangul and combining sequences (`e` + U+0301, 120 accepted, 121 rejected). Emoji and
   other cases where JDK and Swift segmentation could differ are not covered.

## Deviations from the brief

- plan.md was reconstructed by this step because the planner's file was not on disk.
- Added `testImplementation("org.json:json:20240303")` in `android/app/build.gradle.kts` (alongside JUnit) so JVM
  tests can parse JSON; `android.jar` only has stubs.
- `SettingsStore` lives in `engine/` (uses `org.json`, no `android.*`), with a `SettingsStorage` interface; the
  SharedPreferences wrapper `SharedPreferencesStorage` is in the app package. Prefs file `settings`, key `workoutConfig`.
- The engine has no audio-session/keep-alive hooks (iOS `activate()`/keep-alive have no phase 1 Android counterpart).
- The Swift test class is appended to the existing `RunnerTests.swift`; the vector file is read via `#filePath`.

## Not verified (phase 2, needs a device)

- Anything audible: tick and cue playback (SoundPool), asset loading via `openFd`, tick jitter, Bluetooth delay.
- Real timers: `Handler`-based one-shot scheduling, ms accuracy, behavior under UI load. Phase 1 uses a virtual clock
  and scheduler only.
- TextToSpeech: initialization, ko-KR availability guard, utterance callbacks (`onStart`, `onRangeStart`, `onDone`)
  and their re-posting to the engine thread, the 0.8 s inter-cue gap, missing or killed TTS engines.
- Foreground service, notification, MediaSession, wake lock, `onTaskRemoved`, POST_NOTIFICATIONS.
- Screen-locked / backgrounded behavior, Doze, OEM battery policies.
- Audio focus and interruptions (calls, BECOMING_NOISY).
- EventChannel/MethodChannel threading (engine thread to main thread), process singleton, activity re-creation.
- The engine is not wired to `MainActivity`: the shipped app still emits `unsupported` on start (code unchanged;
  not exercised on a device). Settings channel methods now use `SettingsStore` (compiled, not run on a device).
- Release build / R8 behavior of the new classes.
- CI: the new `:app:testDebugUnitTest` step in `.github/workflows/check.yml` has not run on GitHub Actions.
