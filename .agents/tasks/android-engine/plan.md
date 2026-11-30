# Android engine, phase 1 (E0..E3) plan

Pre-work HEAD: 275718b. Authoritative report: `.agents/tasks/play-store-release/report.md` (A, A.6-A.8, D).
Behavior source: `ios/Runner/AppDelegate.swift`, `ios/RunnerTests/RunnerTests.swift`.
The planner step's plan.md was never written to disk, so this plan was reconstructed from the brief.

Decisions
- Shared vectors: `test/vectors/engine_vectors.json`. Read by Kotlin (path `../../test/vectors` relative to the
  Gradle project dir, i.e. `rootProject`), Swift (relative to `#filePath`) and Dart (`test/` relative path).
  No pubspec change, no Xcode project resource change.
- Kotlin pure core: package `io.github.kimcookk.rep_breath.engine`, files under
  `android/app/src/main/kotlin/io/github/kimcookk/rep_breath/engine/`, zero `android.*` imports.
- Times are `Long` ns with saturating arithmetic (Swift UInt64 -> Kotlin Long; vectors stay within Long range).
- Legacy 2-entry -> 3-entry phaseBeatCounts migration (prep default 2) lives in Dart
  (`ExerciseSessionConfiguration.fromMap`); native `validatedSettings` keeps pairs (like Swift). Same in Kotlin.
- Shipped Android start/pause/resume/stop stay `unsupported`/`stopped`. Engine is not wired to outputs.

Features (one commit each)
| # | Feature | Verification |
|---|---|---|
| F1 | E0: JUnit dep, manifest TTS `<queries>`, CI step | `cd android && ./gradlew :app:testDebugUnitTest` (baseline succeeds with no tests) |
| F2 | E1: Kotlin pure core + vectors + JUnit | `./gradlew :app:testDebugUnitTest` |
| F3 | E1: Swift vector tests + Dart vector test | `xcodebuild test` (RunnerTests), `fvm flutter test` |
| F4 | E2: SettingsStore wired to settings channel | `./gradlew :app:testDebugUnitTest`, `fvm flutter build apk --debug` |
| F5 | E3a: engine ports + PhaseClock | `./gradlew :app:testDebugUnitTest` |
| F6 | E3b: WorkoutEngine + snapshot emitter, fakes | `./gradlew :app:testDebugUnitTest`, `fvm flutter build apk --debug`, `fvm flutter test` |

Results: `verification.md`.
