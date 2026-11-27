# Design Review — i18n for Rep Breath

Reviewed: `/.agents/tasks/i18n/design.md` against `/.agents/tasks/i18n/requirements.md`,
with the design's claims about existing source verified against `lib/main.dart`,
`lib/workout.dart`, `lib/ui/settings_screen.dart`, `lib/ui/session_screen.dart`,
`lib/ui/rep_theme.dart`, `ios/Runner/AppDelegate.swift`,
`android/.../WorkoutService.kt`, the four `test/*.dart` files, `pubspec.yaml`,
`.fvmrc`, and `pubspec.lock`.

This is a mature document (two prior review rounds already folded in). Most of
the seven mandated review areas are covered concretely and correctly. The
findings below are the residual gaps.

## Verdict

CHANGES_REQUESTED — 1 HIGH, 2 MEDIUM (plus NITs). Count of HIGH+MEDIUM > 0.

---

## Findings

### 1. HIGH — Synthetic `package:flutter_gen` import is an unverified, high-risk assumption

**Where:** design.md → "Configuration and generated code" → "Decision: generated
vs synthetic package import"; and every import line
`import 'package:flutter_gen/gen_l10n/app_localizations.dart';` (main.dart
snippet, Integration points 4/6).

**Problem:** The design states as fact that the synthetic `package:flutter_gen`
output is "the documented Flutter 3.x default" and chooses it. This is exactly
the kind of "the tooling does X" claim the reviewer must not take on faith, and
it could not be verified for the pinned toolchain. In the real Flutter line the
synthetic-package path for gen-l10n has been **deprecated and is being removed**
in favor of generating into a real source directory; projects on recent SDKs get
a deprecation warning (and eventually a hard error) and must set
`synthetic-package: false` with an explicit `output-dir`. If that applies to the
pinned SDK, the chosen default breaks NFR-4 / AC-13's "`flutter analyze` and
`flutter test` are green" gate — the whole acceptance bar — and every `import
'package:flutter_gen/...'` line in the design is wrong. The design even admits
the risk ("If a future tooling issue surfaces … switching to
`synthetic-package: false` is a localized change") but ships the deprecated path
as the primary decision rather than resolving it.

**Fix (choose one, concretely):**
- Verify against the actual pinned SDK which output mode gen-l10n uses (run
  `fvm flutter gen-l10n --help` / a throwaway `flutter gen-l10n` and inspect
  where it writes and whether a deprecation is emitted), and pin the decision to
  the verified behavior; **or**
- Default to the non-synthetic path now and make it the specified design:
  ```yaml
  # l10n.yaml
  arb-dir: lib/l10n
  template-arb-file: app_en.arb
  output-localization-file: app_localizations.dart
  output-class: AppLocalizations
  synthetic-package: false
  output-dir: lib/l10n/generated
  nullable-getter: false
  ```
  and change every import to
  `import 'package:rep_breath/l10n/generated/app_localizations.dart';` (or a
  relative import), and add `lib/l10n/generated/` handling to version control /
  `flutter analyze` scope as needed.

Either way the design must state the verified-correct import path, because the
import path is referenced in production code (main.dart), both screens, and the
tests.

---

### 2. MEDIUM — `a11yRepCount` ICU `{count}` placeholder conflicts with the stated locale-stable-number invariant (FR-5)

**Where:** design.md → "Units and composed semantics (ICU design)", the
`a11yRepCount` row and bullet; and "Invariants and ownership" → "The numeric
timing value is locale-independent".

**Problem:** FR-5 and the design's own invariant say the app never passes a
number through an ICU numeric placeholder because that localizes digits/grouping.
`a11yRepCount` is specified as `{count, plural, …{… {count} …}}` with `count`
typed as `int`. The `{count}` reference inside the message is rendered by `intl`
as a locale-formatted number — e.g. for a large rep count in `en` it can acquire
a thousands separator — which is precisely the behavior FR-5 forbids. The design
does not acknowledge that the plural key is an exception to its own invariant,
nor bound it. (It is lower blast-radius than the timing display because it is an
a11y/spoken label, but it is an unreconciled contradiction between two sections.)

**Fix:** Either (a) explicitly scope the invariant to say "the *timing* value is
locale-stable; the a11y rep **count** uses ICU plural selection and its numeral
is locale-formatted, which is acceptable because rep counts are small integers
and it is a spoken label" — i.e. carve out the documented exception; or (b) keep
the plural branch keyed on `count` for *selection* but interpolate a
pre-formatted ASCII string for the *displayed* numeral (pass both a
`count` int for selection and a `countText` String placeholder, rendering
`{countText}` inside the branches) if byte-stable numerals are required here too.
State which, so the implementer doesn't silently re-introduce locale formatting.

---

### 3. MEDIUM — `errorMessage` code→getter mapping is described but never specified; one native code (`resumeFailed`/`mediaServicesReset`) has no listed ARB key guarantee check

**Where:** design.md → "Resulting error ARB keys" table + the `errorMessage(l10n,
code)` paragraph; the native catalog uses bare codes
(`audioPrepareFailed`, `mediaServicesReset`, `resumeFailed`, `englishVoiceMissing`,
…) while the ARB table uses `errorXxx` keys.

**Problem:** The resolver `errorMessage(l10n, code)` is the single point where a
wire code becomes text, but its mapping table is only described ("maps each code
string to the corresponding `l10n.errorXxx` getter") and never written out. The
wire codes (`audioPrepareFailed`) and the ARB getters (`errorAudioPrepareFailed`)
differ by prefix/case, so the mapping is non-trivial and is the most likely place
for a silent typo that routes a real error to the generic default. A reader
cannot confirm every one of the ~10 codes has a getter without reconstructing the
transform by hand. This is a "signature referenced but not defined" gap for a
function the design calls unit-testable.

**Fix:** Write the resolver body explicitly, e.g.:
```dart
String errorMessage(AppLocalizations l10n, String? code) => switch (code) {
  'audioConnection'     => l10n.errorAudioConnection,
  'loadSettingsFailed'  => l10n.errorLoadSettingsFailed,
  'audioPrepareFailed'  => l10n.errorAudioPrepareFailed,
  'englishVoiceMissing' => l10n.errorEnglishVoiceMissing,
  'koreanVoiceMissing'  => l10n.errorKoreanVoiceMissing,
  'audioFocusBusy'      => l10n.errorAudioFocusBusy,
  'assetMissing'        => l10n.errorAssetMissing,
  'mediaServicesReset'  => l10n.errorMediaServicesReset,
  'resumeFailed'        => l10n.errorResumeFailed,
  'playbackFailed'      => l10n.errorPlaybackFailed,
  _                     => l10n.errorPlaybackFailed, // unknown/null → generic
};
```
and add a unit-test obligation that asserts every code emitted by the native
catalog has a non-default mapping (so a missing arm is caught, not silently
collapsed to the generic message).

---

### 4. NIT — `intl: any` invites a resolver warning

**Where:** design.md → "Configuration and generated code".

**Problem:** `intl: any` works and is pinned by the committed `pubspec.lock`, but
`flutter_localizations` from the SDK already carries a constrained `intl`
dependency; declaring `intl: any` can surface a resolver hint and is generally
discouraged style. Low impact.

**Fix:** Prefer declaring `intl` with the caret range the SDK resolves to (read
it from the resolved `pubspec.lock` after a first `pub get`), or drop the direct
`intl` dependency entirely if nothing in `lib/` imports `package:intl` directly
(gen-l10n's output pulls it transitively). Keep `pubspec.lock` committed either
way.

---

### 5. NIT — `a11yGuidancePosition` en wording reads awkwardly

**Where:** design.md → "Units and composed semantics" table, `a11yGuidancePosition`
en value `{exercise} get into position`, and the null-fallback case
`Guide get into position`.

**Problem:** With the fallback label substituted, the English a11y string becomes
"Guide get into position", which is not a grammatical English sentence (the ko
`안내 자세를 준비하세요` reads naturally; the literal English mirror does not).
Screen-reader quality NIT, not a correctness blocker.

**Fix:** Give the no-exercise case its own natural phrasing, e.g. a separate key
`a11yGuidancePositionGeneric` → `Get into position` used when `exerciseName` is
null, and keep `a11yGuidancePosition` → `{exercise}: get into position` for the
named case. (Does not change ko behavior.)

---

## Verified Assumptions

These design claims about existing source were checked and are correct:

- **Settings-screen string inventory** — every literal in the FR-1 table exists
  in `lib/ui/settings_screen.dart` at the stated call sites (title
  `나만의 템포를\n만들어 보세요.`, stepper labels/hints, `시작 순서`/`수축 먼저`/
  `이완 먼저`, `모드`/`준비 모드`/`리마인더 모드`, preview
  `한 번 미리 듣기`/`미리 듣기 정지`, start `운동 시작`/`준비 중`, reload
  `설정 다시 불러오기`, step tooltips `$label 시간 줄이기`/`늘리기`). ✓
- **Session-screen string inventory and semantics labels** — phase labels,
  helpers, units (`초`/`회`), buttons (`일시정지`/`재개`/`정지`), and the composed
  `semanticsLabel`s (`안내 횟수 N회`, `준비 N초`, `준비 일시정지, 남은 N초`,
  `${exerciseName ?? '안내'} 자세를 준비하세요`) all exist in
  `lib/ui/session_screen.dart` exactly as the design restates them. ✓
- **`_formatHalf` returns `'$text 초'`** — confirmed in settings_screen.dart; the
  refactor target (numeric-part-only) is accurate, and it is the only `'$x 초'`
  concatenation. ✓
- **`_phaseView(double width)` is a private method called inside the
  `LayoutBuilder` builder** where a `BuildContext context` is in scope
  (`Center(child: _phaseView(constraints.maxWidth))`), so the proposed
  `_phaseView(BuildContext, double)` signature change is feasible. ✓
- **`ExerciseCatalog` has both `displayName` (`운동1`) and `guidance` (`운동 1`)**
  and `workout_test.dart` does not render widgets — so keeping `displayName` on
  the class while making the UI resolve labels from ARB is correct and
  non-breaking. ✓
- **`start()` guidance gate** `(settings.mode == WorkoutMode.reminder && !preview)`
  and the `'guidance'` wire key exist in `workout.dart` and are untouched by the
  design — TTS behavior preservation claim is accurate. ✓
- **`RepTheme.data`** sets `fontFamily: 'Inter'` and builds its text theme via
  `ThemeData.dark().textTheme.apply(fontFamily: 'Inter', …)`; `Inter.ttf` is the
  only bundled font (pubspec `fonts:`). The CJK-fallback premise (tofu risk) and
  the "`TextTheme.apply` has no `fontFamilyFallback` param" claim are correct —
  `apply` indeed takes no such parameter, so the per-style `copyWith` mapping is
  the right mechanism. ✓
- **The big tabular number** uses `const TextStyle(fontSize: 140, …
  fontFeatures: [FontFeature.tabularFigures()])` with ASCII digits — unaffected
  by CJK fallback, as the design states. ✓
- **Native error sites (iOS)** — all ten `fail(...)` / notification / remote-resume
  Korean sentences in `AppDelegate.swift` exist with the exact wording the
  catalog lists (method-handler catch `…다시 시작해주세요.`, mediaServicesReset,
  resume, en-US guard, ko-KR guard, assetMissing, playbackFailed variants). ✓
- **Native error sites (Android)** — all twelve `fail(...)` sentences in
  `WorkoutService.kt` exist with the exact wording the catalog lists. ✓
- **iOS `fail(_ text: String)` / Android `fun fail(message: String)`** — both are
  single-String signatures as the design claims; passing a code instead of a
  sentence is a value-only change. ✓
- **`emit()` structure** — iOS `if let message { values["message"] = message }`
  and Android `events?.success(mapOf(… "message" to error …))` match the design's
  before-state, so the proposed `errorCode` edits graft on cleanly. ✓
- **Dart-side error fallbacks** — `_onState` default `소리를 재생하지 못했어요. 다시
  시작해주세요.`, `_load` catch `설정을 불러오지 못했어요. 다시 불러와주세요.`,
  `_perform` catch `오디오를 준비하지 못했어요. 다시 시도해주세요.`, and the
  channel `onError` `오디오 연결을 확인한 뒤 다시 시작해주세요.` all exist exactly;
  `_error` is a `String?` field — the rename to `_errorCode` is accurate. ✓
- **Finding-4 test coupling** — `app_test.dart` asserts
  `find.textContaining('다시 시도')` (not `다시 시작`), so the design's insistence
  that `errorAudioPrepareFailed`'s ko value be `…다시 시도해주세요.` is correct and
  necessary. ✓
- **Test pump sites** — `app_test.dart`, `settings_scroll_test.dart`, and the two
  `RepBreathApp`-based `reminder_mode_test.dart` tests all call
  `RepBreathApp(platform: …)` with no `locale`, and the guidance test pumps a
  standalone `RepSessionScreen` inside a bare `MaterialApp(home: Scaffold(body:
  …))` with `exerciseName: '운동1'` and asserts `운동1` / `자세를 준비하세요`. The
  design's per-file test edits (add `locale: const Locale('ko')`; wrap the
  guidance test's `MaterialApp` with the delegates) are exactly what those files
  need. ✓
- **A5 scope boundary** — iOS `MPNowPlayingInfo` does contain Korean literals
  (`일시정지`, `운동 소리 안내`) in `emit()`; these never reach Flutter, so
  excluding them is correct, not a missed string. ✓
- **`.fvmrc` pins `3.44.4`** and **`pubspec.lock` is present** — the version-authority
  assumption (A6/NFR-2) is grounded. ✓
- **`flutter_localizations`/`intl` absent and `generate:` absent in `pubspec.yaml`**,
  with `uses-material-design`, `assets`, `fonts` present — the additive-config
  plan is accurate. ✓

## Unverified / Wrong Assumptions

- **WRONG / UNVERIFIED (Finding 1):** "the default **synthetic package**
  (`package:flutter_gen/gen_l10n/...`) … is the documented Flutter 3.x default."
  The synthetic-package output mode for gen-l10n is deprecated/being removed on
  recent Flutter and may emit a deprecation or require `synthetic-package: false`;
  the design asserts the default without verifying it against the pinned SDK, and
  if it is wrong it breaks the "analyze/test green" acceptance gate and every
  generated-import line. Must be verified or switched to the explicit output-dir
  path.
- **UNVERIFIED (Finding 2):** the claim that number formatting is universally
  locale-stable is not fully true given `a11yRepCount`'s ICU `{count}` numeral;
  the design does not reconcile this with its own invariant.
- **UNDERSPECIFIED (Finding 3):** the `errorMessage` code→getter mapping is
  asserted to exist and be correct but is never written out; its correctness for
  all ~10 codes could not be verified from the document.
- **Could not be verified by document review (out of scope of this review, noted
  for the implementer, not a finding):** actual CJK glyph rendering on real
  iOS/Android devices (AC-11) and the live native→Flutter error round-trip
  (AC-10 parity) are inherently device/runtime checks; the design correctly
  classifies these as manual/integration verification.
