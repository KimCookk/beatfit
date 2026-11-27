# 리마인더 모드 (Reminder Mode) — implementation review

Reminder mode lands as a purely additive playback path on top of the existing preparation flow. A `모드` segmented toggle (준비 모드 / 리마인더 모드, default 준비 모드) and a data-driven exercise dropdown (운동1/운동2/운동3) drive two new `WorkoutSettings` fields (`mode`, `exerciseId`). On a reminder-mode start the native engine speaks the selected exercise's Korean guidance phrase once via OS TTS (iOS `ko-KR`, Android `Locale.KOREAN`), then enters the unchanged `prepare → playPhase` sequence. Preparation mode sends no guidance, never enters the guidance branch, and runs byte-for-byte as before. The review is against `design.md` (APPROVED), `plan.md`, and `requirements.md`, plus the coder's `verification.md` and commit `c0bde200`; the published verification commands (`analyze`, `dart format`, `flutter test`, iOS sim build) were not re-run per the task instruction.

Watch for: a guidance-gap follow-up (~1.0s silent pause between the Korean guidance and the prep countdown) that is **not in the reviewed design/plan/requirements** — it was added from direct user feedback (confirmed, verification.md). It is correctly gated to reminder mode only and kept in iOS/Android parity, so it does not touch preparation-mode timing or violate the required flow, but it is a scope addition the gate should acknowledge. Android's release build could not run (full disk, confirmed) so Kotlin is verified only by read + the iOS build + analyze/tests, not a compiled Android artifact (likely).

**Verdict**: APPROVED

## High-level view

Preparation mode is preserved. No signature or body of `prepare`, `tick`, `playPhase`, `pause`, `resume`, `stop`, or the number-speak paths changed on either platform; the only native edits are the additive guidance branch, the ko-KR voice guard (gated on a non-null guidance string), and locale handling scoped to the single Korean utterance. `guidance` is null whenever `mode != reminder` or `preview`, so the guidance branch is unreachable in preparation mode and the emitted state sequence is identical to today.

The reminder flow is prepended, not substituted, and symmetric across engines. Both iOS (`AppDelegate.swift`) and Android (`WorkoutService.kt`) insert the guidance stage at the same logical point — after the voice check and session activation, before `prepare(preparation)` — speak once, and chain into the existing countdown on the native speech-completion callback (`AVSpeechSynthesizerDelegate.didFinish` / `UtteranceProgressListener.onDone`). The guidance adds to the countdown; it never replaces it.

The exercise catalog is genuinely data-driven. `ExerciseCatalog.items` is the single const list; adding/removing an exercise is a one-line edit there, and no exercise is enumerated as a standalone widget. The dropdown and the session label both read from the catalog. The model round-trip (`fromMap`/`toMap`/`copyWith`) and the legacy-missing-key fallback (mode → preparation, exercise → first) are tolerant and unit-tested.

The TTS language posture is correct. The en-US voice check runs in both modes; the ko-KR check is strictly additional and gated on a resolved guidance string, failing with a Korean-tone message when Korean data is absent. Numbers stay English: iOS sets the voice per-utterance, Android resets `Locale.US` both on the success path (in `onDone` before the countdown) and unconditionally in `stopAudio` for every pause/stop/fail path.

Analyze is reported clean, the settings-screen UI tests (toggle default/switch, dropdown enable/disable, guidance render) exist and are meaningful, and the two pre-existing settings-viewport hit-test failures were not newly broken — `test/app_test.dart` is untouched by this commit, so those two failures are genuinely inherited.

The one caveat is the guidance gap, discussed below.

<details>
<summary>Issues (2)</summary>

1. **Guidance-gap is out of the reviewed scope** (non-blocking) — a ~1.0s silent pause (`guidanceGapSeconds = 1.0` / `GUIDANCE_GAP_MS = 1000L`) between the Korean guidance and the prep countdown was added beyond design/plan/requirements, sourced from user feedback. It is reminder-only, parity-symmetric, and does not alter preparation-mode timing or the required flow. Acknowledge it in the gate record; no code change required.
2. **Android build unverified by a compiled artifact** (non-blocking) — the Android release build failed on a full disk (`No space left on device` at `mergeDebugNativeLibs`), not a code error. Kotlin is verified by read, iOS sim build, and analyze/tests only. Re-run the Android build once disk is available before shipping to Android.

</details>

<details>
<summary>Details</summary>

### Preparation-mode preservation (confirmed)

The preservation guarantee holds structurally, not just by assertion. On both platforms the guidance stage runs iff `mode == "reminder"` AND a non-empty `guidance` string is present AND `!preview`. In Dart, `NativeWorkoutPlatform.start` resolves `guidance` only for `settings.mode == WorkoutMode.reminder && !preview` and attaches it with the null-aware map element `'guidance': ?guidance`, so the key is simply absent otherwise. iOS re-reads `mode`/`guidance` from the raw `values` (not from the stripped `validatedForStorage` dict) and re-checks `!preview`; Android reads them from the intent extras with the same triple condition. A preparation-mode start therefore takes the `else` branch straight into `prepare(preview ? 0 : preparation)` — the exact prior line.

Because the prep-screen presentation keys off `state.phase`/`state.status`, and preparation mode never emits `phase == 'guidance'`, the session screen's new `_guidance` short-circuit is dead code in preparation mode. The neon ring, the 0.5s contraction/release half-tick logic (`phaseSeconds = half / 2.0`), the starting-gap handling, and the pause/resume branches (`pausedInPreparation`, `pausedRemaining`, fixed-3s mid-exercise resume) are untouched.

The guidance gap deserves specific scrutiny here because it is the one piece of new timing. On both platforms the delay lives exclusively inside the guidance-completion path — `speechSynthesizer(_:didFinish:)` (iOS) and the `onDone` guidance branch (Android) — and the scheduled block is guarded by `currentPhase == "guidance" && status == "preparing"` (plus Android's generation token). In preparation mode no `"guidance"` phase is ever entered, so the delay is never scheduled and `prepare(...)` is reached with no inserted latency. Preparation timing is unaffected.

### Reminder flow and iOS/Android parity (confirmed)

Both engines produce the same observable sequence: a `status="preparing"`, `phase="guidance"`, `remaining=0`, `count=0` emit while the Korean phrase plays, then the shared preparation ticks (`phase="preparation"`, descending `remaining`), the starting gap, and the running `playPhase` states. The guidance is one-shot: iOS reads-and-clears `guidanceCompletion` in `didFinish`; Android clears `guidance = null` inside `speakGuidance` before completion can fire, so `resume()` — which also funnels through `beginWhenVoiceReady` — always sees `guidance == null` and never replays the phrase.

The mid-guidance pause rule matches the design's deliberately-simple choice: pausing during guidance (or during the new gap) forfeits the guidance and resumes via the standard fixed-3s countdown, because `pausedInPreparation` is false when `currentPhase == "guidance"`. iOS relies on `stopSpeaking(at: .immediate)` firing `didCancel` (left unimplemented, a no-op) rather than `didFinish`; Android bumps `generation` on pause so the delayed gap block and any late `onDone` no-op. Both are sound.

### Data model, catalog, and wire round-trip (confirmed)

`WorkoutSettings` gains `mode` (default `WorkoutMode.preparation`) and `exerciseId` (default `'ex1'`), threaded through `fromMap` (tolerant `firstWhere(... orElse: preparation)` and `ExerciseCatalog.resolveId`), `toMap` (appends `mode.name` and `exerciseId`, no other new keys), and `copyWith`. `ExerciseCatalog` is a single const `items` list with `first`/`byId`/`resolveId` helpers; `byId`/`resolveId` fall back to the first entry on an unknown id. `workout_test.dart` locks the exact default map (`{preparation:5, contraction:2, release:6, contractionFirst:true, mode:'preparation', exerciseId:'ex1'}`), the reminder round-trip, the legacy-missing-key fallback, independent `copyWith`, and the catalog contents. The start-arg group uses a mocked `MethodChannel('rep_breath/control')` to assert `guidance` is present for reminder+non-preview (`'운동 2'`), absent for preparation, and absent for reminder+preview — exactly the three gating cases.

Persistence paths match the design per platform. Android keeps `storedSettings()` timing-only and reads `mode`/`exerciseId` straight from SharedPreferences in `loadSettings()`, with `saveSettings` persisting both; legacy prefs return the `"preparation"`/`"ex1"` defaults. iOS keeps `validatedForStorage` a closed six-key literal that drops `guidance`/`preview`, and `loadSettings` returns the two new keys verbatim. `MainActivity.kt` adds the `mode`/`exerciseId`/`guidance` intent extras in the `start` branch only, leaving load/save/pause/resume/stop untouched.

### Korean TTS and the extended voice-data check (confirmed)

Preparation mode checks `en-US` only. Reminder mode runs the en-US guard and, when a guidance string is present, an additional ko-KR guard before session activation (iOS `AVSpeechSynthesisVoice(language: "ko-KR") == nil`; Android `isLanguageAvailable(Locale.KOREAN) < LANG_AVAILABLE`), failing with a Korean-tone message consistent with the existing error style. Numbers stay English: iOS specifies `en-US` per number utterance so no global state leaks; Android restores `Locale.US` on the success path inside `onDone` (before the countdown speaks) and unconditionally in `stopAudio`, covering the pause/stop/fail paths where `onDone` no-ops. Android's `onError` correctly branches on the guidance utterance id first and surfaces the Korean message there, so a failed Korean utterance does not fall through to the English-voice message — the design's Finding A1 fix is present.

### Test coverage (confirmed)

`reminder_mode_test.dart` is self-contained (`FakeWorkout`, tall viewport to dodge the known small-harness hit-test issue) and covers: the mode toggle defaulting to 준비 모드, switching on tap, carrying the same `Semantics(selected:, inMutuallyExclusiveGroup:)` treatment as the 시작 순서 segment with a 45px+ target; the dropdown `onChanged == null` in preparation mode and non-null in reminder mode with exactly three catalog-driven items (`ex1`/`ex2`/`ex3`); and the guidance render asserting the label (`운동1`) + helper (`자세를 준비하세요`), `findsNothing` for both `workout-count` and `phase-progress-ring`, and no exception. These are meaningful behavioral assertions, not smoke tests.

Not tested (acceptable, matches design testability scope): the actual native Korean TTS playback, the ko-KR-missing error path, and the speech-completion chaining — these are the irreducible native-integration surface, exercised on the iOS simulator build with screenshots rather than in the Flutter harness.

The two failing suite tests (`audio failure returns to setup and allows a retry`, `preview, start, interruption, resume and stop preserve settings`) live in `test/app_test.dart`, which this commit does not modify, so they are genuinely pre-existing viewport hit-test failures and were not newly broken. Net suite result is green aside from those two (`+19 -2` per evidence).

</details>

<details>
<summary>File map</summary>

- `lib/workout.dart` — `WorkoutMode` enum, `Exercise`/`ExerciseCatalog`, `mode`+`exerciseId` on `WorkoutSettings` (fromMap/toMap/copyWith, legacy-safe), guidance start-arg resolved in Dart.
- `lib/ui/settings_screen.dart` — `모드` segmented toggle (clone of `_order`) + dark/lime exercise dropdown (disabled in prep mode via `onChanged == null`).
- `lib/ui/session_screen.dart` — `_guidance` short-circuit at top of `_phaseView`, `showNumber` flag on `_PhaseLayout`, optional `exerciseName` field, a11y label wrapped on the guidance label row.
- `lib/main.dart` — passes `exerciseName` to `RepSessionScreen`; no start/stop logic change.
- `ios/Runner/AppDelegate.swift` — `guidance` field, both voice guards before `activate()`, `playGuidance`/`speakKorean`, `AVSpeechSynthesizerDelegate` + guarded `didFinish`, storage keys, reminder-only guidance gap.
- `android/.../WorkoutService.kt` — guidance fields, single `beginWhenVoiceReady` with inline ko-KR check, `speakGuidance`, `onDone`/`onError` guidance branches, locale reset in `stopAudio`, reminder-only guidance gap.
- `android/.../MainActivity.kt` — `mode`/`exerciseId`/`guidance` intent extras in the `start` branch.
- `test/workout_test.dart` — extended default-map assertion, round-trip, legacy fallback, copyWith, catalog, start-arg gating.
- `test/reminder_mode_test.dart` — mode toggle, dropdown enablement, guidance render.
- `.agents/tasks/reminder-mode/*` — design/plan/requirements/verification docs + simulator screenshots.

Full diff: `git show c0bde2009782e1644dd8f23abdc8b0de21789355`

</details>
