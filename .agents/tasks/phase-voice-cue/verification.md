# Verification: 동작 안내 (phase voice cue)

Commits: 1c74093 (Dart + settings + Android stub), 927e41f (iOS decode/validate/persist), 452ced1 (GuidanceSpeaker + engine hook + tests).

## Commands and results
| command | result |
|---|---|
| `fvm dart format --set-exit-if-changed lib test` | 18 files, 0 changed |
| `fvm flutter analyze` | No issues found |
| `fvm flutter test` | 133 tests, all passed |
| `cd android && ./gradlew :app:compileDebugKotlin` | BUILD SUCCESSFUL |
| `xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -sdk iphonesimulator -configuration Debug -destination 'platform=iOS Simulator,id=8E39496F-78DB-4BF8-9592-E3A4C56417D2' build` | BUILD SUCCEEDED |
| `xcodebuild test ... -only-testing:RunnerTests` | TEST SUCCEEDED (includes GuidanceSpeakerTests, GuidanceGuardTests, new validatePlan guidance tests, ReminderSpeakerTests unchanged) |

## Test coverage
- Dart: setting default ON, absent/non-bool migrates to ON, round trip, copyWith/withPhaseBeats keep flag; SessionPlan wire keys `guidanceText`/`guidanceCueEnabled`, round trip, absent flag -> ON; buildPlan copies text for all 7 exercises and the flag (preview too); catalog final strings, <=20 runes, NFC Hangul only; settings widget test (toggle right after 호흡 안내, ON by default, changes only itself); layout order test.
- Swift: validatePlan bounds (24 chars ok, 25 rejected, trimmed, non-string rejected, blank/null/missing = no cue), flag default/non-bool rejected, decode round trip with flag false, `guidanceStillValid` truth table; GuidanceSpeaker (overlap policy: idle, guidance interrupts guidance, rep queues and promotes/drops, newer pending replaces older, repStarted, phaseBegan, toggle-off never speaks, reset/stop silencing with late callbacks ignored, foreign handle, didCancel, 3 s lost-callback rule, validity only checked on promotion paths, ReminderSpeaker ignores guidance handles); guard tests: AppDelegate.swift contains no exercise ids and no cue literals.
- "Guidance never gates phase advance": GuidanceSpeaker exposes no completion callback to the engine and `handlePhaseElapsed` has no diff hunk (checked with `git diff -U0`). Engine-level ordering is by code review (engine is private and non-injectable).

## Final guidance strings
chestPress: 밀기 / 돌아오기; latPulldown: 당기기 / 돌아오기; shoulderPress: 밀어올리기 / 내려오기; legPress: 밀기 / 돌아오기; legCurl: 다리 접기 / 다리 펴기; bicepCurl: 팔 접기 / 팔 내리기; squat: 준비 (visible label 숨 들이쉬기 준비) / 내려가기 / 올라오기.

## Simulator
Ran on iPhone 17 Pro (8E39496F...). Screenshot `settings-guidance.png` shows 동작 안내 (ON) directly below 호흡 안내. To scroll in the screenshot I used a temporary, since reverted, auto-scroll edit in settings_screen.dart (not committed). The summary format "1 : 5 · 1회 3.0초" is unchanged code (value reflects leg curl at 0.5 s left from test state). Relaunch persistence check through the UI was NOT RUN (no input automation available); persistence is covered by Dart fromMap tests plus native `validatedSettings` `?? true`.

## Manual on-device checks: NOT RUN
M1-a four toggle combinations, cue/breathing start offset <=300 ms, metronome unaffected; M1-b locked screen/background; M1-c rep count priority incl. 0.5 s 1:1; M1-d wording naturalness and clipping of 밀어올리기 / 다리 접기 / 팔 접기 at 1.0 s; M1-e ordinal length criterion (1..20, 이십일; fallback rate 0.58 is an intentional rep-voice change); M1-f stop/pause silence, resume; M1-g preview; M1-h reminder flow unchanged; M1-i squat label on session screen; M1-j engine ordering (rep then cue, else phaseBegan).
