# Ratio naming (박/박자 → 비율) — notes

Display-only change. Internal names (`beatCount`, `beatIntervalSeconds`,
settings keys, SessionPlan/SessionSnapshot wire fields, Swift engine) unchanged.
Ranges, defaults, reminder text and layout structure unchanged (only the
summary was added).

## breathingPreparation decision: INCLUDED in "1회"

The squat preparation phase adds a deterministic amount of time to every rep:

- `lib/exercise.dart:104-130` — `BreathingPattern.bracing` puts a
  `breathingPreparation` phase (`숨 참기 준비`) first in the squat template.
- `lib/session_plan.dart:10-12` — `kBracingPrepMinTenthsOfSecond = 20`.
- `lib/session_plan.dart:269-272` — `buildPlan` gives that phase
  `ceil(20 / tenths)` beats (`(20 + tenths - 1) ~/ tenths`).
- `ios/Runner/AppDelegate.swift:895-897` — `enterPhase` arms
  `beatCount × beatIntervalMs` for every phase, the prep phase included.
- `ios/Runner/AppDelegate.swift:936-942` — after the rep-completing phase the
  engine loops `(currentPhaseIndex + 1) % plan.phases.count`, so it re-enters
  phase 0 (prep) on **every** rep, not just the first.

So 1 rep = interval × (prep + a + b). The summary takes the beat counts from
`buildPlan(exercise, config)` (the same source native gets) and multiplies by
`beatIntervalTenths` in integer tenths, formatted as `${t ~/ 10}.${t % 10}`,
so no floating-point artifacts. Squat default (1.0초, 3:1, prep 2) →
`3 : 1 · 1회 6.0초`. The ratio part still shows only the two user-set values.

## Changed user-facing strings

| File | Old | New |
|---|---|---|
| lib/ui/settings_screen.dart | hint `1박의 길이` | `비율 1에 해당하는 시간` |
| lib/ui/settings_screen.dart | section `동작 박자` | `동작 비율` |
| lib/ui/settings_screen.dart | helper `각 동작을 몇 박 동안 할지 정해요` | `동작 사이의 시간 비율을 정해요` |
| lib/ui/settings_screen.dart | stepper value `{n}박` (×2) | `{n}` |
| lib/ui/settings_screen.dart | tooltips `{phase} 박자 줄이기/늘리기` | `{phase} 비율 줄이기/늘리기` |
| lib/ui/settings_screen.dart | row semantics `{phase} {n}박` | `{phase} 비율 {n}` (row label now uses the tooltip prefix; other rows unchanged, e.g. `리듬 간격 1.0초`) |
| lib/ui/settings_screen.dart | (new) summary text | `{a} : {b} · 1회 {t}초`, semantics `비율 {a} 대 {b}, 1회 {t}초` |
| lib/ui/session_screen.dart | beat indicator `{cur} / {total}박` | `{cur} / {total}` |
| lib/ui/session_screen.dart | beat semantics `{total}박 중 {cur}박째` | `{total} 중 {cur}번째` |
| lib/ui/settings_screen.dart | doc comments mentioning 동작 박자 / '2박' / '팔 접기 박자' | updated to 비율 |

Korean rep-count words (하나, 둘…) untouched.

## Verification

- `fvm dart format --set-exit-if-changed lib test` → `Formatted 18 files (0 changed)`, exit 0.
- `fvm flutter analyze` → `No issues found!`
- `fvm flutter test` → `+126: All tests passed!`
  - Updated: test/app_test.dart, test/settings_scroll_test.dart,
    test/ring_reverse_test.dart for the new strings/labels.
  - New `ratio summary` group in test/app_test.dart: default 1:2 →
    `1 : 2 · 1회 3.0초` (+ semantics label); interval 0.8 → `2.4`; interval
    stepper live update to 0.8 → `2.4`; squat default → `3 : 1 · 1회 6.0초`;
    ratio stepper live update (`2 : 2 · 1회 4.0초`, then `2 : 1 · 1회 3.0초`).
- `grep -rn "박" lib` →
  `lib/ui/rep_theme.dart:29:  // 글로우 여유 패딩(pt) — 호스트 박스 확장 + 반경 인셋으로 헤일로 잘림 방지`
  Only hit is a code comment ("박스" = box), so nothing user-facing is left.
- Simulator: `fvm flutter run -d 8E39496F-78DB-4BF8-9592-E3A4C56417D2`
  (iPhone 17 Pro, iOS 26.4, already booted). Screenshot
  `settings-ratio.png` shows the 운동 리듬 helper `비율 1에 해당하는 시간`, the
  `동작 비율` header with the summary `1 : 5 · 1회 3.0초` (saved config: 레그 컬,
  0.5초, 1:5 → 0.5×6 = 3.0 ✓), the new helper, and bare-number steppers
  `다리 접기 1` / `다리 펴기 5`. The whole section fits in one screenshot, so no
  second one was needed. App stopped afterwards.

## Commit

`89e26bc` on main: `feat: rename 박/박자 wording to 비율 and add ratio summary`
(this hash note was added in a follow-up docs commit).
