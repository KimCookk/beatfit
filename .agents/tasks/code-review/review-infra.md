# Review, area C: tests, build config, housekeeping (HEAD a63a617)

## Command results (run from repo root, tree clean before and after: same 10 untracked `.agents` entries)

- `fvm flutter analyze`: **No issues found** (1.1 s).
- `fvm flutter test`: **All tests passed**, 133 tests, about 2 s. No `Future.delayed`, `Timer` or `DateTime.now` in test/, so timing flakiness is not a concern.
- `dart format --output=none --set-exit-if-changed lib test`: **0 changed**, exit 0.
- Not run: Xcode XCTests (`ios/RunnerTests/RunnerTests.swift`, 637 lines) and any Gradle build. Android compile status is therefore unverified (read-only inspection only).

**Verdict: APPROVED.** Nothing blocks installing or using the build. One MEDIUM (native settings persistence untested) and several LOW items.

## Findings

### 1. MEDIUM: Native settings validation/migration has no test (ios/Runner/AppDelegate.swift:620-660)
`validatedSettings` is the code that decides what the user's saved settings look like after launch: the legacy 2-entry to 3-entry `phaseBeatCounts` upgrade (squat prep default), clamps (interval 0.5-2.0, countdown 0-15, beats 1-5), the 32-entry/64-char key limits, and dropping old duration keys. Dart tests cover the Dart side of migration (workout_test.dart:117, :203), but `grep validatedSettings|loadSettings|saveSettings` in RunnerTests.swift finds nothing. A regression here would only show as settings silently resetting on the phone. It is `private` and instance-bound, so it is not directly testable today.
Fix: make `validatedSettings` a static/internal pure function and add XCTests for legacy pair, triple, NaN/huge values, and bool-as-number rejection.

### 2. LOW: Dart timeline mirror is only checked against itself and hand-copied numbers (test/support/session_timeline.dart, test/session_timeline_test.dart)
The mirror covers `startSequence`, `phaseDurationMs`, and tick offsets. The Swift side (AppDelegate.swift:146-170) matches today: same stage order and the same `interval_ms * beats` arithmetic. Swift tests repeat the same cases (TC-1, TC-2, TC-11, spec 25), so parity is held by copy-paste, not by a shared fixture. The one piece that is not mirrored faithfully is the "reminder present" predicate: Swift inlines `reminderEnabled && !isPreview && !messages.isEmpty` at AppDelegate.swift:713, while Dart has it in `startSequenceForPlan` (session_timeline.dart:63). The Swift copy is not covered by any XCTest. Also not mirrored (fine, native-only): `due()`, anchoring, heartbeat.
Fix: extract the predicate into `SessionTimeline` in Swift with an XCTest, or accept the risk and keep the header comment as is.

### 3. LOW: Native paths with no automated test anywhere
Swift tests cover the clock (`due`, anchors), plan validation, and the reminder speaker (including stop during reminder, RunnerTests.swift:537, :579). Not covered by any test, Swift or Dart: pause/resume in the engine (Dart only checks UI with a fake, app_test.dart:121-126), audio interruption handling, squat prep mapping to the breathing cue and the silent tick (AppDelegate.swift:907-916 phase kind mapping; the empty-tick-source skip at :1369/:1578 is only implicitly relied on), and stop while in countdown/transition. The Dart test at build_plan_test.dart:78 pins that prep sends `metronomeTickSource: ''`, and the Swift side does skip empty names (AssetLoader returns nil), so the contract holds by reading. It is just not tested end to end.
Fix: add a pure-function XCTest for the phase-kind mapping and for "empty tick source plays nothing"; engine pause/resume needs a device check.

### 4. LOW: Source-text tests are brittle (test/exercise_reminders_test.dart:109-169)
These tests read `ios/Runner/AppDelegate.swift` and assert it does not contain any exercise id (e.g. `squat`, `legPress`) or cue text. They depend on the working directory being the repo root, and any harmless Swift comment containing "squat" fails the build. They pass today.
Fix: keep the cue-text check, drop the bare exercise-id substring check or scope it to string literals.

### 5. LOW: Four copies of the fake platform in tests (test/app_test.dart:9, reminder_mode_test.dart, ring_reverse_test.dart, settings_scroll_test.dart)
Each re-implements `WorkoutPlatform`. When the interface changes, four files must be edited and they can drift.
Fix: move one `FakeWorkout` into `test/support/`.

### 6. LOW: Uncommitted `.agents` leftovers
`git status` shows 10 untracked entries: `.agents/tasks/i18n/`, `.agents/tasks/phase-voice-cue/` (abandoned, reverted feature), and review files for ratio-naming, reminder-mode, ring-reverse, scroll-affordance. 73 `.agents` files are tracked, including several ~650 KB PNG screenshots, so the repo carries about 3 MB of review artifacts next to 109 total tracked files.
Fix: commit the useful review docs, delete or ignore `phase-voice-cue/`, and avoid committing screenshots.

### 7. NIT: Android defaults differ from iOS (android/.../WorkoutService.kt, `loadSettings`)
Android defaults `exerciseId` to `"chestPress"`; iOS returns `""` (AppDelegate.swift:640) and Dart falls back itself. Harmless because Android never runs a session. Android `applicationId` is `io.github.kimcookk.repbreath` but the namespace and package are `...rep_breath` (build.gradle.kts); valid, only confusing. `org.jetbrains.kotlin.android` is declared in settings.gradle.kts but not applied in the app module; with AGP 9.0.1 built-in Kotlin this is probably fine (possible, not built).
Fix: none required; align defaults if you ever touch it.

### 8. NIT: Stray local files
`flutter_01.log`, `rep_breath.iml`, `build/`, `tool/__pycache__` exist locally but are all ignored (`*.log`, `*.iml`, `/build/`, `*.pyc`), so they are not tracked. No action.

## Verified OK
- Android stub keys match the Dart contract: settings keys `exerciseId`, `beatIntervalSeconds`, `phaseBeatCounts` (2 or 3 entries), `countdownSeconds`, `reminderEnabled`, `breathingCueEnabled` equal `ExerciseSessionConfiguration.toMap/fromMap` (exercise.dart:477, :514); snapshot keys `state`, `repCount`, `currentPhaseLabel`, `isPreview`, `message` and state strings `unsupported`/`stopped`/`idle` match `SessionSnapshot.fromMap` and the `SessionState` enum. Android clamps match iOS. Channel names and method set (`loadSettings`, `saveSettings`, `start`, `pause`, `resume`, `stop`, `requestSnapshot`) match lib/workout.dart.
- Audio assets: iOS loads `assets/audio/rendered/<name>.wav`; present are `exhale`, `inhale`, `tick_active`, `tick_return`. `pubspec.yaml` bundles only `rendered/` (source mp3s not shipped). Design PNGs: every `_assetState` used with `_dot.png`/`_glow.png` (contraction, release, preparation glow, paused) exists; `preparation_dot.png` is absent but never requested (countdown/reminder/transition use `dotAsset: null`, session_screen.dart:219-251).
- Info.plist has `UIBackgroundModes: audio`. Signing untouched.
- `.gitignore` covers signing material (`*.p12`, `*.mobileprovision`, `.local/`, `key.properties`, keystores) and build output. No large binaries tracked outside `.agents` and the font (860 KB) and design PNGs (1.7 MB).
- pubspec: only `flutter` and `flutter_lints ^6.0.0`, lockfile present, no unnecessary dependencies. analysis_options uses the default flutter lints.
- Tests do cover: squat prep ratio and silent prep tick in the plan (build_plan_test.dart:78-105), stepper/wheel picker, legacy settings migration (workout_test.dart:203), foreground resume with a failing snapshot, audio failure retry, back-press sends `stop`.
