# Requirements — 리마인더 모드 (Reminder Mode)

## Summary

Add a new "리마인더 모드" (Reminder Mode) alongside the existing "준비 모드" (Preparation Mode) in the rep_breath strength-training breathing app. The feature spans the Flutter settings UI, the Dart `WorkoutSettings` model and platform-channel wire format, and the native iOS (`AppDelegate.swift`) / Android (`WorkoutService.kt`) audio engines.

In reminder mode the user picks an exercise from a data-driven dropdown (three test items for now). When the workout starts, the native engine speaks that exercise's Korean guidance phrase once (OS TTS, `ko-KR` / `Locale.KOREAN`), **then** runs the normal preparation countdown, **then** the main workout. Preparation mode remains 100% unchanged and is the default; reminder mode is a purely additive path. The dark + lime (`0xFFC7F24B`) theme, the 0.5-second contraction/release logic, the neon progress ring, and existing routing are all preserved.

Assumptions (noted explicitly; design review to confirm):
- `WorkoutSettings` gains two fields: a mode discriminator and a selected exercise identifier. Approach for the mode field (enum vs bool) is a design decision; this document treats "preparation" vs "reminder" as the two logical values regardless of encoding.
- The three test exercises are identified/displayed/narrated as: `운동1` → display "운동1" / guidance+TTS "운동 1"; `운동2` → "운동 2"; `운동3` → "운동 3". Guidance strings are passed Dart → native over the wire (not hardcoded natively), to ease the planned subscription-service user-input extension.
- Preparation/contraction/release times and start order are shared by both modes (no per-mode duplication).
- The number counting (preparation seconds, contraction `one`–`ten`) stays English TTS (`en-US`) in both modes. A reminder-mode session therefore intentionally mixes Korean guidance with English numbers.
- "First exercise" for legacy fallback means the first entry in the single data-driven exercise list.

## Functional Requirements

### Mode toggle (settings screen)
- A segment/toggle control selects between "준비 모드" (existing) and "리마인더 모드" (new), using the same design language as the existing "시작 순서" (수축 먼저 / 이완 먼저) segmented toggle in `lib/ui/settings_screen.dart` (same `RepTheme` panel/selected/foreground/muted tokens, same `Semantics` selected / `inMutuallyExclusiveGroup` treatment).
- Default selection is "준비 모드".
- Selecting a mode updates settings via the existing `onChange(settings.copyWith(...))` flow and persists through `saveSettings`.

### Exercise dropdown (settings screen)
- A standard Flutter dropdown (dark-themed per `RepTheme`) lets the user pick an exercise. It is meaningful/enabled only in reminder mode; in preparation mode it is disabled or hidden (presentation at design's discretion).
- Exactly three test exercises are offered, sourced from a single data-driven definition in Dart (identifier + display name + guidance phrase per exercise). No hardcoded per-exercise widget enumeration.
- The exercise list lives in one Dart location structured for future expansion to user-entered items (subscription service).

### Settings model + wire format (`lib/workout.dart`)
- `WorkoutSettings` gains a mode field and a selected-exercise identifier, integrated into `fromMap`, `toMap`, and `copyWith`.
- Native wire keys are updated on both `toMap` (Dart → native) and the native `loadSettings`/`saveSettings` return/stored dicts (iOS `validatedForStorage`/`loadSettings`, Android `storedSettings`/`loadSettings`/`saveSettings`).
- Shared timing fields (`preparation`, `contraction`, `release`, `contractionFirst`) are unchanged and used by both modes.
- Loading settings with no mode/exercise keys present (legacy stored values) safely falls back to preparation mode and the first exercise, with no crash.

### Native flow (iOS and Android, identical behavior)
- Reminder mode start sequence: speak selected exercise's Korean guidance phrase once → existing preparation countdown (`prepare(preparation)`) → `playPhase` main workout. Guidance is **prepended**; it does not replace the preparation countdown.
- Preparation mode has no guidance step — current behavior exactly.
- Guidance is Korean OS TTS (iOS `AVSpeechSynthesisVoice(language: "ko-KR")`, Android `Locale.KOREAN`), played once per session start.
- The guidance string is received from Dart over the wire, not hardcoded in native.
- Number counting (preparation seconds and contraction `one`–`ten`) remains English TTS in both modes.
- Voice-data check: preparation mode checks `en-US` only (current behavior). Reminder mode checks `en-US` **and** `ko-KR`; if Korean voice data is absent the session is blocked with a Korean-language error message (consistent in tone with existing messages like "기기 설정에서 영어 음성 데이터를 확인해주세요.").
- pause/resume keeps the existing branching: a paused preparation countdown resumes from its preserved remaining seconds; a mid-exercise pause prefixes a fixed 3-second preparation countdown before replaying the same numbered cycle.

### Session screen representation (`lib/ui/session_screen.dart`, minimal)
- During the guidance step the screen must not break (no overflow/exception). Use a minimal representation within the existing `_PhaseLayout`: the exercise name and/or a "자세를 준비하세요" label, with no ring and no number.
- When the preparation countdown begins, the screen transitions to the existing preparation presentation unchanged.
- Scope stays minimal — no new session visuals beyond the guidance label.

## Non-Functional Requirements
- iOS/Android parity: identical observable flow and state transitions across both native engines.
- Preparation mode behavior is byte-for-byte preserved; reminder mode adds a path, it does not refactor the existing one unnecessarily.
- Data-driven exercise model only — no widget-list hardcoding — to support the planned subscription user-input feature.
- Dark + lime theme and all existing dimensions/tokens in `rep_theme.dart` are reused, not re-invented.

## Acceptance Criteria

1. The settings screen shows a 2-option segmented toggle for "준비 모드" / "리마인더 모드" that visually and interactively matches the existing "시작 순서" toggle (same panel background, selected highlight, foreground/muted text colors, 44px+ tap targets, mutually-exclusive semantics).
2. On a fresh install / empty stored settings, the mode defaults to "준비 모드" and the app behaves identically to today (no guidance step, `en-US`-only voice check).
3. With "준비 모드" selected, the start → preparation countdown → workout sequence, the audio assets played, the English number TTS, and the session-screen phases are unchanged from current behavior (verified by the existing `app_test.dart` suite continuing to pass unmodified except where intentionally extended).
4. The exercise dropdown offers exactly three items whose display names are "운동1", "운동2", "운동3", rendered with the dark `RepTheme` style.
5. The three exercises are defined in exactly one data-driven Dart structure (identifier + display name + guidance phrase); adding/removing an exercise requires editing only that structure, and no exercise is enumerated as a standalone hardcoded widget.
6. The exercise dropdown is enabled/meaningful only in reminder mode; in preparation mode it is disabled or hidden and cannot change the selected exercise.
7. `WorkoutSettings` exposes a mode field and a selected-exercise identifier, and both are threaded through `fromMap`, `toMap`, and `copyWith`.
8. `WorkoutSettings.fromMap(settings.toMap()).toMap() == settings.toMap()` holds for a reminder-mode settings instance with a chosen exercise (round-trip stability, extending the existing `workout_test.dart` round-trip assertion).
9. `WorkoutSettings.fromMap({...legacy map with no mode/exercise keys...})` yields mode = preparation and exercise = the first list entry, without throwing.
10. The native wire format carries the mode and the guidance string (Dart-provided) to both iOS and Android; `start` arguments include the guidance text for reminder mode.
11. In reminder mode, a workout start plays the selected exercise's Korean guidance phrase exactly once via OS TTS (`ko-KR` / `Locale.KOREAN`) before the preparation countdown begins; for 운동1/운동2/운동3 the spoken phrase is "운동 1"/"운동 2"/"운동 3".
12. After the guidance finishes in reminder mode, the existing preparation countdown of `preparation` seconds runs, followed by the normal `playPhase` main workout — the guidance adds to, and does not replace, the countdown.
13. Preparation mode never plays a guidance step on either platform.
14. Preparation-phase seconds and contraction `one`–`ten` are spoken in English (`en-US`) in both modes; a reminder-mode session audibly mixes Korean guidance with English numbers, and this is treated as correct.
15. Starting a reminder-mode session when `ko-KR` voice data is unavailable is blocked before audio begins and surfaces a Korean-language error message; preparation mode's voice check remains `en-US`-only.
16. pause during the preparation countdown (in either mode) preserves and resumes from the remaining seconds; pause during contraction/release resumes via a fixed 3-second preparation countdown and replays the same numbered cycle — unchanged from current behavior.
17. pause/resume behavior during the reminder guidance step is explicitly specified in the design and does not crash or desync state; the design states the chosen (deliberately simple) behavior rather than over-engineering it.
18. During the guidance step the session screen renders a minimal representation (exercise name and/or "자세를 준비하세요", no ring, no number) inside `_PhaseLayout` and raises no layout overflow or exception; it transitions to the existing preparation screen when the countdown starts.
19. iOS and Android produce the same observable sequence and emitted state (`status`/`phase`/`remaining`/`count`) for an equivalent reminder-mode session.
20. `fvm flutter analyze` reports zero errors and no unused-element/unused-import warnings.
21. `fvm flutter test` passes, including new unit tests (model round-trip + legacy fallback for mode/exercise) and new widget tests (mode toggle default/switching, dropdown enablement per mode, guidance-step session rendering).
22. The iOS simulator build (`fvm flutter build ios --simulator` or equivalent) succeeds.
23. Work is committed locally with no push to any remote.

## Out of Scope
- User-entered / editable exercises and the subscription service (the model is only *prepared* for it; no input UI is built now).
- Real exercise guidance copy — the three test phrases "운동 1"/"운동 2"/"운동 3" stand in for authored content the user will supply later.
- Any change to contraction/release 0.5-second logic, the neon progress-ring visuals, pre-rendered WAV assets, or app routing.
- Localizing or translating the English number counting, or offering a language choice for numbers.
- New session-screen visuals beyond the minimal guidance label.
- Reworking the existing preparation-mode path beyond the additive wiring needed for the shared settings model.

## Known Pre-existing Test Failures (acceptable to remain failing)
Two pre-existing, unrelated settings-viewport hit-test failures already exist in the suite (small-screen / large-text-scale layout where `ensureVisible` + tap hit-testing is affected by viewport constraints). These are not introduced by this feature and are acceptable to remain failing; this feature must not introduce *new* failures beyond those two, and criterion 21 ("`fvm flutter test` passes") is evaluated net of these two known failures.
