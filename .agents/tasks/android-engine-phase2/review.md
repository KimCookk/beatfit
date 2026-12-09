# Native Android engine phase 2: SoundPool, TextToSpeech, mediaPlayback service, focus

Replaces the Android `unsupported` stub with the real engine. A process-singleton `EngineHost` runs the phase 1 `WorkoutEngine` on a `rep_breath.engine` HandlerThread. `SoundBank` plays ticks and cues through SoundPool, `VoiceGuide` wraps TextToSpeech with the ko-KR guard, `WorkoutService` is a `mediaPlayback` foreground service that owns the notification, MediaSession and wake lock, and `FocusController` pauses on focus loss and noisy routes. This is the second review pass; the two blocking findings from pass 1 (dropped preview tick, TTS never recreated) and the stale terminal snapshot and unsynchronized service state findings are fixed in a191613.

Watch for: (1) `setForegroundServiceBehavior` needs API 31 but `minSdk` is 26, so every session start crashes with `NoSuchMethodError` on Android 8 to 11 before `startForeground` runs (confirmed, `lintDebug` reports it as a `NewApi` error; the Android 15 test device cannot show it). (2) The 60 s TTS idle release can fire while a start is waiting for TTS init and then produces a false "no Korean voice" error after a 5 s stall (likely, rare timing). (3) The on-device re-check requested for this pass was not possible: device R5CRA0NPQSJ is not listed by `adb devices`, so that part is NOT RUN here and rests on the coder's saved logs.

**Verdict**: NEEDS_CHANGES

## High-level view

Gates reproduce. `fvm flutter analyze` is clean, `fvm flutter test` passes 168, `dart format` changes 0 files, `./gradlew :app:testDebugUnitTest --rerun-tasks` ran 109 tests with 0 failures (85 phase 1 plus 24 new), and `:app:assembleDebug` succeeds. Nothing changed under `ios/Runner`, `lib`, `store`, the old `.agents/tasks` leftovers, applicationId or namespace. The nine commits sit on main, and the repository has no remote, so nothing was pushed.

I found no engine-state access off the engine thread and no `sink.success` off the main thread. Focus and noisy-route pauses are session-id guarded and reminder and gap utterance callbacks are generation-guarded. Countdown and rep-count utterance callbacks are re-posted but carry no generation, which matters only for a stale `ERROR_SERVICE`. Engine code has no exercise ids and nothing emits `unsupported` on Android (the enum value in `WorkoutEngine` is phase 1 and unused).

On Android 15 the FGS permissions, manifest type and `startForeground` ordering are right. The API 31 call above breaks the same path below API 31. The debug hook is source-set gated and absent from the profile manifest and dex.

Jitter tables in `verification.md` reproduce exactly from the saved logcat, and all audible items are listed as MANUAL — NOT RUN. The measured runs predate the pass 1 fixes, and the post-fix locked check is three dumpsys samples over 3.4 minutes with no tick log.

<details>
<summary>Issues (9)</summary>

1. **API 31 call with minSdk 26** (confirmed, blocking) — `NotificationFactory.build` calls `setForegroundServiceBehavior`, which crashes service start on API 26 to 30. Guard it with `SDK_INT >= S` (the behavior is already the default below 31 for this use) and keep lint's `NewApi` clean.
2. **Idle release races a waiting start** (likely, non-blocking) — `idleRelease` is only cancelled after the TTS wait, so it can call `voice.shutdown()` mid-wait, after which nothing recreates TTS and the start ends in the Korean-voice error after 5 s. Cancel it at the top of `beginOnEngine` and call `ensureCreated` on every poll.
3. **Countdown and rep-count callbacks are not generation-guarded** (possible, low) — a stale `ERROR_SERVICE` for a `cd-` or `rc-` id from an earlier session would call `fail` on the current session and discard its TTS. Encode the generation in those ids.
4. **TTS init callback has no instance identity** (possible, low) — an init callback from a discarded instance would mark a newly created instance as ready. Capture the instance in the callback and compare it.
5. **Lost start after an Activity restart during the permission dialog** (possible, low) — `pendingStart` lives in the Activity, so a process or Activity death while the dialog is open drops the start after Dart has already returned success. Keep the plan in `EngineHost` or surface a snapshot.
6. **Logging cost and first-tick artifact in release** (confirmed, low) — `RepLog.d("...")` builds its string before the `ENGINE_LOG` check on the engine thread, in release too, and the first tick of each session logs `sched_ns=0` with a bogus multi-hour `late_us`. Make `RepLog` inline with a lambda and skip the lateness line when `currentSchedNs == 0`.
7. **Post-fix evidence is thin** (confirmed) — final-code locked evidence is three dumpsys samples; tick continuity, jitter and the audio-priority comparison come from pre-fix builds, and the two locked runs differ in length (6.6 and 3.9 min). The focus line in `fix-locked-dumpsys.txt` is an event-log history entry, not the live focus stack. Re-run a short locked tick log on the final build when the device is back and state the caveat in `verification.md`.
8. **Device re-check not performed in this pass** (confirmed) — R5CRA0NPQSJ was absent from `adb devices` on every attempt, so start, foreground type and clean stop were not re-observed here.
9. **Untested production paths** (confirmed) — no test or device run covers `EngineHost` begin/stop ordering, `VoiceGuide` generation filtering, TTS failure, a real focus loss, a real noisy-route event or Activity re-attach. The "3 PendingIntents defined" claim in `verification.md` is inaccurate: each build creates only the two valid actions.

</details>

<details>
<summary>Details</summary>

## setForegroundServiceBehavior on a minSdk 26 app

`NotificationFactory.build` ends its builder chain with `.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)`. That method was added in API 31. `android/app/build.gradle.kts` sets `minSdk = 26`, and `./gradlew :app:lintDebug` fails with `NotificationFactory.kt:46: Error: Call requires API level 31 (current min is 26) [NewApi]`. The service calls `factory.build` as the first thing in `onStartCommand`, before `startForeground`, so on Android 8 to 11 the process dies with `NoSuchMethodError` and the system also reports a missing `startForeground`. The test device runs Android 15, so no log in `verification.md` could show it. The Play listing will install on the affected versions, so this blocks. The fix is a version check around the call; the immediate behavior is the default for API 26 to 30 foreground services.

## TTS idle release against a waiting start

`attach` and every released session schedule `scheduleTtsIdleRelease`, which calls `voice.shutdown()` after 60 s when no session exists. `beginOnEngine` creates TTS and polls `v.ready` every 50 ms for up to 5 s, and it removes the idle callback only after that wait ends. If the 60 s mark lands inside the roughly 0.7 s init window seen in `fix-preview-run.txt` (create at 10:53:50.371, init at 10:53:51.112), `shutdown` discards the instance, `ready` stays false, `first` is false so nothing recreates it, and the loop times out. The session then starts with `hasKoreanVoice == false` and the user sees the Korean-voice error after a 5 s stall, although the voice is installed. A second tap works. The window is under 2% of an idle cycle, so I rate it non-blocking. Cancelling the callback first thing in `beginOnEngine` and calling `ensureCreated` on each poll closes it.

The same shutdown path leaves one smaller gap. `onInit` reads the current `tts` field, not the instance that called back, so a late init callback from a discarded instance would flip `initDone` on a fresh one. That needs a shutdown before init completes, which the 60 s timer makes unlikely.

## Utterance guards for countdown and rep-count speech

Reminder and gap utterances carry the generation in their ids and are dropped when it is stale. `cd-` and `rc-` ids carry none, so `TtsErrorPolicy.generationOf` returns null and the callback is always accepted. Their `onStart`, `onDone` and `onStop` do nothing, but `onError` with `ERROR_SERVICE` reaches `handleError`, takes the "non-reminder" branch and calls `fatal`, which fails whatever session is current and discards its TTS. A stale error needs the speech service to die after a session ended with an utterance still queued, so I rate it possible and low. A generation in these ids, covered by the existing `generationOf` test, would close it.

## Permission dialog and a start that exists only in the Activity

`MainActivity.startSession` stores the plan in `pendingStart` and sets the "asked" flag before the dialog opens, and `onRequestPermissionsResult` starts the session. Dart already received `result.success(null)`. If the Activity is destroyed with the dialog open, the plan is gone, the flag stays set, and the Flutter session screen waits for snapshots that never come. The Activity handles most configuration changes itself, so this needs process death or a manual kill. It is the one place where "never blocks the session" depends on Activity state.

## Logging cost and the first-tick artifact

`RepLog.d` is a plain function, so the string templates in `HostClock.schedule`, `LoggingTickPlayer.tick` and `SoundBank.play` are built on the engine thread for every timer and tick in release builds, then discarded. The cost is small but sits on the timing path the jitter runs measure in profile. The first tick of every session runs outside a scheduled task, so `currentSchedNs` is 0 and the log line prints `sched_ns=0 late_us=12146374560` (`fix-preview-run.txt`). The coder's windows start after it, but anyone computing statistics over a whole session will include it.

## Evidence and what could not be re-checked

I ran `jitter.py` on `profile-run-full.txt` and `profile-run2-full.txt` over the stated windows. The four rows match `verification.md` to the digit (130, 397, 109 and 233 ticks; means 12.4, 18.8, 11.0 and 17.3 ms; max 33.6, 63.9, 25.8 and 40.4 ms), and the scheduled span equals the tick count minus one in each window, so no tick was missed. The raw files are logcat threadtime output with real pids and tids, and the reminder gap, squat preparation and denied-notification claims match their logs.

Three limits apply. The profile runs came from builds before a191613, so the service threading, sound-wait and TTS recreation changes have no tick-level locked evidence, and run 1 (6.6 min) and run 2 (3.9 min) are different lengths, so the 63.9 to 40.4 ms improvement attributed to audio priority is suggestive only. The post-fix locked file holds three dumpsys samples (foreground type 0x2, `Dozing`, wake lock held at 8 s, 1m49s and 3m29s) and notes the adb drop. Its focus lines are event-log history, not the focus stack. And this pass could not touch the device. `adb devices -l` returned an empty list on three attempts spaced over several minutes, and `-s R5CRA0NPQSJ` answered "device not found", so the start, foreground-type and clean-stop re-check is NOT RUN. Audibility was not judged by anyone: `verification.md` lists tick clarity, cue timing, voice quality, Korean number pronunciation, Bluetooth, ducking, call and alarm pause, noisy-route pause, hardware media keys, Activity re-attach, 30-minute run, release build and a no-Korean-voice device as MANUAL — NOT RUN.

## Test coverage

The JUnit tests cover only pure pieces. Nothing exercises `EngineHost` ordering, `VoiceGuide` filtering, `FocusController`, the service, or a TTS failure. The skip-on-error and engine-death branches ran only in JVM tests, never on the device. `verification.md` says three PendingIntents are defined; `NotificationFactory.build` creates only the pair valid for the state, so at most two exist per notification.

## Test hook and build flags

`DebugControlReceiver` is source-set gated (`src/debug/AndroidManifest.xml`), not `BuildConfig.DEBUG` gated, and is listed in `verification.md`. The profile merged manifest and all six profile dex files have 0 hits for it. A release build was not possible (signing variables unset), so the release manifest was not inspected directly; `ENGINE_LOG` is true for debug and profile and false for release, so profile builds log.

</details>

<details>
<summary>File map</summary>

Full diff: `git diff 24c7a3a..HEAD`.

- `android/app/build.gradle.kts`: buildConfig on, `ENGINE_LOG` flag
- `android/app/src/main/AndroidManifest.xml`: FGS, wake lock and notification permissions, mediaPlayback service, TTS query
- `android/app/src/debug/AndroidManifest.xml`, `.../DebugControlReceiver.kt`: debug-only adb control hook
- `.../MainActivity.kt`: channels onto `EngineHost`, one-time POST_NOTIFICATIONS request
- `.../WorkoutService.kt`: real foreground service replacing `RepAudio`
- `.../host/EngineHost.kt`: engine thread, session lifecycle, TTS and sound wait
- `.../host/VoiceGuide.kt`, `TtsErrorPolicy.kt`: TextToSpeech wrapper and error decisions
- `.../host/SoundBank.kt`, `SoundKeyMap.kt`: SoundPool playback with AudioTrack fallback
- `.../host/FocusController.kt`, `InterruptionPolicy.kt`: audio focus and noisy-route pause
- `.../host/NotificationFactory.kt`, `NotificationText.kt`, `SessionMediaSession.kt`: notification, text, MediaSession
- `.../host/HostClock.kt`, `RepLog.kt`, `Snapshots.kt`, `WorkoutController.kt`: clock and scheduler, logging, snapshot helpers, start entry
- `android/app/src/test/.../host/*Test.kt`: six JVM test files
- `README.md`: English-voice statements and unverified bullets updated
- `.agents/tasks/android-engine-phase2/`: plan, verification, logs, screenshots, scripts

</details>
