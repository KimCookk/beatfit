# Android engine phase 2: verification

Device: Samsung Galaxy Z Flip3 SM-F711N, serial R5CRA0NPQSJ, Android 15, ko-KR, only `com.google.android.tts`.
Only `com.kts.beatfitapp` was installed, launched, force-stopped or had a permission revoked. The only `pm revoke` was POST_NOTIFICATIONS (check e); the permission was `granted=false` before the first start dialog and is left denied. No `settings put`, `cmd`, Doze or battery changes, no reboot. Evidence: `logs/`, `screenshots/`, `plans/` (plan JSON for the debug hook), `jitter.py`, `dbg.sh`, `adb-r5cra.sh`, `shot.sh`.

Nothing audible was judged. I cannot hear audio. Every statement below comes from logcat, dumpsys or screenshots.

## Commits (base 24c7a3a, nothing pushed)

| Feature | Commit |
|---|---|
| F1 SoundBank, RepLog, ENGINE_LOG | f99668e |
| F2 VoiceGuide, TtsErrorPolicy | a0d5005 |
| F3 EngineHost, channels, debug hook | 391f920 |
| F4 WorkoutService, notification, MediaSession, wake lock | b0a7838 |
| F5 focus, noisy route, TTS death | b737ffa |
| F6 README | c2765b6 |
| fix: engine thread at audio priority | e9ae9c1 |
| F7 docs (this file and artifacts) | the commit that adds this file |

## Gates (final code, run after the last code commit e9ae9c1)

| Gate | Result |
|---|---|
| `fvm flutter analyze` | No issues found |
| `fvm flutter test` | 168 passed (`logs/gates-flutter.txt`) |
| `dart format --output=none --set-exit-if-changed lib test` | 23 files, 0 changed |
| `cd android && ./gradlew :app:testDebugUnitTest --rerun-tasks :app:assembleDebug` | BUILD SUCCESSFUL. 108 JUnit tests, 0 failures (85 phase 1 + 23 new: SoundKeyMap 4, WavPcm 2, TtsErrorPolicy 7, HostClock 3, NotificationText 3, InterruptionPolicy 4) |
| Release-type build | Not run: signing env missing (`ANDROID_KEYSTORE_PATH` is unset). The build file refuses release tasks without it. |
| Swift XCTest, iPhone 17 Pro simulator 8E39496F-78DB-4BF8-9592-E3A4C56417D2 | `xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'id=8E39496F-…' -only-testing:RunnerTests CODE_SIGNING_ALLOWED=NO`: `** TEST SUCCEEDED **`, 74 distinct test cases passed, 0 failed (`logs/xctest.txt`). The phase 1 record says 75; I did not find which case differs, and none failed. |
| `git diff 24c7a3a -- ios/Runner lib store` | empty |

`fvm flutter build apk --debug` and `--profile` both built and installed. The profile APK contains no `DebugControlReceiver` (0 dex string hits); the debug APK has it.

## Build flag and debug hook (listed as required)

- `BuildConfig.ENGINE_LOG`: true for debug and profile, false for release (`android/app/build.gradle.kts`). Profile logs because timing runs use it.
- `DebugControlReceiver` (`android/app/src/debug/...`, declared only in `src/debug/AndroidManifest.xml`, `exported=true`): `DEBUG_START --es plan <json>`, `DEBUG_PAUSE/RESUME/STOP`, and `DEBUG_SVC_PAUSE/RESUME/STOP`, which send the same Intent the notification buttons use. Used only for checks f, g and the service-intent route in d. The 2-minute and 6.5-minute timing runs and check e drove the real Flutter UI with `input tap`.
- Android never emits `unsupported`: `RepAudio` is deleted and no snapshot in any log has that state.

## Findings by scope item

**1. SoundBank.** `openFd` works on the uncompressed WAVs: all four clips log `path=openFd key=flutter_assets/assets/audio/rendered/<name>.wav`, and the AudioTrack fallback was never used. SoundPool load callbacks: `soundpool loaded name=tick_active|tick_return|inhale|exhale ... status=0` (`logs/f3-reminder4-foreground.txt`). Squat prep phase logs `tick-silent src=''` with no tick, and an `inhale` play line (`logs/final-squat.txt`). Stop logs `soundpool released`. The `exhale` clip is loaded and played in the same way.

**2. Voice.** `tts init status=0 koKR=1 setLanguage=1 engine=com.google.android.tts available=true`. `isLanguageAvailable(Locale.KOREA)` returned a real result (1), so the `<queries>` TTS_SERVICE entry works on Android 15 and the manifest needed no change. The missing-voice path (no ko-KR data) could not be induced because the device has the voice; it is covered only by the phase 1 engine test with a fake `Voice`. Reminder with 4 cues (`logs/final-reminder4.txt`, `logs/final-reminder-gap-analysis.txt`): cue onDone to next cue onStart is 0.803 s, 0.801 s and 0.802 s. The gap is a `playSilentUtterance` with its own onStart and onDone. The last cue gets no gap, and the stage advances (state=transition) within 1 ms of the last cue's real `onDone`. No `tts onError` occurred in any run, so the skip-on-error path ran only in JVM tests. Countdown `삼`, `이`, `일` and rep counts `하나`, `둘`, `이백육십삼` were spoken with callbacks arriving (`onStart`/`onDone` per utterance).

**3. Service.** `dumpsys activity services`: `isForeground=true foregroundId=1001 types=0x00000002` (mediaPlayback), notification `channel=workout ... category=transport actions=2 vis=PUBLIC`, title `비트핏`, text `운동 중 · 내리기 · 4회`. Action labels `일시정지` and `정지` while active, `재개` while paused (two PendingIntents are built per notification, pause/resume and stop). `dumpsys media_session` listed `rep_breath.session` with `active=true`. `dumpsys power` showed `PARTIAL_WAKE_LOCK 'rep_breath:session'` while active. It showed no lock after pause and after stop.

**4. Interruptions.** `dumpsys audio` showed an entry `pack: com.kts.beatfitapp ... gain: GAIN_TRANSIENT_MAY_DUCK ... usage=USAGE_MEDIA content=CONTENT_TYPE_MUSIC` during a session (count 1), still 1 while paused (focus held through pause, wake lock 0), and 0 after stop (`focus abandon` logged). A real focus loss, noisy-route and TTS-engine-death event could not be induced without touching other apps or hardware. Their decisions are JVM-tested only.

**5. Threading.** `rep_breath.engine` HandlerThread (audio priority after e9ae9c1) owns all engine calls, which the log thread ids show (`RepEngine` lines use one tid different from the main tid). Snapshots go to the sink on the main thread. Not exercised: Activity recreation re-attach on the device (code path only: `attachSink` re-emits the last snapshot; a fresh app launch showed the stopped/idle state).

**6. unsupported.** Replaced as above.

**7. Logging.** `tick src= sched_ns= fire_ns= late_us=`, `timer sched_ns= fire_ns= late_us=` for every timer (beats, heartbeat and phase end), `snapshot state=...` per transition, and lifecycle lines for `svc`, `wakelock`, `focus`, `tts`, `soundpool`, `mediasession`.

**8. README.** Changed only the English-voice statements and the "not verified" bullets.

## (c) Jitter, profile build, driven through the real UI

Definitions are in `jitter.py`: `late = fire_ns - sched_ns` of each tick line; interval error = actual spacing minus scheduled spacing of consecutive ticks. This measures timer lateness on the engine thread at the moment `SoundPool.play` is called, not audio output latency.

Run 1 (engine thread default priority, session 08:27:34 start, 1.0 s beat, tick every 1 s):

| Window | Ticks | late mean | late p95 | late max | interval error p95 / max (abs) | Missed ticks |
|---|---|---|---|---|---|---|
| Screen on 08:27:37-08:29:50 | 130 | 12.4 ms | 27.7 ms | 33.6 ms | 26.0 / 30.7 ms | 0 (span 129 s, 130 ticks) |
| Screen off 08:29:51-08:36:28 | 397 | 18.8 ms | 42.7 ms | 63.9 ms | 40.4 / 61.6 ms | 0 (span 396 s, 397 ticks) |

Run 2 after the audio-priority fix (e9ae9c1):

| Window | Ticks | late mean | late p95 | late max | interval error p95 / max (abs) | Missed ticks |
|---|---|---|---|---|---|---|
| Screen on 08:38:36-08:40:25 | 109 | 11.0 ms | 24.1 ms | 25.8 ms | 22.2 / 24.4 ms | 0 |
| Screen off 08:40:27-08:44:20 | 233 | 17.3 ms | 34.2 ms | 40.4 ms | 31.4 / 37.7 ms | 0 |

No drift accumulates (deadlines are anchored, scheduled span equals tick count). Locked run 1 lasted about 6.6 min and run 2 about 3.9 min. In run 1 at 08:36:25, `dumpsys` still showed `isForeground=true types=0x2`, the `rep_breath:session` wake lock `ACQ=-8m50s`, and the focus entry; the tick log continued to the end. The 5-minute locked requirement is met by run 1. The 1 ms rounding in `uptimeFor` is a small part of the lateness. I did not find the cause of the remaining 10-20 ms mean (earlier debug-build runs with the screen on measured about 2-5 ms per tick); only the measurements are claimed. An earlier accidental screen-on run lasted about 26 minutes (rep 552 on screen, `screenshots/f7-running-session-profile.png`) and was never interrupted, but its log was not kept.

The device has no lock-screen credential, so "locked" means screen off (`mWakefulness=Dozing`). The screen turned on with the app in front.

## (d) Pause, resume, stop

- Media card (Samsung shows the MediaStyle notification as a media player card under "실시간 정보") `||` tap: `snapshot state=paused`, `wakelock release`, notification action became `재개`. `▶` tap: back to `firstPhase`, `wakelock acquire`. Screenshot `screenshots/f4-media-card-paused.png`. This is the MediaSession callback path.
- Notification action buttons: One UI replaces the notification with the media card, so the three buttons are not tappable by adb. The same Intents were sent through `DEBUG_SVC_PAUSE/RESUME/STOP` into `WorkoutService.onStartCommand`; pause, resume and stop took effect (`logs/f5-focus-service-actions.txt`).
- `input keyevent KEYCODE_MEDIA_PAUSE` / `KEYCODE_MEDIA_PLAY` did not reach the session (no state change). Hardware media keys: MANUAL — NOT RUN.
- App buttons (`일시정지`, `정지`) from the Flutter UI: stop worked. After each stop (app button, debug stop and service-intent stop) `dumpsys activity services com.kts.beatfitapp` was `(nothing)`, `dumpsys power` had no active `rep_breath:session` lock, `dumpsys audio` had 0 entries for the package, `dumpsys media_session` had 0 `rep_breath.session`, and the logcat shows `svc stopForeground+stopSelf`, `svc onDestroy`.

## (e) POST_NOTIFICATIONS

First tap on `운동 시작` in a fresh install showed the system dialog (`screenshot` seen in the session, not saved); I allowed it for the timing runs. Then `pm revoke com.kts.beatfitapp android.permission.POST_NOTIFICATIONS` (`granted=false`), force-stop, relaunch, tap `운동 시작`: the session ran (`logs/denied-run.txt`: 10 ticks in 15 s, `isForeground=true`, wake lock acquired, `snapshot` lines continue). The dialog did not appear again because the asked flag is set.

## (f), (g)

See Findings 2 and 1. Logs on the final code: `logs/final-reminder4.txt`, `logs/final-squat.txt`. Earlier F3 pass: `logs/f3-*.txt`.

## Carried-over phase 1 notes

- `phaseBeatCounts` key order UTF-16 vs scalar with more than 32 keys including supplementary characters: not verified.
- `org.json` leniency on device: `loadSettings` ran on the device on every UI launch (settings screen rendered stored values, e.g. 1.0 s interval, ratio 1:2, countdown 5 s); `saveSettings` round trip: not separately exercised or recorded.

## MANUAL — NOT RUN

Tick clarity, breathing cue timing against ticks, voice naturalness, Korean number pronunciation, Bluetooth latency, other-music ducking, incoming call and alarm pause (real focus loss), noisy-route pause (unplugging headphones), hardware media keys, notification action tap on a device that shows them, Activity recreation re-attach during a session, OEM battery policies on other devices, 30-minute run, release/AAB build (signing env missing), a device with no Korean voice data.

## Review iteration 1 fixes (CHANGES_REQUESTED)

Changes: `EngineHost` now creates the `SoundBank` and starts the engine only after all four clips are loaded (20 ms poll, 1.5 s cap); `VoiceGuide` discards the TextToSpeech object on init failure and on fatal errors so the next begin recreates it, and the host releases it after 60 s idle; `requestSnapshot` with no session replays straight to Flutter instead of through the service listener; `WorkoutService.onSnapshot` runs on the main thread (all service state is main-thread only, `finished` re-checked); utterance-id generation parsing moved to `TtsErrorPolicy.generationOf` with a JVM test (109 JUnit tests, 0 failures).

Device (R5CRA0NPQSJ, debug build, only `com.kts.beatfitapp` touched):
- Preview (`plans/preview.json`, `logs/fix-preview-run.txt`): `soundpool loaded` x4 status=0, then `session begin`, then `soundpool play name=inhale` and `play name=tick_active` at t=0. No `soundpool play skipped`. (This run started from the debug receiver with the app in the background, so the service start was refused and the engine ran through the documented no-service fallback; the Flutter asset lookup also fell back to the raw `flutter_assets/` path because no Flutter engine was running.)
- Screen-off run with the app in the foreground first (`logs/fix-locked-dumpsys.txt`): at ~3 s, ~103 s and ~203 s after `input keyevent POWER` dumpsys shows `isForeground=true foregroundId=1001 types=0x2`, `mWakefulness=Dozing`, `rep_breath:session` PARTIAL_WAKE_LOCK held (ACQ age growing 8 s, 1m49s, 3m29s) and a live `requestAudioFocus` entry. The adb connection to the device dropped after the third sample, so the fourth sample and the logcat of this window were not captured. Jitter figures remain those from the earlier profile runs. `logs/fix-locked-dumpsys-invalid-background-start.txt` is a discarded earlier attempt that ran without the service.
- Not run on device: TTS failure/recreation and a real focus loss (cannot be provoked without touching other packages or settings); covered only by the JVM policy tests.
