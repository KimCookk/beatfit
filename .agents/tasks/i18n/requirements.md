# Requirements — Internationalization (i18n) for Rep Breath

## Summary

Rep Breath currently ships a Korean-only UI. Ahead of a worldwide release, every
user-facing text string must be localized into four languages — English (`en`),
Simplified Chinese (`zh-Hans`), Japanese (`ja`), and Korean (`ko`) — and the app
must pick the language automatically from the device OS language setting, falling
back to English for any unsupported language.

Scope is **UI text only**. Voice (TTS) behavior is explicitly unchanged: the
number countdown stays English TTS and the reminder guidance stays Korean TTS.
The one exception is the error-message strings that native (iOS/Android) sends
up to the Flutter UI — those are displayed text and therefore are in scope.

The implementation uses Flutter's standard i18n stack: `flutter_localizations` +
`intl` + ARB files compiled by `gen-l10n`. All existing behavior (steppers,
toggles, modes, dropdown, session flow, 0.5s half-steps, pause/resume, neon
dial, scroll affordance) and the visual design (dark theme + lime accent) are
preserved — only strings are turned into resources.

## Assumptions

- A1. Device-language detection is the standard Flutter path: `WidgetsApp` reads
  the platform locales and resolves against `supportedLocales`. No per-user
  in-app language picker is required (not requested; may come later).
- A2. "Simplified Chinese only" means a single `zh` ARB (Simplified). Traditional
  (`zh-Hant`) is out of scope. The supported locale is declared as
  `Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')`.
- A3. `zh`/`ja` translations are produced by the authoring agent as reasonable,
  idiomatic drafts and flagged in ARB `@description` for later native review;
  they do not require professional sign-off to ship this task. `ko` reuses the
  existing in-app wording verbatim; `en` (the template) is authored to read
  naturally as the default/fallback.
- A4. The reminder catalog stays test-only (`운동1/2/3`) per the confirmed
  decision; only the dropdown *display names* are localized. The Korean TTS
  *guidance* phrases (`운동 1` …) remain Korean and unchanged.
- A5. Native-only text that never reaches the Flutter UI (Android notification
  title/channel/body/`MediaStyle` action labels, iOS `MPNowPlayingInfo`
  artist/title) is **out of scope** for this task — it is not Flutter UI text.
  (Called out explicitly to avoid scope creep; see FR-7 for the boundary.)
- A6. `pubspec.lock` is committed and is the version authority for the resolved
  `intl` package; `fvm` pins Flutter `3.44.4` (`.fvmrc`), which constrains the
  `intl` range, so the resolved version is reproducible across machines/CI.

## Functional Requirements

- FR-1. Every user-visible string on the **settings screen** is localized:
  title, the three stepper labels (`준비시간/수축시간/이완시간`) and their hint
  sublabels (`운동 시작 전/힘을 주는 구간/힘을 푸는 구간`), the `시작 순서` group
  and its options (`수축 먼저/이완 먼저`), the `모드` group and its options
  (`준비 모드/리마인더 모드`), the reminder exercise dropdown display names, the
  preview button (`한 번 미리 듣기` / `미리 듣기 정지`), the start button
  (`운동 시작` / `준비 중`), the reload button (`설정 다시 불러오기`), and the
  stepper accessibility tooltips (`… 시간 줄이기` / `… 시간 늘리기`).
- FR-2. Every user-visible string on the **session screen** is localized: phase
  labels (`수축 · 내쉬기` / `이완 · 들이쉬기` / `운동 멈춤` / `준비` / guidance
  label fallback `안내`), helper lines (`천천히 힘을 주세요` / `숨을 들이쉬며
  힘을 풀어요` / `호흡을 고르고 준비하세요` / `초 후 시작` / `일시정지 · 재개하면
  이어서 시작해요` / `자세를 준비하세요`), units (`초` / `회`), and the control
  buttons (`일시정지` / `재개` / `정지`).
- FR-3. All accessibility (`Semantics`/`semanticsLabel`) strings on both screens
  are localized, including the composed session labels (e.g. "안내 횟수 N회",
  "준비 N초", "준비 일시정지, 남은 N초", "{exercise} 자세를 준비하세요"). When no
  exercise is selected, the `{exercise}` slot in the guidance a11y label uses the
  localized guidance-fallback label (`안내`/`Guide`), so the spoken/visible
  fallback stays consistent.
- FR-4. Numeric + unit strings are composed locale-safely via ICU
  placeholders/plurals rather than string concatenation. The duration display
  (`N 초`, `N.5 초`) puts the *number* through a String placeholder and
  translates only the *unit/surrounding* text; the session rep/second units
  (`회` / `초` under the big number) are bare translated unit words. English uses
  plural forms where natural; CJK (zh/ja) and Korean have no plural distinction.
- FR-5. The numeric value itself (e.g. `0.5`, `1.5`) is formatted identically
  across locales (ASCII digits, `.` decimal separator) so timing display never
  changes meaning by locale — only the unit word is translated. The number is
  never passed through an ICU numeric placeholder (which would localize digits or
  decimal separator); it is composed in Dart as a `String` and passed as a
  `String` placeholder.
- FR-6. The device OS language selects the UI language automatically among the
  four supported locales. An unsupported device language resolves to English.
  English is the declared default/fallback (template locale).
- FR-7. Error strings that native sends to Flutter and that surface in the UI
  (via the event channel → `WorkoutState` → settings error text, and the
  Dart-side fallback messages in `main.dart`) are localized for all four locales.
  The chosen mechanism must keep iOS and Android at parity. Native-only strings
  that never reach Flutter (see A5) are not localized in this task.
- FR-8. CJK and Korean glyphs render correctly (no tofu/□) in all four languages,
  despite the bundled `Inter` font not including CJK glyphs.

## Non-Functional Requirements

- NFR-1. No regression in any existing behavior or in the visual design (dark +
  lime). Layout must not break for the longest translation of each control
  (buttons, toggles, title, steppers) — text must wrap/scale, not overflow.
- NFR-2. The i18n stack is the Flutter standard (`flutter_localizations` +
  `intl` + ARB / `gen-l10n`); no third-party localization package. The resolved
  `intl` version is captured by the committed `pubspec.lock` (see A6).
- NFR-3. Adding or editing a translation is a pure-resource change (edit an ARB),
  requiring no widget-logic edits.
- NFR-4. Generated localization code is produced by `flutter gen-l10n` /
  `flutter: generate: true`; the build (`flutter analyze` + `flutter test`) is
  green with `fvm` Flutter 3.44.4.

## Acceptance Criteria

1. `pubspec.yaml` declares `flutter_localizations` (sdk) and `intl`, and sets
   `flutter: generate: true`; `l10n.yaml` exists with `app_en.arb` as the
   template and `en` as the template locale.
2. Four ARB files exist under `lib/l10n/`: `app_en.arb` (template), `app_ko.arb`,
   `app_zh.arb` (Simplified), `app_ja.arb`. Every key present in the template is
   present in all four files (no missing keys → no untranslated fallbacks in a
   supported locale at runtime). This parity is enforced by a committed
   `test/l10n_parity_test.dart` that loads each ARB as JSON, strips `@@locale` and
   `@`-prefixed metadata keys, and asserts every non-template locale's key set is
   exactly equal to the template's (failing on missing or extra keys).
3. `MaterialApp` wires `localizationsDelegates` (including the generated
   `AppLocalizations.delegate` plus the three `flutter_localizations` delegates)
   and `supportedLocales` = {en, ko, zh-Hans, ja}.
4. Launching with device language set to each of English, Korean, Simplified
   Chinese, and Japanese shows the settings title, start button, both toggles,
   and the mode labels in that language (verified by a widget test per locale
   that pumps `RepBreathApp(platform: ..., locale: <locale>)`).
5. Launching with an unsupported device language (e.g. French/`fr`) shows the
   English UI (verified by a widget test pumping
   `RepBreathApp(platform: ..., locale: const Locale('fr'))`).
6. No user-facing literal Korean (or any hardcoded natural-language) string
   remains in `lib/ui/settings_screen.dart`, `lib/ui/session_screen.dart`, or in
   the Dart-side fallbacks of `lib/main.dart`; grep for Hangul in those files
   returns nothing except comments.
7. In the `ko` locale, the settings and session screens render byte-for-byte the
   same wording users see today (title, labels, hints, toggles, modes, helpers,
   units, buttons), confirming no Korean regression. The `errorAudioPrepareFailed`
   `ko` value is exactly `오디오를 준비하지 못했어요. 다시 시도해주세요.` (the
   current Dart fallback, asserted by `app_test.dart`).
8. The duration stepper shows `1 초` for 1.0s and `1.5 초` for 1.5s in `ko`, and
   the equivalent localized unit in en/zh/ja, with the numeric part unchanged
   across locales; the session rep unit shows `회` (ko) / localized equivalent,
   built via ICU/String placeholder (no `'$x 초'` concatenation remains).
9. A reminder-mode session started with device language set to en/zh/ja shows the
   guidance phase's *display label* localized (e.g. `Exercise 1`), while the
   spoken guidance remains Korean TTS and the number countdown remains English
   TTS (TTS unchanged — the `guidance` wire argument, its reminder-mode/non-preview
   gate, and number utterances are untouched).
10. A native error (e.g. missing English voice data) surfaces in the settings
    error area in the active UI locale on **both** iOS and Android, via the
    agreed error-code mechanism; `en` and `ko` messages (and zh/ja) are present
    for **every** native `fail(...)`/error path and every Dart-side fallback that
    can reach the UI (the exhaustive catalog is enumerated in the design).
11. CJK glyphs render without tofu in zh/ja (and Korean renders correctly),
    verified on at least one iOS and one Android target per the font-fallback
    design.
12. No layout overflow in the longest-translation locales: a per-locale widget
    test pumps the settings screen in `en` and `ja` in both `Prep mode` and
    `Reminder mode` and asserts `tester.takeException() == null` (the toggle
    option labels and title are plain soft-wrapping `Text`, so longer strings
    wrap rather than overflow; the stepper value scales down via `FittedBox`).
13. Existing tests still pass with no assertion rewrites to non-`ko` strings:
    - The three `RepBreathApp`-based widget tests (`app_test.dart`,
      `reminder_mode_test.dart`, `settings_scroll_test.dart`) pass
      `locale: const Locale('ko')` into `RepBreathApp`, preserving the current
      `find.text('운동 시작')`-style assertions.
    - The `reminder_mode_test.dart` guidance test that pumps a standalone
      `RepSessionScreen` is updated to wrap it in a `MaterialApp` carrying
      `AppLocalizations.localizationsDelegates`, `AppLocalizations.supportedLocales`,
      and `locale: const Locale('ko')`, so the localized session screen resolves
      `AppLocalizations` and still finds `운동1` / `자세를 준비하세요`.
    - `workout_test.dart` is unaffected (catalog `displayName`/`guidance` fields
      are unchanged; it does not render widgets).
    - `flutter analyze` and `flutter test` are green under `fvm` Flutter 3.44.4.

## Out of Scope

- Making TTS voice language follow the device language (numbers stay English,
  reminder guidance stays Korean). Deferred to a separate task.
- Traditional Chinese (`zh-Hant`) — Simplified only.
- An in-app manual language switcher.
- Localizing native-only strings that never reach the Flutter UI (Android
  notification title/channel/body/`MediaStyle` action labels, iOS Now-Playing
  metadata).
- Translating the reminder exercise *guidance* phrases or expanding the catalog
  (test-only `운동1/2/3` retained; subscription/user-input expansion is future).
- Right-to-left layout support (none of the four languages is RTL).
