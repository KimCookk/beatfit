# Design — 리마인더 모드 (Reminder Mode)

## Overview

Reminder mode is an additive playback path layered on top of the existing preparation-mode flow. The user toggles between "준비 모드" and "리마인더 모드" in settings and, when reminder mode is active, picks an exercise from a dark-themed dropdown. On start, the native engine speaks that exercise's Korean guidance phrase once (OS TTS at `ko-KR` / `Locale.KOREAN`), then — on the speech-completion callback — enters the existing `prepare(preparation)` → `playPhase` sequence verbatim. Preparation mode is left byte-for-byte unchanged: when the mode is preparation, no guidance string is sent and no guidance stage executes, so the current code path runs identically.

The design threads two new settings fields (`mode`, `exerciseId`) through the Dart model and the platform-channel wire, plus one transient start-only argument (`guidance`, the resolved Korean phrase) that Dart computes from a single data-driven exercise catalog and passes across the wire. Native never maps an exercise id to a phrase; it receives the already-resolved string. This keeps the planned subscription/user-input expansion a pure Dart change.

**Technology stack (locked):** Flutter/Dart (existing `WorkoutSettings` + `MethodChannel`/`EventChannel` bridge, Material `DropdownButton`), iOS Swift `AVSpeechSynthesizer` + `AVSpeechSynthesisVoice`, Android Kotlin `TextToSpeech` + `Locale`. No new packages, no new channels, no routing changes.

## Data model — `WorkoutSettings` (`lib/workout.dart`)

### Mode discriminator

Add an enum rather than a bool, because the requirements explicitly anticipate the field growing (subscription/user-input modes) and an enum wire-serializes to a stable string that reads clearly in stored prefs and test assertions:

```dart
enum WorkoutMode { preparation, reminder }
```

Wire/storage encoding is the enum's `name` string (`"preparation"` / `"reminder"`). Decoding uses a tolerant lookup that falls back to `preparation` on any unknown/missing value.

### New fields and defaults

```dart
final WorkoutMode mode;          // default WorkoutMode.preparation
final String exerciseId;         // default = ExerciseCatalog.first.id ('ex1')
```

`mode` defaults to `preparation` (criterion 2) and `exerciseId` defaults to the first catalog entry's id (criterion 9). The existing timing fields (`preparation`, `contractionHalf`, `releaseHalf`, `contractionFirst`) are untouched and shared by both modes.

### New wire keys

Two new keys on the Dart→native map, chosen to not collide with existing keys:

- `"mode"` → `String` (`WorkoutMode.name`)
- `"exerciseId"` → `String`

The resolved guidance phrase is **not** a persisted settings key; it is a start-only argument (see "Wire format" below).

### `fromMap` changes

```dart
mode: WorkoutMode.values.firstWhere(
  (m) => m.name == values['mode'],
  orElse: () => WorkoutMode.preparation,
),
exerciseId: ExerciseCatalog.resolveId(values['exerciseId'] as String?),
```

`ExerciseCatalog.resolveId(String?)` returns the argument when it matches a known catalog id, otherwise the first catalog id. This gives the legacy fallback (criterion 9): a stored map with neither key yields `mode = preparation`, `exerciseId = first entry`, and never throws because both reads are null-tolerant.

### `toMap` changes

Append the two keys to the existing map:

```dart
Map<String, Object> toMap() => {
  'preparation': preparation,
  'contraction': contractionHalf,
  'release': releaseHalf,
  'contractionFirst': contractionFirst,
  'mode': mode.name,
  'exerciseId': exerciseId,
};
```

Round-trip stability (criterion 8) holds because both new values serialize to themselves and `fromMap` restores them exactly for any catalog id.

### `copyWith` changes

Add `WorkoutMode? mode` and `String? exerciseId` parameters, each falling back to `this.` as the existing parameters do. The settings UI drives both via the existing `onChange(settings.copyWith(...))` flow.

### Exercise catalog

A single top-level, const, data-driven structure in `lib/workout.dart` (co-located with the model that references it so there is no import cycle):

```dart
@immutable
class Exercise {
  const Exercise({required this.id, required this.displayName, required this.guidance});
  final String id;          // stable wire/storage id, e.g. 'ex1'
  final String displayName; // dropdown label, e.g. '운동1'
  final String guidance;    // Korean TTS phrase sent to native, e.g. '운동 1'
}

abstract final class ExerciseCatalog {
  static const items = <Exercise>[
    Exercise(id: 'ex1', displayName: '운동1', guidance: '운동 1'),
    Exercise(id: 'ex2', displayName: '운동2', guidance: '운동 2'),
    Exercise(id: 'ex3', displayName: '운동3', guidance: '운동 3'),
  ];

  static Exercise get first => items.first;

  static Exercise byId(String id) =>
      items.firstWhere((e) => e.id == id, orElse: () => first);

  static String resolveId(String? id) =>
      items.any((e) => e.id == id) ? id! : first.id;
}
```

Adding, removing, or renaming an exercise is editing `items` only (criterion 5). The subscription/user-input feature later replaces the `const` list with a loaded list without touching callers. Display name "운동1" and guidance "운동 1" are intentionally distinct per the requirements (the spoken phrase has a space so TTS reads "운동 일/원" naturally as two tokens).

## Wire format — resolving and passing the guidance string

`toMap()` carries the persistable `mode` and `exerciseId`. The **guidance phrase** is resolved in Dart at start time and attached as a transient start argument, mirroring how `preview` is attached today in `NativeWorkoutPlatform.start`. Guidance resolution gates on **both** `mode == reminder` and `!preview`, so the Dart snippet never contradicts the stated rule (resolves Finding 10):

```dart
Future<void> start(WorkoutSettings settings, {bool preview = false}) {
  final guidance = (settings.mode == WorkoutMode.reminder && !preview)
      ? ExerciseCatalog.byId(settings.exerciseId).guidance
      : null;
  return _channel.invokeMethod<void>('start', {
    ...settings.toMap(),
    'preview': preview,
    if (guidance != null) 'guidance': guidance,
  });
}
```

Rationale for Dart-resolves-phrase (not native id→phrase): the requirements lock the guidance copy as Dart-owned so the future user-input/subscription feature stays a Dart-only change. Native receives `mode` and (when reminder) a non-empty `guidance` string; it never needs the catalog.

Rules for the `guidance` argument:
- Present and non-empty **only** when `mode == reminder` and `preview == false`.
- Omitted for preparation mode (so the native reminder branch is unreachable — preservation guarantee).
- Omitted for preview (`미리 듣기` previews the breathing rhythm, not the guidance; keeps preview identical to today).

Native treats `mode` as authoritative for the branch and `guidance` as the payload: the guidance stage runs iff `mode == "reminder"` AND a non-empty `guidance` string is present AND not preview. This double condition means a malformed map (mode=reminder but empty guidance) safely degrades to the current preparation-only flow rather than speaking an empty utterance. Native also independently re-checks `!preview` (both platforms), so even if a future caller slips, preview can never speak guidance.

### Persistence of the new keys (both platforms)

Mode and exerciseId must round-trip through native storage so a relaunch restores the user's choice. The data path is stated explicitly below for each platform so an implementer does not wire the keys into the wrong map (resolves Findings 1 and 2).

**Android (`WorkoutService.kt`) — keep `storedSettings()` timing-only; read mode/exerciseId straight from prefs in `loadSettings()`:**

`storedSettings()` is the **internal timing map** consumed by `start()`/`playPhase()`. It keeps its current four `...Half`/timing keys and is NOT extended with mode/exerciseId (mixing persistence-only keys into the timing map would be a smell and is unnecessary — the start path reads mode/guidance from the intent, not from `storedSettings()`).

`loadSettings()` reads the two new keys directly from `SharedPreferences` and appends them to its wire-key return map:

```kotlin
fun loadSettings(): Map<String, Any> {
    val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    val s = storedSettings()
    return mapOf(
        "preparation" to s["preparation"]!!,
        "contraction" to s["contractionHalf"]!!,
        "release" to s["releaseHalf"]!!,
        "contractionFirst" to s["contractionFirst"]!!,
        "mode" to (prefs.getString("mode", "preparation") ?: "preparation"),
        "exerciseId" to (prefs.getString("exerciseId", "ex1") ?: "ex1"),
    )
}
```

`saveSettings(values)` persists the two strings alongside the existing puts:

```kotlin
edit.putString("mode", values["mode"] as? String ?: "preparation")
edit.putString("exerciseId", values["exerciseId"] as? String ?: "ex1")
```

Data path: `saveSettings` → prefs → `loadSettings` reads prefs directly. `storedSettings()` is never involved in mode/exerciseId persistence. Legacy prefs predating these keys return the `"preparation"`/`"ex1"` defaults, so no crash and the correct fallback (criterion 9).

**iOS (`AppDelegate.swift`) — `validatedForStorage` is a closed storage contract of exactly six keys:**

`validatedForStorage` returns a fixed dictionary literal; by design it emits **exactly** `{preparation, contractionHalf, releaseHalf, contractionFirst, mode, exerciseId}` and silently drops any other incoming key. `guidance` and `preview` are intentionally **excluded** — they are transient start arguments, not storage keys:

```swift
return ["preparation": read("preparation", 5, 0, 30),
  "contractionHalf": read("contraction", 2, 2, 10),
  "releaseHalf": read("release", 6, 2, 16),
  "contractionFirst": values["contractionFirst"] as? Bool ?? true,
  "mode": values["mode"] as? String ?? "preparation",
  "exerciseId": values["exerciseId"] as? String ?? "ex1"]
```

`saveSettings` persists `validatedForStorage(values)` to UserDefaults `"workoutSettings"` and `loadSettings` reads it back through `validatedForStorage`, so adding the two keys to this literal covers both save and load. `loadSettings` returns them verbatim alongside the existing wire keys (no Half remap needed for mode/exerciseId):

```swift
return ["preparation": s["preparation"]!,
  "contraction": s["contractionHalf"]!,
  "release": s["releaseHalf"]!,
  "contractionFirst": s["contractionFirst"]!,
  "mode": s["mode"]!,
  "exerciseId": s["exerciseId"]!]
```

Crucially, `start(_:)` does **not** read `mode`/`guidance` from `settings` (= `validatedForStorage(values)`); it reads them from the **raw `values` argument** (`values["mode"]`, `values["guidance"]`). `guidance` must be read raw because `validatedForStorage` deliberately strips it; `mode` is read raw for symmetry, with `?? "preparation"` as a defensive-only default — the Dart→native `start` map always includes `mode` via `toMap()`.

The Dart `fromMap` fallbacks also guard legacy stored dicts that predate these keys, so a device upgraded from the current build loads cleanly as preparation/first-exercise (criterion 9).

## Native start sequence — prepending the guidance stage

The single surgical insertion point on both platforms is **after settings are validated and the voice check passes, before `prepare(...)` is called**. The guidance stage speaks once; its completion callback then calls the existing `prepare(preparation)` with no other change, so `prepare → tick → playPhase` is literally the current code.

### iOS (`AppDelegate.swift`)

`start(_:)` currently ends with the en-US voice guard, `try activate()`, `prepare(...)`. Introduce a stored `guidance: String?` property and a `playGuidance(_:then:)` helper. The final `start` tail places **both** voice guards before `try activate()`, matching the current code's check-before-activate invariant (resolves Finding 4):

```swift
settings = validatedForStorage(values)
preview = values["preview"] as? Bool ?? false
let mode = values["mode"] as? String ?? "preparation"
guidance = (mode == "reminder" && !preview)
  ? (values["guidance"] as? String).flatMap { $0.isEmpty ? nil : $0 }
  : nil
number = 1; phase = 0; totalCount = 0; cycleCounted = false; message = nil

// Both voice guards run BEFORE try activate() — no session is left active on a failed start.
guard AVSpeechSynthesisVoice(language: "en-US") != nil else {
  fail("기기 설정에서 영어 음성 데이터를 확인해주세요."); return
}
if guidance != nil, AVSpeechSynthesisVoice(language: "ko-KR") == nil {
  fail("기기 설정에서 한국어 음성 데이터를 확인해주세요."); return
}
try activate()
if let phrase = guidance {
  playGuidance(phrase) { [weak self] in
    guard let self else { return }
    // guidance is only resolved when !preview (gated three places), so preview is
    // always false inside this completion — prepare takes the real preparation count.
    self.prepare(self.settings["preparation"] as! Int)
  }
} else {
  prepare(preview ? 0 : settings["preparation"] as! Int)
}
```

`playGuidance` emits a `"guidance"` phase state, speaks the Korean utterance, and chains into the preparation countdown on the synthesizer's `didFinish` delegate callback:

```swift
private var guidanceCompletion: (() -> Void)?

private func playGuidance(_ phrase: String, then: @escaping () -> Void) {
  currentPhase = "guidance"
  status = "preparing"          // reuse preparing status; no new WorkoutStatus
  remaining = 0
  phaseSeconds = 0.0
  guidanceCompletion = then
  emit()
  speakKorean(phrase)
}
```

`AVSpeechSynthesizerDelegate.speechSynthesizer(_:didFinish:)` must be implemented: add `AVSpeechSynthesizerDelegate` conformance (the class currently only conforms to `AVAudioPlayerDelegate`) and set `speech.delegate = self` in `init`. Because setting the delegate means **every** utterance now fires `didFinish` — including the English number/second utterances that previously had no delegate — the completion handler must be an idempotent, guarded read-and-clear so number utterances are a strict no-op (resolves Finding 5):

> In `didFinish`, read-and-clear `guidanceCompletion` into a local (`let completion = guidanceCompletion; guidanceCompletion = nil`), then invoke the local **only when it was non-nil AND `currentPhase == "guidance"` AND `status == "preparing"`**. For all other utterances `guidanceCompletion` is already `nil`, so the handler early-returns and does nothing. The clear-before-invoke ordering makes a duplicate `didFinish` harmless, and the `currentPhase`/`status` guards defend against any spurious `didFinish`.

> **Do NOT implement `didCancel` (resolves Finding A4).** A pause/stop mid-guidance calls `stopSpeaking(at: .immediate)`, which fires `speechSynthesizer(_:didCancel:)` — not `didFinish`. Leaving `didCancel` unimplemented (no-op) is exactly what makes a mid-guidance pause forfeit the guidance and avoid chaining into `prepare`. An implementer must not wire `didCancel` to invoke `guidanceCompletion`. The completion read-and-clear lives solely in `didFinish`.

Normal flow: guidance `didFinish` → read-and-clear completion → completion calls `prepare(...)` which sets `currentPhase = "preparation"` → `tick()` → first number `speak`. By the time the first number utterance's own `didFinish` fires later, `guidanceCompletion == nil` and `currentPhase == "preparation"`, so it is correctly ignored. Setting `speech.delegate = self` therefore adds **no** new behavior to number utterances.

### Android (`WorkoutService.kt`)

`RepAudio.start(intent)` currently ends by building `settings` then calling `beginWhenVoiceReady(...)`. Add intent-extra threading in `MainActivity.kt`, a `guidance: String?` field, a `speakGuidance` path, and the ko-KR check inside the single voice-ready action.

`MainActivity.kt` `"start"` branch adds (after the existing `preview` extra):
```kotlin
intent.putExtra("mode", values["mode"] as? String ?: "preparation")
intent.putExtra("exerciseId", values["exerciseId"] as? String ?: "ex1")
(values["guidance"] as? String)?.let { intent.putExtra("guidance", it) }
```

`RepAudio.start(intent)` resolves guidance after `preview` (set **only here**, never in `resume()`):
```kotlin
val mode = intent.getStringExtra("mode") ?: "preparation"
val phrase = intent.getStringExtra("guidance")
guidance = if (mode == "reminder" && !preview && !phrase.isNullOrEmpty()) phrase else null
```

There is **one** authoritative `beginWhenVoiceReady` body. It is reused by both `start` and `resume()`; the guidance branch is inside the voice-ready action so it still benefits from the single `voiceReady` gate and the `generation`/`status` guards. The `startGenerationForGuidance()` helper and all earlier drafts are **deleted** — this is the only form (resolves Finding 3):

```kotlin
private fun beginWhenVoiceReady(seconds: Int) {
  status = "preparing"; emit()
  val token = generation
  val action = {
    if (token == generation && status == "preparing" && activate()) {
      val phrase = guidance
      if (phrase == null) {
        prepare(seconds)
      } else {
        val ko = speech?.isLanguageAvailable(Locale.KOREAN) ?: TextToSpeech.LANG_NOT_SUPPORTED
        if (ko < TextToSpeech.LANG_AVAILABLE) {
          fail("기기 설정에서 한국어 음성 데이터를 설치해주세요.")
        } else {
          speakGuidance(phrase) { prepare(seconds) }
        }
      }
    }
  }
  if (voiceReady) action() else { pendingStart = action; if (voiceFailed) initializeSpeech() }
}
```

State on `guidance` lifecycle (makes resume deterministic):
- `guidance` is set **only** in `start()` (from the intent extra) — `resume()` never sets it.
- `speakGuidance` clears `guidance = null` **before** invoking its completion, so once the initial reminder guidance has played, the field is `null`.
- Therefore `resume()` — which also calls `beginWhenVoiceReady(...)` — always sees `guidance == null` and runs `prepare(seconds)` directly, never replaying guidance.
- If the ko-KR check fails, `fail()` runs `stop()` which resets state; a subsequent fresh `start()` re-reads `guidance` from the new intent. No stale guidance can leak across sessions.

`speakGuidance`:
```kotlin
private fun speakGuidance(phrase: String, then: () -> Unit) {
  currentPhase = "guidance"
  status = "preparing"
  remaining = 0
  phaseSeconds = 0.0
  emit()
  guidanceToken = generation
  guidanceCompletion = then
  val utteranceId = "guidance-${messageId++}"
  guidanceUtteranceId = utteranceId
  guidance = null                         // cleared before completion can fire → resume skips guidance
  speech?.setLanguage(Locale.KOREAN)
  val args = Bundle().apply { putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 1f) }
  if (speech?.speak(phrase, TextToSpeech.QUEUE_FLUSH, args, utteranceId) == TextToSpeech.ERROR)
    fail("안내 음성을 재생하지 못했어요. 기기의 한국어 음성 데이터를 확인해주세요.")
}
```

The existing `UtteranceProgressListener` (set in `initializeSpeech`) currently no-ops `onDone` and, in `onError`, fails with the **English-voice** message whenever `status` is `running`/`preparing`. Both callbacks must be extended for the guidance utterance.

**`onDone(id)`** — post to the handler and, if `id == guidanceUtteranceId && generation == guidanceToken && currentPhase == "guidance"`, reset `speech?.setLanguage(Locale.US)` (so the following English numbers are en-US on the success path, which does not pass through `stopAudio`), clear the guidance completion fields, and invoke `guidanceCompletion` (which calls `prepare(seconds)`). The same `Locale.US` reset is **also** done unconditionally in `stopAudio` (see §"TTS language switching — Android" and Finding A2) so the pause/stop/fail paths — where `onDone` no-ops — still restore en-US. The utterance id prefix — `"guidance-"` vs. the numbers' `"rep-"` — guarantees distinct ids even though both share the `messageId` counter, so `onDone` can always tell guidance from numbers; the `currentPhase == "guidance"` guard is additional belt-and-suspenders (resolves Finding 11).

**`onError(id)` — must branch on the guidance id (resolves Finding A1).** The existing listener surfaces `"영어 음성을 재생하지 못했어요..."` whenever `status` is `running`/`preparing`. During the guidance utterance `status == "preparing"` and `currentPhase == "guidance"`, so a Korean-utterance engine failure would otherwise surface an **English-voice** error message — contradicting criterion 15 and misleading the user during a Korean-data problem. Mirror the `onDone` guard so a failed guidance utterance resets the Locale, clears the guidance fields, and fails with a **Korean-language** message; everything else falls through to the existing English message unchanged:

```kotlin
@Deprecated("Android callback")
override fun onError(id: String?) {
  handler.post {
    if (id == guidanceUtteranceId && generation == guidanceToken && currentPhase == "guidance") {
      // Locale.US restore happens in stopAudio (fail → stop → stopAudio); see Finding 2.
      fail("기기 설정에서 한국어 음성 데이터를 확인해주세요.")
    } else if (status == "running" || status == "preparing") {
      fail("영어 음성을 재생하지 못했어요. 기기의 음성 데이터를 확인해주세요.")
    }
  }
}
```

`fail()` → `stop()` → `stopAudio()` resets `Locale.US` and clears the guidance fields (`guidance`/`guidanceCompletion`/`guidanceUtteranceId = null`), so the engine is restored before the error state is emitted. The guidance message is Korean-tone, matching the existing error-message style (criterion 15).

### Why this placement preserves preparation mode

For `mode == "preparation"`, `guidance` is `null` on both platforms, so the branch falls straight through to `prepare(...)` exactly as today — same ordering, same emitted states, same assets. No existing line in `prepare`/`tick`/`playPhase`/`pause`/`resume`/`stop`/`emit` changes behaviorally for preparation mode; the only edits are the additive guidance branch and the Locale handling scoped to the guidance utterance.

## TTS language switching and voice-data check

Number counting stays English in both modes (criterion 14). Only the single guidance utterance is Korean.

**iOS:** add a dedicated `speakKorean(_:)`:
```swift
private func speakKorean(_ text: String) {
  speech.stopSpeaking(at: .immediate)
  let u = AVSpeechUtterance(string: text)
  u.voice = AVSpeechSynthesisVoice(language: "ko-KR")
  u.rate = 0.5
  u.volume = 1
  speech.speak(u)
}
```
The existing `speak(_:volume:)` (numbers/seconds) keeps `AVSpeechSynthesisVoice(language: "en-US")` unchanged. Because iOS sets the voice per-utterance, no global locale reset is needed — the next number utterance already specifies en-US.

Voice-data check in `start`: both guards are shown inline in the start tail above, both **before** `try activate()`. Preparation mode (`guidance == nil`) checks en-US only — current behavior preserved (criterion 15). The ko-KR guard is strictly additional and gated on `guidance != nil`.

**Android:** TTS uses one engine instance whose language is a mutable global, so order matters. The engine is initialized to `Locale.US` in `initializeSpeech` (unchanged). `speakGuidance` sets `Locale.KOREAN` immediately before the Korean `speak`.

**Locale reset lives in `stopAudio`, not `onDone` (resolves Finding A2).** An earlier draft reset `Locale.US` only inside `onDone`. That breaks the "numbers always en-US" invariant on the pause/stop-during-guidance path: pausing mid-guidance invalidates the guidance token (`generation++`) so `onDone` no-ops and never resets — the engine stays on `Locale.KOREAN`, and the first English number utterance after resume would run under a Korean locale. Fix: call `speech?.setLanguage(Locale.US)` unconditionally inside `stopAudio` (alongside the guidance-field clears), so **every** exit path (onDone→completion→prepare, pause, stop, fail) restores en-US. `onDone` itself no longer touches the locale. 

> **Invariant (stated explicitly):** the engine is on `Locale.KOREAN` only in the window between `speakGuidance`'s `setLanguage(Locale.KOREAN)` and the next `stopAudio` or guidance `onDone`→`prepare`. `prepare`/`tick`/`playPhase` never change the locale, and every stop/pause/fail path runs `stopAudio` which forces `Locale.US`; therefore all number/second utterances run under `Locale.US`.

Because the success path (`onDone` → `guidanceCompletion` → `prepare` → `tick` → `speak(number)`) does not pass through `stopAudio`, the reset for the *success* path is handled by `speakGuidance`'s sequencing being the last Korean action: after `onDone` fires there is no further Korean utterance, and the next English number must still be en-US — so `stopAudio` alone is insufficient for the success path. To cover it, `onDone` sets `Locale.US` immediately before invoking `guidanceCompletion` **in addition to** the unconditional `stopAudio` reset. Net rule: **`Locale.US` is restored both in `onDone` (success path, before `prepare`) and in `stopAudio` (every stop/pause/fail path).** This double-reset guarantees en-US numbers on every path.

Android voice-data check: `initializeSpeech` currently sets `voiceReady` from `setLanguage(Locale.US)` and must stay unchanged (it runs once at process attach, before any mode is known). The Korean availability check is done **lazily at start, inside the single voice-ready `action`** shown in the authoritative `beginWhenVoiceReady` above: `speech?.isLanguageAvailable(Locale.KOREAN)`. It returns `< LANG_AVAILABLE` (i.e. `LANG_MISSING_DATA` / `LANG_NOT_SUPPORTED`) when Korean data is absent → `fail(...)` with a Korean-tone message matching the existing en-US pattern. The English check stays exactly as today. The failure is surfaced via the existing `fail(...)` → `emit()` → Flutter error state (no additional logging, matching existing style).

### Error-handling matrix (guidance stage)

| Operation | Failure condition | Recoverable? | Caller sees | Logged |
|---|---|---|---|---|
| ko-KR voice-data check (iOS guard / Android `isLanguageAvailable`) | Korean data missing/unsupported | Fatal for this start; user installs data then retries | `status=error`, Korean message | via emitted error state (as today) |
| Korean `speak` call returns `ERROR` synchronously (Android) | TTS engine rejects utterance at call time | Fatal for this start | `status=error`, Korean message | emitted error state |
| Guidance utterance fires `onError` asynchronously (Android `UtteranceProgressListener`) | engine fails the queued Korean utterance after acceptance | Fatal for this start | `status=error`, **Korean** message (branch on `id == guidanceUtteranceId`); `Locale.US` restored via `stopAudio` | emitted error state |
| Guidance utterance never fires `didFinish`/`onDone` | engine stall | Not auto-recovered; user can stop/restart | stays in `preparing`/`guidance`; `stop()` resets | none (no timeout added — keep scope tight) |
| en-US voice-data check (both modes) | English data missing | Fatal | existing message, unchanged | emitted error state |

No new timeout/watchdog is added for a stalled guidance utterance — the existing `stop()` path fully recovers and adding a watchdog is out of scope.

## Pause / resume behavior

Existing semantics are preserved exactly (criterion 16): a paused preparation countdown resumes from its preserved `pausedRemaining`; a mid-exercise pause resumes via a fixed 3-second preparation countdown and replays the same numbered cycle. Because `guidance` is cleared before the guidance completion fires (Android) / `guidanceCompletion` is read-and-cleared on completion (iOS) and `guidance`/`guidanceCompletion` are also cleared on pause/stop, **resume never replays the guidance utterance** on either platform.

**Guidance-stage pause edge case — chosen behavior (deliberately simple):** pausing *during* the Korean guidance utterance is treated as a pause at `remaining == 0` in the `"guidance"`/`"preparing"` context. On both platforms `pause()` already early-returns unless `status` is `running`/`preparing`; during guidance `status == "preparing"` so pause is allowed. In `pause()`:
- `pausedInPreparation` evaluates `currentPhase == "preparation" && remaining > 0` — during guidance `currentPhase == "guidance"`, so `pausedInPreparation` is **false**.
- Therefore **resume starts the standard fixed 3-second preparation countdown and then the main workout — the guidance phrase is NOT replayed.** This is the simplest correct behavior: no half-spoken utterance resumption, no desync, no extra state. The guidance is a one-shot pre-roll; interrupting it forfeits it.

To make this clean, `pause()` must stop the in-flight Korean utterance. On Android `stopAudio` calls `speech?.stop()`, which halts the queued utterance (it does not reliably deliver `onDone`); on iOS `stopSpeaking(at: .immediate)` emits `didCancel` — see the iOS note below. The existing `stopAudio()` (Android) / `stopSpeaking(at: .immediate)` inside `stopAudio` (iOS) already halts speech, and `generation++` in `pause` invalidates the guidance completion token so a late `onDone`/`didFinish` is ignored (Android checks `generation == guidanceToken`; iOS checks `status == "preparing" && currentPhase == "guidance"`, which is no longer true after pause sets `status = "paused"`).

On pause/stop, `stopAudio` clears the guidance completion fields and resets the locale so nothing stale survives:
- **Android `stopAudio`:** set `speech?.setLanguage(Locale.US)` (Finding A2), then `guidance = null`, `guidanceCompletion = null`, `guidanceUtteranceId = null`.
- **iOS `stopAudio`:** set `guidanceCompletion = nil` (no locale to reset — iOS sets voice per-utterance).

**iOS cancel semantics (resolves Finding A4):** `stopSpeaking(at: .immediate)` and the implicit stop in `speakKorean` emit `speechSynthesizer(_:didCancel:)`, **not** `didFinish`. The pause-safety of the design therefore does **not** come from "guarding out a late `didFinish`" — it comes from the fact that a cancelled utterance fires `didCancel`, which is deliberately left unimplemented (no-op). **Implement `didFinish` only; do NOT implement `didCancel` to chain the completion** — a cancel from pause/stop must forfeit the guidance. The `guidanceCompletion` read-and-clear lives solely in `didFinish`. The `status`/`currentPhase` guards on `didFinish` remain as belt-and-suspenders against any spurious `didFinish`, but the primary mechanism that makes a mid-guidance pause safe is cancel→`didCancel`→unhandled. No new branch in `pause`/`resume` is otherwise required.

This satisfies criterion 17: the chosen behavior is explicit, simple, and cannot crash or desync.

## Session screen — minimal guidance representation (`lib/ui/session_screen.dart`)

Native emits `phase == "guidance"` with `status == "preparing"`, `remaining == 0`, `count == 0`. The session screen must render without a ring or number and without overflow (criterion 18). The guidance branch is driven purely by the native-emitted `state.phase == 'guidance'` — **not** by the Dart `_settings.mode` — so the screen needs no mode field (resolves Finding 8).

Add a `_guidance` getter and short-circuit at the **top** of `_phaseView`, before the `_inPreparationContext` branch (resolves Finding 6):

```dart
bool get _guidance => state.phase == 'guidance';
```

```dart
Widget _phaseView(double width) {
  if (_guidance) {
    return _PhaseLayout(
      width: width,
      dotAsset: null,
      label: exerciseName ?? '안내',
      labelColor: RepTheme.accent,
      value: '',
      semanticsLabel: '${exerciseName ?? '안내'} 자세를 준비하세요',
      unit: '',
      helper: '자세를 준비하세요',
      showNumber: false,     // omits the number + unit block entirely
      // showRing defaults false → no ring
    );
  }
  if (_inPreparationContext) { ... existing ... }
  ... existing contraction/release ...
}
```

**No `_assetState` change is needed** (resolves Finding 6). During a guidance emit `status == "preparing"`, so `_preparing` is `true`, `_inPreparationContext` is already `true`, and `_assetState` already returns `'preparation'`. The glow therefore resolves to `preparation_glow.png` with the `388.0` glow box, rendering harmlessly behind the guidance label — no new asset, no ternary, no edit to `_assetState` or the `switch` expressions. Verified: `_preparing` is true during the guidance emit, and the `_phaseView` short-circuit is the ONLY required change in the phase-selection logic.

**`_PhaseLayout` gains a `showNumber` flag** so the guidance representation has no `workout-count` widget in the tree, giving the widget test an unambiguous `findsNothing` target (resolves Finding 7). `_PhaseLayout` currently always builds the `number` `SizedBox` (containing the keyed `Text(value, key: ValueKey('workout-count'))` and the positioned `unit` `Text`). Add:

```dart
const _PhaseLayout({
  ...,
  this.showNumber = true,
  ...
});
final bool showNumber;
```

and wrap the number block so it is omitted (and its vertical spacing collapsed) when `!showNumber`. **Because `_PhaseLayout` currently consumes `semanticsLabel` only inside the number block's `Semantics(label: semanticsLabel, excludeSemantics: true, ...)`, omitting that block would strip the guidance screen of any accessibility label — a regression versus every other phase (resolves Finding A3).** Fix: when `!showNumber`, wrap `labelRow` in `Semantics(label: semanticsLabel, child: labelRow)` so the guidance label carries the a11y description; when `showNumber`, `labelRow` is used unwrapped exactly as today (the number block still owns the label for non-guidance phases):

```dart
children: [
  showNumber
      ? labelRow
      : Semantics(label: semanticsLabel, child: labelRow),
  if (showNumber) ...[
    const SizedBox(height: 36),
    number,
    const SizedBox(height: 32),
  ] else
    const SizedBox(height: 28),
  // helper row (unchanged)
]
```

With `showNumber: false`, neither the `ValueKey('workout-count')` `Text` nor the positioned `unit` `Text` is built, so `find.byKey(const ValueKey('workout-count'))` is genuinely `findsNothing`, while the guidance screen still exposes `semanticsLabel` ("`<exerciseName> 자세를 준비하세요`") via the wrapped `labelRow`. Existing callers (preparation/contraction/release/paused) keep `showNumber: true` and the unwrapped `labelRow`, so their layout and semantics are byte-for-byte unchanged. The existing in-number `Semantics(label: semanticsLabel, excludeSemantics: true, ...)` is left as-is for those phases.

The exercise name is not on `WorkoutState`; to avoid widening the native event payload for one label, pass the selected exercise's display name into `RepSessionScreen` from `main.dart`. **Add exactly one optional constructor field** `final String? exerciseName;` (no `mode` field — it would be unused and risk criterion 20's zero-warnings). It is used **only** in the `_guidance` branch, falling back to `'안내'` when null. `_WorkoutHomeState` holds `_settings`, so `main.dart` supplies `ExerciseCatalog.byId(_settings.exerciseId).displayName`. Because the preparation path never emits `phase == 'guidance'`, `exerciseName` is simply never read in preparation mode.

When the guidance utterance completes, native calls `prepare(...)`, emitting `phase == "preparation"` with a positive `remaining`; the screen leaves the `_guidance` branch and renders the existing preparation presentation unchanged (criterion 18).

## Settings screen — mode toggle and exercise dropdown (`lib/ui/settings_screen.dart`)

**Mode toggle:** clone the existing `_order` segmented toggle (same `RepTheme.panel` background, `RepTheme.selected` highlight, `RepTheme.foreground`/`muted` text, `Semantics(selected:, inMutuallyExclusiveGroup: true)`, 45px min-height tap targets) into a `_mode(WorkoutMode value, String label)` pair — "준비 모드" / "리마인더 모드" — driven by `onChange(settings.copyWith(mode: value))` and gated by `busy`. Default selection reflects `settings.mode` which defaults to `WorkoutMode.preparation` (criterion 1, 2).

**Exercise dropdown — always visible, disabled in preparation mode (resolves Finding 9):** render a dark-themed `DropdownButton<String>` (or `DropdownMenu`) whose items are built from `ExerciseCatalog.items` (`value: e.id`, `child: Text(e.displayName)`), styled with `RepTheme` tokens (`dropdownColor: RepTheme.panel`, `RepTheme.foreground` text). The dropdown is **always present** (stable layout) but **disabled** in preparation mode by setting `onChanged` to `null`:

```dart
onChanged: (settings.mode == WorkoutMode.reminder && !busy)
    ? (id) => onChange(settings.copyWith(exerciseId: id!))
    : null,
value: settings.exerciseId,
```

A `DropdownButton` with `onChanged == null` is rendered disabled by Flutter and cannot change the selection (criterion 6). This gives the widget test a precise, assertable target: in preparation mode `tester.widget<DropdownButton<String>>(finder).onChanged` is `null`; in reminder mode it is non-null. Exactly three items appear with display names `운동1/운동2/운동3` (criterion 4, 5).

## iOS / Android parity

Both engines produce the same observable sequence for an equivalent reminder-mode session (criterion 19): the `emit` payload while guidance plays is `status="preparing"`, `phase="guidance"`, `remaining=0`, `count=0`, `phaseSeconds=0`, and `message` **null/absent** (there is no error during guidance); then the identical preparation ticks (`phase="preparation"`, descending `remaining`), `starting`, and running `playPhase` states already shared today. **`message` representation differs between engines and the parity assertion must normalize it (resolves Finding A7):** iOS omits the `message` key entirely when `message == nil` (`if let message { values["message"] = message }`), whereas Android always emits `"message" to error` with `error == null`. These are equivalent "no message" states; a strict parity check must treat an absent iOS key and an Android `null` value as the same, i.e. normalize both to "no message" before comparing. The guidance stage is inserted at the same logical point (post voice-check/activate, pre-prepare), speaks once, and chains via the engine's native speech-completion callback (`AVSpeechSynthesizerDelegate.didFinish` / `UtteranceProgressListener.onDone`). The Korean→English language handling differs only in mechanism (per-utterance voice on iOS vs. global `setLanguage` with reset on Android) but yields the same audible result.

### Preparation-mode preservation guarantees

- `guidance` is `null`/absent whenever `mode != reminder` or `preview`, so the guidance branch is never entered.
- No edit changes the signature or body of `prepare`, `tick`, `playPhase`, or the number `speak`/`speak(_:volume:)` paths.
- The en-US voice check is unchanged for preparation mode; the ko-KR check is strictly additional and gated on `guidance != nil`.
- Android `initializeSpeech` still initializes to `Locale.US`; the Korean switch is scoped to the guidance utterance and reset before any number speaks.
- iOS `validatedForStorage` remains a closed literal; adding mode/exerciseId does not affect how the four timing keys are read or stored.
- Existing `workout_test.dart` assertions (default map, clamps, round-trip, resume-remaining) remain valid; `toMap` gains two keys so the "new installation" assertion is extended to include **exactly** `mode: 'preparation'`, `exerciseId: 'ex1'` and no other new keys (intentional, per criterion 3's "except where intentionally extended"; spelled out in Testability per Finding A6).

## Testability

**Unit (Dart, `workout_test.dart`):**
- Round-trip: `WorkoutSettings.fromMap(s.toMap()).toMap() == s.toMap()` for a reminder instance with `exerciseId: 'ex2'` (criterion 8).
- New-installation default map (resolves Finding A6): assert the default `WorkoutSettings().toMap()` equals **exactly** `{'preparation': 5, 'contraction': 2, 'release': 6, 'contractionFirst': true, 'mode': 'preparation', 'exerciseId': 'ex1'}` — i.e. the existing four timing keys plus exactly the two new keys `mode: 'preparation'` and `exerciseId: 'ex1'`, and no other new keys. This makes the extended assertion unambiguous and guards against accidentally serializing `guidance`/`preview` as settings keys.
- Legacy fallback: `fromMap({...timing keys only, no mode/exerciseId...})` → `mode == preparation`, `exerciseId == ExerciseCatalog.first.id` (`'ex1'`), no throw (criterion 9).
- Catalog: exactly three items with display names `운동1/운동2/운동3` and guidance `운동 1/운동 2/운동 3`; `byId('bogus')` and `resolveId(null)` return the first entry.
- Start-arg resolution via a fake `WorkoutPlatform`/`MethodChannel` mock asserting `guidance` is present for reminder+non-preview, absent for preparation, and absent for reminder+preview.

**Widget (Dart):**
- Mode toggle defaults to 준비 모드 and switches on tap, matching the 시작 순서 toggle semantics (`selected`, `inMutuallyExclusiveGroup`, 45px+ targets).
- Dropdown offers three dark-themed items; assert `tester.widget<DropdownButton<String>>(find.byType(...)).onChanged == null` in preparation mode and non-null in reminder mode (criterion 6).
- Guidance-step session render: feed a `WorkoutState(phase:'guidance', status: preparing, remaining:0)` plus `exerciseName: '운동1'` and assert `_PhaseLayout` renders the label (`운동1`) + helper (`자세를 준비하세요`), that `find.byKey(const ValueKey('workout-count'))` is `findsNothing`, that no ring (`find.byKey(const ValueKey('phase-progress-ring'))` is `findsNothing`), and no overflow exception (criterion 18).

**Integration / manual (native):** the actual Korean TTS playback, the ko-KR voice-data-missing error path, and the speech-completion chaining are integration-tested on device/simulator (criterion 22 iOS build), not unit-testable in the Flutter harness. The emitted-state parity (criterion 19) is observable via the EventChannel in an integration check. The two known pre-existing viewport hit-test failures remain acceptable (requirements note).

A design note on testability: because the guidance phrase is Dart-resolved and passed over the wire, the entire mode/exercise/guidance-selection logic is unit-testable in Dart without native code — the hard-to-test surface is limited to the one native speech call and its completion callback, which is the minimum irreducible native integration.

## Files to modify

- `lib/workout.dart` — `WorkoutMode` enum, `Exercise`/`ExerciseCatalog`, two fields + `fromMap`/`toMap`/`copyWith`, `guidance` start-arg resolution (gated on `!preview`) in `NativeWorkoutPlatform.start`.
- `lib/ui/settings_screen.dart` — mode segmented toggle (clone of `_order`), exercise `DropdownButton` (dark `RepTheme`), always visible but `onChanged == null` in preparation mode.
- `lib/main.dart` — pass `exerciseName` only (`ExerciseCatalog.byId(_settings.exerciseId).displayName`) to `RepSessionScreen`; no logic change to start/stop.
- `lib/ui/session_screen.dart` — `_guidance` getter, guidance early-return at top of `_phaseView`, `showNumber` flag on `_PhaseLayout`, one optional `exerciseName` constructor field. No `_assetState` edit.
- `ios/Runner/AppDelegate.swift` — `guidance` field, both voice guards before `try activate()`, `playGuidance`/`speakKorean`, `AVSpeechSynthesizerDelegate` conformance + `speech.delegate = self` + idempotent read-and-clear `didFinish` (**`didCancel` left unimplemented — Finding A4**), storage keys in the `validatedForStorage` literal + `loadSettings`, clear `guidanceCompletion` in `stopAudio`. Guidance completion calls `prepare(settings["preparation"])` directly (no `preview` ternary — Finding A5).
- `android/.../WorkoutService.kt` — `guidance`/`guidanceToken`/`guidanceCompletion`/`guidanceUtteranceId` fields, single authoritative `beginWhenVoiceReady` with inline ko-KR `isLanguageAvailable` check, `speakGuidance`, `onDone` completion chaining + `Locale.US` reset, **`onError` branch on `guidanceUtteranceId` → Korean message (Finding A1)**, `loadSettings` reads prefs directly for mode/exerciseId (storedSettings timing-only), `saveSettings` puts, guidance resolution in `start`, clear guidance fields **and `setLanguage(Locale.US)` (Finding A2)** in `stopAudio`.
- `android/.../MainActivity.kt` — put `mode`/`exerciseId`/`guidance` intent extras in the `start` branch.
- `test/workout_test.dart` + new widget test(s) — as listed under Testability.

## Out of scope (reaffirmed)

No user-input exercise UI, no real guidance copy, no changes to contraction/release 0.5s logic, ring visuals, WAV assets, routing, number-TTS localization, or the existing preparation path beyond the additive wiring above.

## Responses to design-review findings

- **Finding 1 [HIGH] — Android persistence data path.** Addressed. `storedSettings()` stays timing-only; `loadSettings()` now reads `prefs.getString("mode"/"exerciseId", ...)` directly and appends them to the wire-key return map; `saveSettings` puts both. The data path (`saveSettings → prefs → loadSettings`, bypassing the timing map) is stated explicitly in "Persistence … Android".
- **Finding 2 [HIGH] — iOS closed storage contract.** Addressed. `validatedForStorage` is specified as a fixed six-key literal `{preparation, contractionHalf, releaseHalf, contractionFirst, mode, exerciseId}` that drops any other key; `guidance`/`preview` are explicitly excluded; `start` reads `mode`/`guidance` from the raw `values` argument (not `settings`), with `?? "preparation"` as a defensive default.
- **Finding 3 [HIGH] — Android control-flow contradiction.** Addressed. Collapsed to one authoritative `beginWhenVoiceReady` body that merges the generation/status/`activate()` guards, the `guidance == null` branch, and the inline ko-KR check. `startGenerationForGuidance()` and the two earlier drafts are deleted. Stated that `guidance` is set only in `start()`, cleared in `speakGuidance` before completion, so `resume()` sees `null`.
- **Finding 4 [MEDIUM] — iOS guard ordering.** Addressed. The start tail is shown as one block with the en-US guard and the ko-KR guard both before `try activate()`.
- **Finding 5 [MEDIUM] — iOS completion idempotency.** Addressed. `didFinish` reads-and-clears `guidanceCompletion` into a local and invokes only when it was non-nil AND `currentPhase == "guidance"` AND `status == "preparing"`; for all other utterances it early-returns. Explicitly noted that `speech.delegate = self` adds no behavior to number utterances.
- **Finding 6 [MEDIUM] — `_assetState` redundancy.** Addressed. The design now states no `_assetState` edit is needed (during guidance `status=="preparing"` already yields `'preparation'`); the only change is the `_phaseView` short-circuit. The "is wrong"/"no glow" hedging is removed.
- **Finding 7 [MEDIUM] — `workout-count` widget ambiguity.** Addressed. Chose option (b): added a `showNumber` flag to `_PhaseLayout` that omits the number+unit block for guidance, and wrote the exact assertion (`find.byKey(const ValueKey('workout-count'))` is `findsNothing`).
- **Finding 8 [MEDIUM] — drop `mode` from `RepSessionScreen`.** Addressed. The screen keys off `state.phase == 'guidance'`; only one optional `exerciseName` field is added (fallback `'안내'`), and Files-to-modify says "pass `exerciseName` only".
- **Finding 9 [MEDIUM] — dropdown presentation.** Addressed. Chose always-visible-but-disabled (`onChanged == null` in preparation mode); the widget test asserts `onChanged == null`.
- **Finding 10 [NIT] — Dart guidance gating.** Addressed. The Dart `start` snippet now gates on `settings.mode == WorkoutMode.reminder && !preview`.
- **Finding 11 [NIT] — utterance-id collision.** Addressed. Noted that the `"guidance-"` vs `"rep-"` prefix guarantees distinct ids even sharing the `messageId` counter; the `currentPhase == "guidance"` guard is additional safety. No code change required.

### Second review pass (fresh read — `design-review.json` / `design-review.md`)

- **Finding A1 [HIGH] — Android `onError` fires the English message for a failed Korean guidance utterance.** Addressed. The existing `UtteranceProgressListener.onError` fails with `"영어 음성을 재생하지 못했어요..."` whenever `status` is `running`/`preparing` — which includes the guidance stage (`status=="preparing"`, `currentPhase=="guidance"`). `onError` now branches on `id == guidanceUtteranceId && generation == guidanceToken && currentPhase == "guidance"` (mirroring `onDone`) and fails with a **Korean** message (`"기기 설정에서 한국어 음성 데이터를 확인해주세요."`); all other errors fall through to the existing English message unchanged. `fail → stop → stopAudio` restores `Locale.US` and clears the guidance fields. A matching row was added to the error-handling matrix ("Guidance utterance fires `onError` asynchronously").
- **Finding A2 [MEDIUM] — `Locale.US` reset only in `onDone` breaks the en-US-numbers invariant on pause-during-guidance.** Addressed. The `Locale.US` reset is now done unconditionally in `stopAudio` (so pause/stop/fail restore en-US even when the guidance token is invalidated and `onDone` no-ops), **and** in `onDone` just before `prepare` (the success path does not pass through `stopAudio`). The invariant is stated explicitly: the engine is on `Locale.KOREAN` only between `speakGuidance` and the next `stopAudio`/guidance `onDone`; every exit path restores `Locale.US`.
- **Finding A3 [MEDIUM] — guidance session screen drops `semanticsLabel`.** Addressed. Chose option (a): when `!showNumber`, `_PhaseLayout` wraps `labelRow` in `Semantics(label: semanticsLabel, child: labelRow)` so the guidance screen carries its a11y label (`"<exerciseName> 자세를 준비하세요"`). The `showNumber: true` phases keep the unwrapped `labelRow` (label still owned by the in-number `Semantics`), so their semantics are unchanged.
- **Finding A4 [MEDIUM] — iOS completion mechanism mis-stated (`didCancel`, not a late `didFinish`).** Addressed. The design now states that `stopSpeaking(at: .immediate)`/pause emit `speechSynthesizer(_:didCancel:)`, not `didFinish`; that `didCancel` must be left **unimplemented** (no-op) so a mid-guidance pause forfeits guidance; and that the completion read-and-clear lives solely in `didFinish`. The prose attributing pause-safety to "guarding out a late `didFinish`" was corrected — the `status`/`currentPhase` guards are now described as belt-and-suspenders, with cancel→`didCancel`→unhandled as the primary mechanism.
- **Finding A5 [NIT] — dead `self.preview ? 0 :` ternary in iOS guidance completion.** Addressed. Simplified to `self.prepare(self.settings["preparation"] as! Int)` with a comment noting guidance never runs in preview.
- **Finding A6 [NIT] — name the exact extended default map.** Addressed. The Testability unit plan now asserts the default `toMap()` equals exactly `{preparation:5, contraction:2, release:6, contractionFirst:true, mode:'preparation', exerciseId:'ex1'}` and no other new keys; the preservation-guarantees bullet repeats "exactly `mode: 'preparation'`, `exerciseId: 'ex1'` and no other new keys".
- **Finding A7 [NIT] — parity claim omits `message` normalization.** Addressed. The parity section now states `message` is null/absent during guidance on both platforms and that the parity assertion must normalize iOS key-omission (`if let message`) against Android's emitted `null`.
