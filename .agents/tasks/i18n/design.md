# Design — Internationalization (i18n) for Rep Breath

## Overview

This change turns every user-facing string in the Flutter layer into a localized
resource and drives the UI language from the device OS setting, with English as
the default/fallback. It uses the Flutter-standard stack — `flutter_localizations`
+ `intl` + ARB files compiled by `gen-l10n` into an `AppLocalizations` class. The
work is deliberately a *string-resourcing* refactor: widget trees, timing logic,
the native audio engines, and the TTS behavior are untouched except where a
string literal is replaced by an `AppLocalizations` lookup. Four locales ship:
`en` (template), `ko`, `zh` (Simplified), `ja`.

The only cross-boundary change is native error messages. Native currently sends
fully-formed Korean error sentences to Flutter via the event channel's `message`
field. To localize those without duplicating four languages in Swift and Kotlin,
native will instead send a **stable error code**, and Flutter maps the code to a
localized ARB string. This keeps all translatable copy in one place (the ARBs)
and guarantees iOS/Android parity.

Locked technology stack (fixed once approved): Dart/Flutter (fvm 3.44.4),
`flutter_localizations` from SDK, `intl` (version resolved by the Flutter 3.44.4
constraint and captured in the committed `pubspec.lock`), ARB + `gen-l10n`
(`flutter: generate: true`). No third-party i18n package. Native stays Swift
(iOS) / Kotlin (Android); the only native edit is replacing hardcoded error
sentences with error codes.

## Configuration and generated code

Add to `pubspec.yaml` under `dependencies`:

```yaml
  flutter_localizations:
    sdk: flutter
  intl: any   # resolved by flutter pub get under the pinned SDK; pinned by pubspec.lock
```

and under the existing `flutter:` block add `generate: true` (siblings:
`uses-material-design`, `assets`, `fonts` stay as-is).

`intl: any` defers version selection to resolution. This is acceptable because
Flutter 3.44.4 (pinned via `.fvmrc`) constrains the `intl` range and the resolved
version is **captured by the committed `pubspec.lock`**, which is the version
authority (NFR-2, A6). We do not hand-pin a caret range, so a future SDK bump
does not fight the lockfile. Commit `pubspec.lock`.

Create `l10n.yaml` at the repo root:

```yaml
arb-dir: lib/l10n
template-arb-file: app_en.arb
output-localization-file: app_localizations.dart
output-class: AppLocalizations
nullable-getter: false
```

`flutter: generate: true` runs `gen-l10n` automatically at build time, emitting
`AppLocalizations` into `.dart_tool/flutter_gen/gen_l10n/` (import path
`package:flutter_gen/gen_l10n/app_localizations.dart`). We do not check in
generated code. `nullable-getter: false` makes `AppLocalizations.of(context)`
non-null, which is safe because the delegate is always installed in production
and in every test (see Testability — all tests either use `RepBreathApp`, which
installs the delegates, or wrap the widget-under-test in a `MaterialApp` that
installs them).

### Decision: generated vs synthetic package import

`gen-l10n` can emit either into a synthetic `package:flutter_gen` or into a real
source directory (`synthetic-package: false` + `output-dir`). We choose the
default **synthetic package** (`package:flutter_gen/gen_l10n/...`) because it is
the documented Flutter 3.x default, requires no extra `l10n.yaml` keys, and keeps
generated files out of version control and `flutter analyze`'s source set. If a
future tooling issue surfaces with the synthetic package, switching to
`synthetic-package: false` is a localized `l10n.yaml` change; not needed now.

## App wiring and locale resolution (`lib/main.dart`)

`RepBreathApp` gains an **optional `Locale? locale`** parameter, forwarded to
`MaterialApp(locale:)`. In production it is `null`, so Flutter resolves the OS
locale normally; tests pass an explicit locale to pin rendering (this is the
mechanism the existing widget tests use — see finding 1 / Testability).

```dart
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
...
class RepBreathApp extends StatelessWidget {
  const RepBreathApp({required this.platform, this.locale, super.key});
  final WorkoutPlatform platform;
  final Locale? locale;             // null in production; pinned in tests

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Rep Breath',
    debugShowCheckedModeBanner: false,
    theme: RepTheme.data,
    locale: locale,                 // null → OS resolution
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: WorkoutHome(platform: platform),
  );
}
```

`AppLocalizations.localizationsDelegates` already bundles the generated delegate
plus `GlobalMaterialLocalizations`, `GlobalWidgetsLocalizations`, and
`GlobalCupertinoLocalizations`, so Material widgets (the `DropdownButton` menu,
tooltips, semantics scaffolding) are localized too. `supportedLocales` is derived
from the ARB files: `en`, `ko`, `ja`, and `zh` with `scriptCode: Hans`.

### Decision: locale resolution + English fallback

Flutter's default `basicLocaleListResolution` already does exactly what we need:
it walks the device's ordered preferred-locale list, matches on language (then
country/script) against `supportedLocales`, and falls back to the **first**
`supportedLocales` entry when nothing matches. We therefore rely on the default
resolution and simply **order `supportedLocales` so English is first** (both the
ARB ordering and the `supportedLocales` list lead with `en`). This makes English
the guaranteed fallback for any unsupported device language (FR-6) without a
custom `localeResolutionCallback`.

One nuance: Simplified Chinese. A device set to `zh` / `zh-CN` / `zh-Hans-CN`
must resolve to our `zh-Hans` entry. `basicLocaleListResolution` matches on
language code first, so any `zh*` device locale maps to our single `zh` (Hans)
entry — correct, since we ship only Simplified. We do **not** add a custom
callback; a `zh-Hant` device (we ship no Hant) still lands on our `zh` entry by
language match, which is acceptable. No `localeResolutionCallback` is required;
this is documented so the implementer does not add one speculatively.

## ARB key structure, naming, and ICU design

File set under `lib/l10n/`: `app_en.arb` (template, carries `@`-metadata),
`app_ko.arb`, `app_zh.arb` (Simplified), `app_ja.arb`. Each non-template file is
keys + values only (plus `@@locale`). The template declares `@@locale: "en"`.

Naming convention: `lowerCamelCase`, grouped by screen/role with a prefix —
`settings*`, `session*`, `exercise*`, `error*`, `a11y*`, `unit*`. Keys are
semantic, not literal (e.g. `settingsStart`, not `exerciseStart`). Every template
key carries an `@description` with the usage context; `zh`/`ja` entries whose
nuance is uncertain get a `TODO: native review` note in the template
`@description` (ARB has no per-locale metadata, so review notes live on the
template).

### Settings-screen keys (template `en`; ko reuses current wording)

| Key | en value | ko value (current) | Call site |
|---|---|---|---|
| `settingsTitle` | `Build your\nown tempo.` | `나만의 템포를\n만들어 보세요.` | title `Text` |
| `settingsPrepLabel` | `Prep time` | `준비시간` | `_TimeSetting.label` |
| `settingsPrepHint` | `Before you start` | `운동 시작 전` | `_TimeSetting.hint` |
| `settingsContractionLabel` | `Contraction` | `수축시간` | `_TimeSetting.label` |
| `settingsContractionHint` | `While you push` | `힘을 주는 구간` | `_TimeSetting.hint` |
| `settingsReleaseLabel` | `Release` | `이완시간` | `_TimeSetting.label` |
| `settingsReleaseHint` | `While you ease off` | `힘을 푸는 구간` | `_TimeSetting.hint` |
| `settingsOrderTitle` | `Start order` | `시작 순서` | group header |
| `settingsOrderContractionFirst` | `Contraction first` | `수축 먼저` | `_order` label |
| `settingsOrderReleaseFirst` | `Release first` | `이완 먼저` | `_order` label |
| `settingsModeTitle` | `Mode` | `모드` | group header |
| `settingsModePreparation` | `Prep mode` | `준비 모드` | `_mode` label |
| `settingsModeReminder` | `Reminder mode` | `리마인더 모드` | `_mode` label |
| `settingsPreviewPlay` | `Preview once` | `한 번 미리 듣기` | preview button |
| `settingsPreviewStop` | `Stop preview` | `미리 듣기 정지` | preview button |
| `settingsStart` | `Start workout` | `운동 시작` | start button |
| `settingsStartBusy` | `Getting ready` | `준비 중` | start button |
| `settingsReload` | `Reload settings` | `설정 다시 불러오기` | reload button |
| `settingsStepDecrease` | `Decrease {label}` | `{label} 시간 줄이기` | `_step` tooltip |
| `settingsStepIncrease` | `Increase {label}` | `{label} 시간 늘리기` | `_step` tooltip |

`settingsStepDecrease/Increase` take a `{label}` String placeholder (the
localized stepper label, e.g. `Prep time`/`준비시간`). The current code builds
tooltips as `'$label 시간 줄이기'`, so the `{label}` here is the already-localized
`settingsPrepLabel`/etc. value.

### Session-screen keys

| Key | en value | ko value (current) | Call site |
|---|---|---|---|
| `sessionPhaseContraction` | `Contract · exhale` | `수축 · 내쉬기` | phase label |
| `sessionPhaseRelease` | `Release · inhale` | `이완 · 들이쉬기` | phase label |
| `sessionPhasePaused` | `Workout paused` | `운동 멈춤` | phase label |
| `sessionPhasePrep` | `Ready` | `준비` | prep label |
| `sessionGuidanceFallbackLabel` | `Guide` | `안내` | guidance label fallback |
| `sessionHelperContraction` | `Push slowly.` | `천천히 힘을 주세요` | helper line |
| `sessionHelperRelease` | `Breathe in and ease off.` | `숨을 들이쉬며 힘을 풀어요` | helper line |
| `sessionHelperPaused` | `Catch your breath and get ready.` | `호흡을 고르고 준비하세요` | helper line |
| `sessionHelperPrepStart` | `until start` | `초 후 시작` | prep helper |
| `sessionHelperPrepPaused` | `Paused · resume to continue` | `일시정지 · 재개하면 이어서 시작해요` | prep helper |
| `sessionHelperGuidance` | `Get into position.` | `자세를 준비하세요` | guidance helper |
| `sessionPause` | `Pause` | `일시정지` | action button |
| `sessionResume` | `Resume` | `재개` | action button |
| `sessionStop` | `Stop` | `정지` | action button |

Note on `sessionHelperPrepStart`: today the ko value `초 후 시작` composes with
the big number elsewhere on screen (the number is the separate dial value, not
interpolated into this helper). It is a standalone phrase, so it is a plain
string key with no placeholder — the en wording `until start` reads naturally
beneath the countdown number. No number is interpolated here.

### Units and composed semantics (ICU design)

Exactly two distinct numeric/unit situations exist in the code, so the key set is
deliberately minimal (finding 5):

| Key | en value | ko value | Call site |
|---|---|---|---|
| `unitSecondsSuffix` | `{seconds} s` | `{seconds} 초` | settings stepper `format()` — number + unit |
| `sessionUnitSeconds` | `s` | `초` | session dial bare unit under the prep number (`_phaseView` prep branch `unit:`) |
| `sessionUnitReps` | `reps` | `회` | session dial bare unit under the rep number (`_phaseView` rep branch `unit:`) |
| `a11yRepCount` | `{count, plural, =1{Guided count {count} rep} other{Guided count {count} reps}}` | `{count, plural, other{안내 횟수 {count}회}}` | rep-phase `semanticsLabel` |
| `a11yPrepRemaining` | `Ready, {seconds}s left` | `준비 {seconds}초` | prep `semanticsLabel` (not paused) |
| `a11yPrepPausedRemaining` | `Ready paused, {seconds}s left` | `준비 일시정지, 남은 {seconds}초` | prep `semanticsLabel` (paused) |
| `a11yGuidancePosition` | `{exercise} get into position` | `{exercise} 자세를 준비하세요` | guidance `semanticsLabel` |

Key decisions on these:

- `unitSecondsBare` is **removed** (finding 5). The settings stepper is the only
  site that needs number + unit; it uses `unitSecondsSuffix({seconds})`. The
  session dial shows a bare unit word only (no number interpolated into the unit
  itself — the number is a separate `Text`), so `sessionUnitSeconds` /
  `sessionUnitReps` are plain strings with no placeholder.
- `a11yRepCount` uses a real ICU `plural` with an `int count` placeholder because
  English benefits from `rep`/`reps`. Because the template key is an ICU `plural`
  message, **every non-template locale must also supply a `plural` message, not a
  bare placeholder string** — `gen-l10n` requires the message *type* to match the
  template across locales, and a plain `"안내 횟수 {count}회"` against a plural
  template can fail generation or silently drop the plural contract. ko/zh/ja have
  no plural distinction, so each wraps its value in a single `other{…}` branch:
  - `app_ko.arb`: `"a11yRepCount": "{count, plural, other{안내 횟수 {count}회}}"`
  - `app_zh.arb`: `"a11yRepCount": "{count, plural, other{引导次数 {count} 次}}"`
  - `app_ja.arb`: `"a11yRepCount": "{count, plural, other{ガイド回数 {count} 回}}"`

  The en template keeps both branches (`=1{… rep} other{… reps}`). This is the
  **only** key with an ICU `plural`; all other count/second keys below are plain
  String placeholders (see the next bullets), so no other non-template locale
  needs a plural wrapper.
- `a11yPrepRemaining` / `a11yPrepPausedRemaining` are **plain String-placeholder
  strings, not plural** (finding 8). Korean collapses to one form and English
  reads fine with a bare `{seconds}s left`, so no plural branching is warranted.
  `{seconds}` is the pre-formatted integer string (the dial's `state.remaining`
  as a `String`), consistent with FR-5.
- `a11yGuidancePosition` takes `{exercise}` (String). When an exercise is
  selected, the resolver passes `exerciseDisplayName(l10n, id)`; **when
  `exerciseName` is null, the resolver passes `l10n.sessionGuidanceFallbackLabel`
  as the `{exercise}` argument** (finding 9), so the a11y label reads
  `안내 자세를 준비하세요` (ko) / `Guide get into position` (en) — matching today's
  behavior where both the visible label and the semantics label fall back to
  `안내`.

### Decision: number formatting is locale-stable, units are translated (FR-4/FR-5)

The duration value (`1`, `1.5`, `0.5`) must look identical in every locale, so we
do **not** pass it through an ICU `{seconds, number}` numeric placeholder (which
would localize digits/decimal separators). Instead the Dart side keeps the
existing `_formatHalf`-style logic to build the **numeric text** (`"1"`, `"1.5"`)
with ASCII digits and a `.` separator, and passes it as a **String** placeholder
into `unitSecondsSuffix` (`{seconds}` typed as `String`). The ARB then only
translates the surrounding unit word/spacing. This satisfies FR-5 (number
identical across locales) while still translating the unit (FR-4).

The current `_formatHalf` in `settings_screen.dart` (which returns `'$text 초'`)
is refactored to return the **numeric part only** (`"1"` / `"1.5"`). The
`_TimeSetting.format` callback type changes from `String Function(int)` to
`String Function(int)` that still returns only the numeric string; the widget
then composes the final label via `l10n.unitSecondsSuffix(numericText)` at the
point `format(value)` is consumed (inside `_TimeSetting.build`, where a
`BuildContext` is in scope). The three `_TimeSetting` instances pass a numeric
formatter: `preparation` currently uses `(t) => '$t 초'` → becomes `(t) => '$t'`;
`contraction`/`release` use `_formatHalf` → `_formatHalf` returns the numeric
part only. This removes the only `'$x 초'` concatenation (AC-8). `_TimeSetting`
gains an `AppLocalizations` lookup in `build`.

## Reminder catalog: display name vs guidance (decision 3)

`ExerciseCatalog` in `lib/workout.dart` currently holds both `displayName`
(dropdown label, `운동1`) and `guidance` (Korean TTS phrase, `운동 1`). These must
not be conflated:

- **`displayName`** is UI text → the UI no longer reads this field; it resolves
  the display name from ARB by `id`. The field itself **stays on the `Exercise`
  class** because `workout_test.dart` asserts on it and it is harmless pure data;
  it simply ceases to be the UI source of truth.
- **`guidance`** is the spoken Korean phrase → stays in Dart, unchanged, still
  sent to native as the `guidance` wire argument. Never translated in this task.

### Decision: id→label mapping lives in a small Dart switch over ARB keys

ARB cannot be indexed by a runtime variable directly (keys are compile-time).
With only three test exercises we add three keys — `exerciseEx1`, `exerciseEx2`,
`exerciseEx3` (en: `Exercise 1/2/3`; ko: `운동1/2/3`; zh: `运动1/2/3`; ja:
`運動1/2/3`) — and a tiny resolver placed in the UI layer (so `workout.dart` keeps
no Flutter/`AppLocalizations` import and stays pure Dart):

```dart
String exerciseDisplayName(AppLocalizations l10n, String id) => switch (id) {
  'ex2' => l10n.exerciseEx2,
  'ex3' => l10n.exerciseEx3,
  _ => l10n.exerciseEx1,
};
```

Placement: a top-level function in a small UI helper file (e.g. a new
`lib/ui/exercise_labels.dart`, or alongside the settings screen) imported by both
`settings_screen.dart` (dropdown) and `main.dart` (session `exerciseName`). The
dropdown builds its items from `ExerciseCatalog.items` (for `id`/order) but
renders `exerciseDisplayName(l10n, exercise.id)`. `main.dart` currently passes
`exerciseName: ExerciseCatalog.byId(_settings.exerciseId).displayName`; this
becomes `exerciseName: exerciseDisplayName(AppLocalizations.of(context),
_settings.exerciseId)` resolved in `_workoutView`/`build` where a `BuildContext`
is available.

Chosen over a generified `exerciseN` plural/select because the catalog is
explicitly test-only and will be replaced by user-entered names under the future
subscription feature (at which point display names come from user data, not ARB,
and this resolver is deleted). Keeping it a literal three-way switch is the
smallest change that honors the display/guidance separation.

## Native error messages → error codes (decision 4)

### Decision (recommended path): native sends a code, Flutter localizes

Today native emits Korean sentences in the event map's `message`, rendered
verbatim in the settings error area. We refactor native to emit a **stable string
code** in a new `errorCode` field instead of (or alongside) the sentence, and
Flutter maps code → localized ARB message. This keeps all four languages in one
place (ARBs), gives iOS/Android automatic parity, and means future copy edits
never touch Swift/Kotlin.

Mechanism, minimal and backward-shaped. **Exactly one wiring is specified — no
localized sentence ever crosses the native→Flutter boundary after this change:**

- Native keeps `fail(_:)` / `fail(message:)` signatures (a single `String`
  argument), but the argument is now a **stable error code** (e.g.
  `"englishVoiceMissing"`) rather than a Korean sentence. `fail(code)` stores the
  code into the existing internal slot it stores into today (iOS: the `message`
  var; Android: the `error` field) — no control-flow change.
- **`emit()` is the one edit that puts the code on the wire.** On each platform
  `emit()` must copy the stored code into a new `errorCode` map key **and emit no
  localized `message` sentence** (set `message` to null / omit it). Concretely:
  - Android `WorkoutService.emit()`:
    ```kotlin
    events?.success(mapOf(
      "status" to status, "preview" to preview,
      "errorCode" to error,   // `error` now holds a code string, not a sentence
      "message" to null,      // no localized sentence crosses the boundary
      "count" to totalCount, "phase" to currentPhase,
      "remaining" to remaining, "phaseSeconds" to phaseSeconds))
    ```
    (`error` is the field `fail(message: String)` already stores into; the only
    change is the key name on the wire and dropping the sentence.)
  - iOS `AppDelegate.emit()`:
    ```swift
    if let message { values["errorCode"] = message }  // `message` var now holds a code
    // do NOT also set values["message"]
    ```
- `WorkoutState` (in `lib/workout.dart`) gains a `String? errorCode` field,
  parsed in `fromMap` as `map['errorCode'] as String?` (same defensive-cast
  style as existing fields). It stays pure Dart (no `AppLocalizations`); it only
  carries the code. The existing `String? message` field **stays on the class and
  in `fromMap` for shape/backward compatibility, but is never read for display**;
  it will always be `null` on the wire after this change. Display is driven solely
  by `errorCode`.
- In `main.dart`, the `_WorkoutHomeState._error` field **changes meaning from a
  localized display sentence to a stable code string, and is renamed `String?
  _errorCode`** to prevent a mixed-meaning trap. All three current assignment
  sites that store Korean sentences now store **codes**: `_onState` stores
  `state.errorCode` (falling back to the `playbackFailed` code on an error status
  with no code), `_load`'s catch stores `'loadSettingsFailed'`, and `_perform`'s
  catch stores `'audioPrepareFailed'`. The **only** place a code becomes text is
  `build`, via `errorMessage(AppLocalizations.of(context), _errorCode)` — so the
  message re-resolves on every rebuild / locale change and is never resolved in
  `_onState` (where the locale/context is not stable). After this, `main.dart`
  holds no Korean literals.

This removes any possibility of a stale/mixed-version Korean sentence rendering:
Flutter never reads `message` for display, and native never emits one.

### Exhaustive error-code catalog

Every `fail(...)` / error-emitting call site in both native files is enumerated
below (finding 3). Each row lists the file, the triggering condition, the current
Korean sentence, and the `errorCode` it maps to. Near-duplicate sentences that
are not meaningfully distinct to the user collapse into one code.

**iOS — `ios/Runner/AppDelegate.swift`**

| Condition / call site | Current Korean | `errorCode` |
|---|---|---|
| method-handler `catch` (start/resume threw) | `오디오를 준비하지 못했어요. 다시 시작해주세요.` | `audioPrepareFailed` |
| `mediaServicesWereResetNotification` | `오디오 연결이 초기화됐어요. 다시 시작해주세요.` | `mediaServicesReset` |
| remote `playCommand` resume `catch` | `오디오를 재개하지 못했어요.` | `resumeFailed` |
| `start()` en-US voice guard | `기기 설정에서 영어 음성 데이터를 확인해주세요.` | `englishVoiceMissing` |
| `start()` ko-KR voice guard (guidance) | `기기 설정에서 한국어 음성 데이터를 확인해주세요.` | `koreanVoiceMissing` |
| `playAsset` asset URL missing | `안내 소리를 찾지 못했어요. 앱을 다시 설치해주세요.` | `assetMissing` |
| `playAsset` `player.play()` false | `소리를 재생하지 못했어요. 다시 시작해주세요.` | `playbackFailed` |
| `playAsset` `catch` (AVAudioPlayer init) | `소리를 준비하지 못했어요. 다시 시작해주세요.` | `playbackFailed` |
| `audioPlayerDidFinishPlaying` `!flag` | `소리 재생이 중단됐어요. 다시 시작해주세요.` | `playbackFailed` |
| `audioPlayerDecodeErrorDidOccur` | `소리를 읽지 못했어요. 다시 시작해주세요.` | `playbackFailed` |

**Android — `android/.../WorkoutService.kt`**

| Condition / call site | Current Korean | `errorCode` |
|---|---|---|
| TTS `onError` during guidance | `기기 설정에서 한국어 음성 데이터를 확인해주세요.` | `koreanVoiceMissing` |
| TTS `onError` while running/preparing | `영어 음성을 재생하지 못했어요. 기기의 음성 데이터를 확인해주세요.` | `englishVoiceMissing` |
| init: voice not ready on pending start | `기기 설정에서 영어 텍스트 음성 변환 데이터를 설치해주세요.` | `englishVoiceMissing` |
| `beginWhenVoiceReady` ko not available | `기기 설정에서 한국어 음성 데이터를 설치해주세요.` | `koreanVoiceMissing` |
| `speakGuidance` `speak()==ERROR` | `안내 음성을 재생하지 못했어요. 기기의 한국어 음성 데이터를 확인해주세요.` | `koreanVoiceMissing` |
| `speak()` (numbers) `==ERROR` | `영어 음성을 재생하지 못했어요. 기기의 음성 설정을 확인해주세요.` | `englishVoiceMissing` |
| `activate()` audio focus denied | `다른 오디오가 끝난 뒤 다시 시작해주세요.` | `audioFocusBusy` |
| `tick()` start_gap asset throws | `시작 소리를 준비하지 못했어요. 앱을 다시 설치해주세요.` | `assetMissing` |
| `tick()` preparation asset throws | `준비 소리를 찾지 못했어요. 앱을 다시 설치해주세요.` | `assetMissing` |
| `playPhase()` phase asset throws | `안내 소리를 찾지 못했어요. 앱을 다시 설치해주세요.` | `assetMissing` |
| `playWave` `setOnErrorListener` | `소리를 재생하지 못했어요. 다시 시작해주세요.` | `playbackFailed` |
| `playWave` `catch` (MediaPlayer prepare) | `소리를 준비하지 못했어요. 다시 시작해주세요.` | `playbackFailed` |

**Dart-side — `lib/workout.dart` / `lib/main.dart`**

| Condition / call site | Current Korean | `errorCode` |
|---|---|---|
| `NativeWorkoutPlatform` event-stream `onError` | `오디오 연결을 확인한 뒤 다시 시작해주세요.` | `audioConnection` |
| `main._onState` error status fallback | `소리를 재생하지 못했어요. 다시 시작해주세요.` | `playbackFailed` |
| `main._load` catch | `설정을 불러오지 못했어요. 다시 불러와주세요.` | `loadSettingsFailed` |
| `main._perform` catch | `오디오를 준비하지 못했어요. 다시 시도해주세요.` | `audioPrepareFailed` |

### Resulting error ARB keys

One ARB key per distinct code. **The `ko` value of each key is the exact current
Korean sentence** (byte-for-byte), picking the canonical sentence where several
collapse to one code:

| Code → ARB key | en value | ko value (canonical, current) |
|---|---|---|
| `errorPlaybackFailed` | `Couldn't play the sound. Please start again.` | `소리를 재생하지 못했어요. 다시 시작해주세요.` |
| `errorAudioConnection` | `Check your audio connection and start again.` | `오디오 연결을 확인한 뒤 다시 시작해주세요.` |
| `errorLoadSettingsFailed` | `Couldn't load your settings. Please reload.` | `설정을 불러오지 못했어요. 다시 불러와주세요.` |
| `errorAudioPrepareFailed` | `Couldn't get the audio ready. Please try again.` | `오디오를 준비하지 못했어요. 다시 시도해주세요.` |
| `errorEnglishVoiceMissing` | `Check the English voice data in your device settings.` | `기기 설정에서 영어 음성 데이터를 확인해주세요.` |
| `errorKoreanVoiceMissing` | `Check the Korean voice data in your device settings.` | `기기 설정에서 한국어 음성 데이터를 확인해주세요.` |
| `errorAudioFocusBusy` | `Try again once the other audio finishes.` | `다른 오디오가 끝난 뒤 다시 시작해주세요.` |
| `errorAssetMissing` | `Couldn't find the sound files. Please reinstall the app.` | `안내 소리를 찾지 못했어요. 앱을 다시 설치해주세요.` |
| `errorMediaServicesReset` | `The audio connection was reset. Please start again.` | `오디오 연결이 초기화됐어요. 다시 시작해주세요.` |
| `errorResumeFailed` | `Couldn't resume the audio.` | `오디오를 재개하지 못했어요.` |

> Finding 4 resolution: `errorAudioPrepareFailed`'s **ko value is exactly
> `오디오를 준비하지 못했어요. 다시 시도해주세요.`** (다시 **시도**), matching the
> current Dart `_perform` fallback that `app_test.dart` asserts via
> `find.textContaining('다시 시도')`. The iOS method-handler `catch` sentence
> happens to read "다시 **시작**해주세요" today, but it maps to the **same**
> `audioPrepareFailed` code; after this change both render the single canonical
> ko value "…다시 시도해주세요." This is an intended, harmless copy unification —
> the audio-failure test passes because the rendered ko string contains "다시
> 시도". (If product later wants the iOS-catch wording distinct, it would get its
> own code; not needed now.)

`errorMessage(l10n, code)` resolver (UI layer) maps each code string to the
corresponding `l10n.errorXxx` getter, returning `l10n.errorPlaybackFailed` (the
safe generic default) for any unknown or null code so a native/Flutter version
skew can never render a raw code or a blank error.

### Native edits for this path

- `lib/workout.dart`: add `errorCode` to `WorkoutState` + `fromMap`; the
  `EventChannel` `onError` sets a state carrying `errorCode: 'audioConnection'`
  instead of a Korean `message`.
- `lib/main.dart`: resolve `errorCode` → localized text in `build`; convert the
  three Dart-side fallbacks to codes (`playbackFailed`, `loadSettingsFailed`,
  `audioPrepareFailed`).
- `android/.../WorkoutService.kt`: every `fail("…")` / `onError` Korean sentence
  replaced by `fail(code)` where the emitted map carries `errorCode = code`. The
  internal `error`/`message` field and the native-only notification/MediaStyle
  strings (A5) are untouched. Comments stay.
- `ios/Runner/AppDelegate.swift`: same — each `fail("…")` Korean sentence becomes
  a code in the emitted dict's `errorCode`.

Native `fail(_:)` keeps its signature (a `String`); we simply pass a code string
instead of a sentence. This is a mechanical value change, no control-flow change.
The `emit()` map adds the `errorCode` entry alongside the existing keys.

### Alternative considered (rejected): native emits per-locale sentences

Native could read the device locale and emit a localized sentence directly. We
reject it: it duplicates all four languages across Swift and Kotlin, risks
iOS/Android drift, and spreads translatable copy outside the ARBs — the opposite
of single-source. The error-code path is only marginally more code (one code
constant per site) and is strictly better for parity and maintenance.

## CJK font fallback (decision 5)

`RepTheme.data` sets `fontFamily: 'Inter'` globally and builds its text theme via
`ThemeData.dark().textTheme.apply(fontFamily: 'Inter', ...)`. The bundled
`assets/fonts/Inter.ttf` has no CJK glyphs, so zh/ja/ko would render tofu if Inter
were the only family and no platform fallback applied.

### Decision: add `fontFamilyFallback` to the theme's text styles, rely on platform CJK fonts

We set a `fontFamilyFallback` list so any glyph Inter lacks falls through to the
platform's system CJK font. We do **not** bundle a CJK font asset (a full CJK
font is multiple MB and would bloat the app; both target platforms ship capable
CJK system fonts).

Concrete, compilable application (finding 7 — `TextTheme.apply` has **no**
`fontFamilyFallback` parameter and `ThemeData` has **no** top-level
`fontFamilyFallback` argument, so neither of those paths is used):

- In `RepTheme`, define
  `static const fontFamilyFallback = <String>['PingFang SC', 'Hiragino Sans',
  'Apple SD Gothic Neo', 'Noto Sans CJK SC', 'Noto Sans CJK JP',
  'Noto Sans CJK KR']` (iOS system faces first — PingFang SC for Simplified
  Chinese, Hiragino Sans for Japanese, Apple SD Gothic Neo for Korean — then
  Android/Noto equivalents). The engine ignores names absent on the current
  platform and continues down the list; the platform's own default CJK fallback
  is the final safety net.
- Build the text theme by taking the `apply(fontFamily: 'Inter', ...)` result and
  then **mapping every `TextStyle` through `copyWith(fontFamilyFallback:
  RepTheme.fontFamilyFallback)`**. `TextTheme` exposes no bulk fallback setter,
  so do this explicitly, e.g.:

  ```dart
  TextTheme _withCjkFallback(TextTheme t) {
    TextStyle? f(TextStyle? s) =>
        s?.copyWith(fontFamilyFallback: RepTheme.fontFamilyFallback);
    return t.copyWith(
      displayLarge: f(t.displayLarge), displayMedium: f(t.displayMedium),
      displaySmall: f(t.displaySmall), headlineLarge: f(t.headlineLarge),
      headlineMedium: f(t.headlineMedium), headlineSmall: f(t.headlineSmall),
      titleLarge: f(t.titleLarge), titleMedium: f(t.titleMedium),
      titleSmall: f(t.titleSmall), bodyLarge: f(t.bodyLarge),
      bodyMedium: f(t.bodyMedium), bodySmall: f(t.bodySmall),
      labelLarge: f(t.labelLarge), labelMedium: f(t.labelMedium),
      labelSmall: f(t.labelSmall),
    );
  }
  ```

  applied as
  `textTheme: _withCjkFallback(ThemeData.dark().textTheme.apply(fontFamily: 'Inter', bodyColor: foreground, displayColor: foreground))`.
- Explicit `const TextStyle(...)` instances in the widgets (e.g. the settings
  title `TextStyle(fontSize: 38, ...)`, the session phase label
  `TextStyle(fontSize: 18, ...)`, helpers, unit labels) **do not set a
  `fontFamily`**, so they inherit the ambient `DefaultTextStyle` family **and its
  fallback** merged down from the theme — i.e. a family-less `const TextStyle`
  picks up `Inter` + the CJK fallback list from the enclosing `DefaultTextStyle`,
  so no per-widget change is needed for those. The one place to verify is any
  style that itself sets a family (none do today).
- The large tabular session number uses
  `const TextStyle(fontSize: 140, ..., fontFeatures: [FontFeature.tabularFigures()])`
  with **ASCII digits only** — it renders via Inter and is unaffected by CJK
  fallback, so the dial's alignment is preserved. It carries no localized text,
  so it needs no fallback.

Because Korean already renders today, the existing behavior proves the platform
fallback works for `ko`; adding `zh`/`ja` system faces to the explicit fallback
list extends the same mechanism. This is a `RepTheme` change only; no asset
changes, no `pubspec` font additions.

## Integration points (files and exact changes)

1. `pubspec.yaml` — add `flutter_localizations`, `intl`; add `generate: true`.
   Commit `pubspec.lock`.
2. `l10n.yaml` (new) — gen-l10n config as above.
3. `lib/l10n/app_en.arb` (new, template) + `app_ko.arb`, `app_zh.arb`,
   `app_ja.arb` (new) — the full key inventory above (settings, session, units,
   a11y, exercise, error keys).
4. `lib/main.dart` — add optional `Locale? locale` to `RepBreathApp`, forward to
   `MaterialApp(locale:)`; add `localizationsDelegates`/`supportedLocales`;
   **rename `String? _error` to `String? _errorCode` (it now holds a code, not a
   sentence)**; in `_onState` store `state.errorCode` (default to the
   `playbackFailed` code when an error status carries none); in `_load`/`_perform`
   catches store the `loadSettingsFailed`/`audioPrepareFailed` codes; resolve the
   code to text **only in `build`** via `errorMessage(AppLocalizations.of(context),
   _errorCode)`; pass `exerciseName:
   exerciseDisplayName(AppLocalizations.of(context), _settings.exerciseId)` into
   the session screen.
5. `lib/ui/settings_screen.dart` — replace every literal with
   `AppLocalizations.of(context).…`. `_formatHalf` returns the numeric part only;
   `_TimeSetting.build` composes `l10n.unitSecondsSuffix(format(value))` (it gains
   an `AppLocalizations.of(context)` lookup). Stepper tooltips use
   `settingsStepDecrease/Increase(label)`. Dropdown items render via
   `exerciseDisplayName(l10n, exercise.id)`. **De-`const` these specific `Text`
   sites** so they can hold dynamic `l10n` values (finding 6): the title
   `Text('나만의 템포를…')`, the `시작 순서` and `모드` group-header `Text`s, the
   preview-button `Text`, the reload-button `Text`, and the footer start-button
   label (already a non-const expression). The `_order`/`_mode` option labels are
   already passed as `String` arguments, so they become `l10n.…` expressions at
   the call sites (`_order(true, l10n.settingsOrderContractionFirst)` etc.) with
   no `const` on those `Text`s.
6. `lib/ui/session_screen.dart` — change the inner **`_phaseView(double width)`
   signature to `_phaseView(BuildContext context, double width)`** (finding 6);
   it is called from inside the `LayoutBuilder`'s `builder` where a `context` is
   in scope (`Center(child: _phaseView(context, constraints.maxWidth))`). Resolve
   `final l10n = AppLocalizations.of(context)` at the top of `_phaseView` and
   feed the phase labels, helpers, units, and all `semanticsLabel`s from it,
   passing finished localized strings into `_PhaseLayout` (which stays
   string-driven as today — no `_PhaseLayout` signature change). The two action
   buttons in `build` (`RepActionButton(label: _paused ? l10n.sessionResume :
   l10n.sessionPause, …)` and the stop button `l10n.sessionStop`) resolve
   `AppLocalizations.of(context)` from `build`'s own `context`; de-`const` the
   `'정지'`/`'재개'`/`'일시정지'` literals. The composed semantics labels:
   `a11yRepCount(count)`, `a11yPrepRemaining(remaining)` /
   `a11yPrepPausedRemaining(remaining)`, and `a11yGuidancePosition(exerciseName
   ?? l10n.sessionGuidanceFallbackLabel)`.
7. `lib/workout.dart` — add `errorCode` to `WorkoutState`/`fromMap`; set
   `errorCode: 'audioConnection'` on the channel `onError`; `ExerciseCatalog`
   fields unchanged (UI no longer reads `displayName`); keep `guidance` and the
   `start()` guidance gate untouched. Keep `workout.dart` free of
   `AppLocalizations`.
8. `lib/ui/rep_theme.dart` — add `fontFamilyFallback` const and the
   `_withCjkFallback` text-theme mapping as above.
9. `android/.../WorkoutService.kt` + `ios/Runner/AppDelegate.swift` — replace
   every Korean error sentence enumerated in the catalog with its error code,
   carried in the emitted `errorCode`.
10. `test/*` — the per-file edits:
    - `test/app_test.dart` — change every
      `tester.pumpWidget(RepBreathApp(platform: …))` to
      `RepBreathApp(platform: …, locale: const Locale('ko'))` (there are several
      `pumpWidget` call sites across the test cases; each gets the `locale:`
      argument). All existing `find.text('운동 시작')` / `find.text('수축 ·
      내쉬기')` / `find.text('1 초')` / `find.textContaining('다시 시도')`
      assertions then pass unchanged.
    - `test/settings_scroll_test.dart` — same: add `locale: const Locale('ko')`
      to each `RepBreathApp(...)` construction.
    - `test/reminder_mode_test.dart` — the two `RepBreathApp`-based tests get
      `locale: const Locale('ko')`. The **guidance-phase test** that pumps a bare
      `MaterialApp(home: Scaffold(body: RepSessionScreen(...)))` is rewritten to
      `MaterialApp(localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales, locale: const
      Locale('ko'), home: Scaffold(body: RepSessionScreen(..., exerciseName:
      '운동1')))`. Keeping `exerciseName: '운동1'` as a literal display string is
      valid (the screen renders whatever display label it is handed); under the
      `ko` delegate the guidance helper resolves to `자세를 준비하세요`, so
      `find.text('운동1')` and `find.text('자세를 준비하세요')` both pass.
    - `test/workout_test.dart` — unchanged (no widgets; catalog fields intact).
    - `test/l10n_parity_test.dart` (new) — loads each `lib/l10n/app_*.arb` as
      JSON, strips `@@locale` and `@`-prefixed metadata keys, and asserts every
      non-template locale's key set equals `app_en.arb`'s (fails on missing *or*
      extra keys). Enforces AC-2 so a dropped translation can never silently fall
      back to English at runtime.

## Input validation

The only external inputs here are (a) the device locale list and (b) the native
`errorCode` string.

- **Device locale** — resolved by Flutter's `basicLocaleListResolution`. Required:
  no (device may report an empty/odd list); type: handled by the framework;
  on no-match → English (first `supportedLocales`). No app-level validation code;
  the framework contract guarantees a resolved supported locale. Verified by a
  widget test pumping `locale: const Locale('fr')` and asserting English (AC-5).
- **Native `errorCode`** — optional string on the event map. Required: no (absent
  on non-error states). Type: `String?` via `map['errorCode'] as String?` in
  `fromMap` (same defensive cast style as the existing fields). On an unknown or
  null code reaching the resolver, `errorMessage(l10n, code)` returns the
  `errorPlaybackFailed` generic message (the safe default), so a native/Flutter
  version skew can never render a raw code or a blank error. This fallback is the
  resolver's responsibility (Dart/UI layer), stated explicitly rather than
  "handle appropriately".

## Error handling (per operation)

- **gen-l10n missing/incomplete key at build** — a non-template ARB missing a
  template key: `gen-l10n` fills from the template (English) and the build still
  succeeds; this is a *latent* defect (a supported locale silently renders
  English for the missing key), not a runtime crash. Mitigation is a **committed
  `test/l10n_parity_test.dart`** (not an optional grep): it reads each
  `lib/l10n/app_*.arb` as JSON, strips the `@@locale` key and every `@`-prefixed
  metadata key, and asserts that each non-template locale's key set is **exactly
  equal** to the template (`app_en.arb`) key set — failing on both missing and
  extra keys. It is deterministic, dependency-free (`dart:convert` +
  `dart:io`/asset read), and runs under `flutter test`. Fatal to acceptance, not
  to runtime.
- **Unknown/absent `errorCode` from native** — recoverable; resolver returns the
  generic `errorPlaybackFailed` message; logged at `debugPrint` level in debug
  builds only (no release logging of locale/UI state). Caller (the settings error
  area) shows the generic message plus the existing reload affordance.
- **Locale with no match** — not an error; resolves to English by design.
- **Native error paths themselves** (audio focus, missing asset, missing voice
  data) — behavior is unchanged; only the *payload* changes from sentence to
  code. The native fatal/recoverable semantics (e.g. `fail()` → `status=error`,
  user restarts) are exactly as today.
- **CJK glyph genuinely absent on an ancient device** — the final platform
  fallback renders the system's own replacement; not an app-handled error. Very
  low risk on supported OS versions.

## Invariants and ownership

- **"UI text is always in the resolved locale"** — owned by the widget layer:
  every `Text`/`semanticsLabel` reads from `AppLocalizations.of(context)`, so a
  locale change (or test override) re-resolves on rebuild. No string is cached
  across locale changes.
- **"The numeric timing value is locale-independent"** — owned by the Dart
  formatting helper (`_formatHalf`-successor), which emits ASCII digits; the ARB
  only ever sees a pre-formatted string placeholder, so no ICU number localization
  can alter it. (FR-5.)
- **"TTS language is fixed (numbers=en, guidance=ko)"** — owned by native; the
  `guidance` wire argument and the `en-US`/`ko-KR` utterance code are untouched.
  The UI locale has no path into TTS selection. (Constraint.)
- **"Error copy has a single source of truth"** — owned by the ARBs; native owns
  only the *code*. Enforced by the design: native holds no sentences after this
  change.

## Rollout / behavior preservation

All timing, toggles, modes, dropdown, 0.5s half-steps, pause/resume, the neon
dial painter, and the scroll-affordance fades are untouched — they operate on the
same state and callbacks; only the strings they display change. The dark + lime
theme is preserved (the only `RepTheme` edit is additive: `fontFamilyFallback`
and the text-theme mapping that applies it; all colors are unchanged).

Explicitly out of scope / unchanged (finding 11): `WorkoutPlatform.start()`'s
guidance resolution — the `(settings.mode == WorkoutMode.reminder && !preview)`
gate and the `'guidance'` wire map key in `lib/workout.dart` — are not touched;
`workout_test.dart`'s guidance-argument tests keep passing. The reminder-mode
silent gap and all native TTS/audio timing are unchanged.

Layout robustness for longer translations (English/Japanese can be longer than
Korean) rests on the actual widget shapes, which differ per control (the prior
claim that the toggles use `FittedBox`/`Flexible` was inaccurate):

- The settings **title** and the `_order`/`_mode` **toggle option labels** are
  plain `Text(textAlign: TextAlign.center)`. The toggle labels sit inside
  `Expanded` + `Padding` + `ConstrainedBox(minHeight: 45)`; they have **no**
  `FittedBox`/`Flexible` and rely on default soft-wrapping with the min-height box
  growing vertically. So a longer en/ja label (e.g. `Reminder mode`) wraps to a
  second line rather than overflowing.
- The **stepper value** uses `FittedBox(fit: BoxFit.scaleDown)` (scales the
  number+unit down to fit), and the **action/start button** label uses
  `Flexible`.

No fixed-width text containers are introduced, so the no-overflow outcome holds
across locales via wrapping/scaling. Because the toggle labels depend on
wrapping rather than a scale-down box, the per-locale widget tests (NFR-1) **must
assert `tester.takeException() == null` after pumping `en` and `ja` in both
`Prep mode` and `Reminder mode`** (and the screen laid out at a typical phone
width), catching any `RenderFlex`/text overflow. `settings_scroll_test.dart`'s
existing overflow/positioning assertions continue to run under the pinned `ko`
locale.

## Testability

- **Unit-testable**: the `errorMessage(l10n, code)` resolver (table lookup +
  default), the `exerciseDisplayName(l10n, id)` resolver, and the numeric
  formatter (`"1"`, `"1.5"`, `"0.5"`) independent of locale.
- **ARB key parity (committed test)**: `test/l10n_parity_test.dart` asserts the
  four ARBs share an identical non-metadata key set (see Error handling and
  Integration point 10) — a pure JSON-vs-JSON check with no widget pump.
- **Widget-testable**: per-locale rendering by constructing `RepBreathApp(platform:
  …, locale: <locale>)` (or wrapping a sub-screen in a `MaterialApp` with the
  generated delegates and a `locale:`), asserting the expected localized strings
  (AC-4); fallback by pumping `locale: const Locale('fr')` and asserting English
  (AC-5); the `ko` screens asserting current wording (AC-7). New tests should
  cover at least one non-`ko` locale (e.g. `en`) rendering `Start workout` and
  the French→English fallback.
- **Test-locale pinning mechanism (findings 1 & 2)**: there is **no** shared pump
  helper in the test files today; each test calls `RepBreathApp(platform: …)`
  directly, and `RepBreathApp` builds `MaterialApp` internally. The new optional
  `Locale? locale` parameter on `RepBreathApp` is the pinning mechanism: the three
  `RepBreathApp`-based test files pass `locale: const Locale('ko')` at every
  `pumpWidget` call site (enumerated in Integration point 10), preserving their
  current Korean `find.text(...)` assertions with no assertion rewrites. The
  `reminder_mode_test.dart` guidance test, which pumps a standalone
  `RepSessionScreen` in a bare `MaterialApp`, must add
  `AppLocalizations.localizationsDelegates`, `AppLocalizations.supportedLocales`,
  and `locale: const Locale('ko')` to that `MaterialApp`, or the localized session
  screen's `AppLocalizations.of(context)` (non-null getter) throws.
- **Not unit-testable, needs manual/integration**: actual CJK glyph rendering
  (no tofu) on real iOS/Android — AC-11 is a manual device/emulator check per
  platform; and native error-code → localized message end-to-end requires a
  native round-trip (covered by a Flutter-side test that feeds a fake event map
  with `errorCode` through `WorkoutState.fromMap` + `errorMessage` and asserts the
  localized text, plus a manual device check per platform for iOS/Android parity).

## Responses to design-review findings

- **#1 (HIGH, addressed)** — `RepBreathApp` gains an optional `Locale? locale`
  forwarded to `MaterialApp(locale:)`; production passes `null`, tests pass
  `const Locale('ko')`. Specified in the main.dart snippet, Integration point 4,
  and the per-file test edits in Integration point 10.
- **#2 (HIGH, addressed)** — the `reminder_mode_test.dart` guidance test is
  required to wrap `RepSessionScreen` in a `MaterialApp` carrying the
  `AppLocalizations` delegates + `supportedLocales` + `locale: const
  Locale('ko')`; `exerciseName: '운동1'` stays a literal display string. Added to
  Integration point 10.
- **#3 (MEDIUM, addressed)** — the error catalog is now an exhaustive table of
  every `fail(...)`/error site in both `AppDelegate.swift` and `WorkoutService.kt`
  (plus the Dart sites), each mapped to a code; the "소리를 준비"/"소리 재생
  중단"/"소리를 읽지 못"/start-sound/preparation-asset/English-voice variants are
  all assigned.
- **#4 (MEDIUM, addressed)** — `errorAudioPrepareFailed` ko value is the exact
  `오디오를 준비하지 못했어요. 다시 시도해주세요.`; the catalog row is corrected and
  the iOS "다시 시작" catch is documented as sharing the same code (unified to the
  "다시 시도" ko value, which satisfies the test).
- **#5 (MEDIUM, addressed)** — reduced to `unitSecondsSuffix({seconds})` for the
  stepper and bare `sessionUnitSeconds` / `sessionUnitReps` for the dial;
  `unitSecondsBare` deleted; each key annotated with its call site.
- **#6 (MEDIUM, addressed)** — `_phaseView` signature becomes `_phaseView(
  BuildContext context, double width)` resolving `AppLocalizations.of(context)`
  there; the specific `const Text` sites to de-const are enumerated (title, group
  headers, option/button labels) in Integration points 5 and 6.
- **#7 (MEDIUM, addressed)** — the "if available" hedge is removed; a compilable
  `_withCjkFallback` mapping via `copyWith(fontFamilyFallback: …)` on each
  `TextTheme` style is specified, and family-less `const TextStyle`s are confirmed
  to inherit the fallback through `DefaultTextStyle`; the big tabular number is
  ASCII-only and unaffected.
- **#8 (NIT, addressed)** — `a11yPrepRemaining` is a plain String-placeholder
  string (en `Ready, {seconds}s left`, ko `준비 {seconds}초`); the plural wrapper
  is dropped.
- **#9 (NIT, addressed)** — when `exerciseName` is null the resolver passes
  `l10n.sessionGuidanceFallbackLabel` as the `{exercise}` argument to
  `a11yGuidancePosition`, keeping the a11y and visible fallbacks consistent
  (`안내 자세를 준비하세요`).
- **#10 (NIT, addressed)** — `intl: any` retained with a note that `pubspec.lock`
  is committed and is the version authority (Configuration section, NFR-2, A6).
- **#11 (NIT, addressed)** — the Rollout section now states explicitly that
  `start()`'s guidance gate and the `'guidance'` wire key are unchanged/out of
  scope.

### Round 2 (CHANGES_REQUESTED — findings 1–5)

- **R2-#1 (MEDIUM, addressed)** — `a11yRepCount`: the ko/zh/ja ARB values are now
  explicit single-branch plural messages (`{count, plural, other{…}}`) matching
  the plural template, resolving the table-vs-prose contradiction. The table row
  and the prose bullet both state the plural wrapper; the design notes this is the
  only plural key, so no other non-template value needs wrapping. (Units & ICU
  section.)
- **R2-#2 (MEDIUM, addressed)** — the native→Flutter error wiring is pinned to one
  path: `fail(code)` stores a code into the existing internal slot; `emit()` copies
  that code into a new `errorCode` key **and emits `message` as null** on both
  iOS and Android; `WorkoutState.fromMap` reads `map['errorCode'] as String?` and
  `message` is never read for display. The "may be left as-is or nulled" either/or
  is removed, with concrete Kotlin/Swift `emit()` snippets. (Native error section.)
- **R2-#3 (NIT, addressed)** — the Rollout paragraph is reworded to the actual
  widgets: title + toggle labels are plain soft-wrapping `Text` in
  `Expanded`/`ConstrainedBox(minHeight:45)` (no `FittedBox`/`Flexible`), stepper
  value uses `FittedBox(scaleDown)`, action button uses `Flexible`; the per-locale
  tests must assert `tester.takeException() == null` for en and ja in both modes.
- **R2-#4 (NIT, addressed)** — `_error` is renamed to `String? _errorCode` and its
  meaning is explicitly changed from a localized sentence to a stable code; all
  three assignment sites store codes; the only code→text conversion happens in
  `build` via `errorMessage(AppLocalizations.of(context), _errorCode)`. (Native
  error section + Integration point 4.)
- **R2-#5 (NIT, addressed)** — key-parity enforcement is committed to a concrete
  `test/l10n_parity_test.dart` (JSON key-set equality across the four ARBs after
  stripping `@@locale`/`@`-metadata), added to Error handling, Testability, and
  Integration point 10, and reflected in AC-2.
