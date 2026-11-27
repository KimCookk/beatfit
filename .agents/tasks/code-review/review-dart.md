# Dart app review (lib/) — HEAD a63a617

Whole-app Dart review, read-only. `fvm flutter analyze` is clean and all 133 tests pass. Contract field names, enum names and ranges match AppDelegate.swift. I found no bug that breaks a normal portrait workout. The most real problem is the new wheel-picker sheet in landscape.

Watch for: the wheel sheet can clip its 완료 button in landscape (likely); a stale error banner can reappear after foreground resume (confirmed by reading code, LOW); a few accessibility and large-text gaps.

**Verdict**: APPROVED (no blocking concerns; one MEDIUM worth fixing before wider use)

## Findings

### 1. MEDIUM (likely): wheel sheet overflows in landscape, 완료 unreachable
lib/ui/settings_screen.dart:618 (sheet) and :693-720 (content).
Info.plist allows landscape on iPhone and nothing in lib/ locks orientation. `showModalBottomSheet` without `isScrollControlled` caps height at 9/16 of the screen (about 226 pt on a landscape iPhone). The content is a drag handle, title, fixed 200 pt picker and a 56 pt button, roughly 330 pt in a non-scrolling Column. The bottom is clipped, so 완료 can be off screen and swipe-dismiss discards the choice. I did not run it in landscape; this is from reading the layout. The −/＋ buttons still work, so there is a workaround.
Fix: pass `isScrollControlled: true` and wrap the sheet Column in a `SingleChildScrollView` (or lock portrait).

### 2. LOW (confirmed): stale error banner comes back on foreground resume
lib/main.dart:78-81, 94-97, 116-118, 132.
`_error` is set from every error snapshot but only cleared inside `_perform`/`_load`. Native stays in `error` until `stop`/`start`. Changing a setting clears the banner (via `_perform`), then backgrounding and resuming calls `requestSnapshot`, native re-emits the same error snapshot and the banner reappears. `_load` has the same replay through its trailing `_onSnapshot()`.
Fix: track the last handled error snapshot (or clear `_error` on idle/stopped) and only show the banner when the error state is newly entered.

### 3. LOW (confirmed): saveSettings failure reports an audio error and leaves the workout view
lib/main.dart:131-143, 163-169.
`_change` goes through `_perform`, whose catch says "오디오를 준비하지 못했어요" and sets `_workout = false`. A failed settings save is not an audio problem.
Fix: give `_change` its own catch with a settings-specific message and leave `_workout` alone.

### 4. LOW (possible): picker result dropped silently if busy
lib/main.dart:163-165, settings_screen.dart:617-633.
`_change` returns early when `_busy`. The wheel sheet stays open while a preview-stop or save finishes, so a 완료 pressed at that moment is lost without feedback. Checked: steppers themselves are disabled while busy, so only the sheet path can hit this; the window is a few milliseconds.
Fix: queue the latest config while busy, or re-check after the sheet closes.

### 5. LOW (possible): settings load failure then start overwrites saved settings with defaults
lib/main.dart:120-125, 111-125.
If `loadSettings` throws, `_config` stays at defaults and Start is still enabled; `_start` calls `saveSettings(_config)`, replacing the stored values. Native validation is clamp-only so nothing crashes. I did not see a path that makes `loadSettings` throw in practice.
Fix: disable Start (or skip save) until a load succeeds.

### 6. LOW (possible): ratio summary and wheel items at very large text scale
lib/ui/settings_screen.dart:181 (summary in a Row, not flexible), :719-730 (wheel items, fixed 44 pt extent).
The squat summary ('2 : 3 : 1 · 1회 6.0초') is a non-wrapping Text beside an Expanded header. At the largest iOS accessibility sizes (about 3x) it likely exceeds the row width and overflows; the existing large-text test does not cover it. Wheel item text at 22 pt × 3 exceeds the 44 pt row and is clipped.
Fix: wrap the summary in `Flexible` with `FittedBox(scaleDown)` and use a `FittedBox` inside each wheel item.

### 7. LOW: row hints are hidden from screen readers
lib/ui/settings_screen.dart:527 (ExcludeSemantics around label and hint), :512 (row label only uses label + value).
The '리듬 간격' hint ('비율 1에 해당하는 시간') and the countdown hint are excluded and not part of the Semantics label, so VoiceOver users never hear them. The outer container label also repeats the inner button label ('X 1.0초' then 'X 1.0초, 탭하여 선택').
Fix: add `hint` to the outer Semantics `hint:` property and drop the duplicate value from one of the two labels.

### 8. NIT (possible): ring does not re-anchor on foreground resync
lib/ui/session_screen.dart:310-311.
`_ringKey` excludes beat, so a `requestSnapshot` re-emit of the same phase does not restart the ring from `phaseRemainingMs`; the ring relies on its own animation clock. The comment on `_ringInitialProgress` says resync resumes mid-phase, which holds only for newly built rings. I did not test backgrounding; Flutter tickers use wall-clock elapsed so drift is probably small.

### 9. NIT: dead or test-only code
- `_ErrorCard` (lib/ui/session_screen.dart:63-70, 368) is unreachable in the app: main.dart:94-97 leaves the workout view on `error`, so the error card is never rendered.
- `SessionPlan.fromMap`, `WorkoutPhase.fromMap` (lib/session_plan.dart) are test-only; `NativeWorkoutPlatform.dispose` (lib/workout.dart:68) is never called (app-lifetime object, harmless).
- `kBracingPrepMinTenthsOfSecond` no longer exists anywhere in lib/test/ios; nothing to clean.
Fix: delete `_ErrorCard` and its branch, or route `error` to it.

## Verified OK
- Contract with Swift: plan keys (`beatIntervalSeconds`, `countdownSeconds`, `transitionIntervalSeconds`, `breathingCueEnabled`, `reminderEnabled`, `reminderMessages`, `isPreview`, `phases[id,type,displayName,beatCount,breathingCue,metronomeTickSource,completesRep]`) and enum names match; Dart 1..5 beats sit inside native's accepted range; Swift snapshot decode defaults line up with the tolerant Dart decoder.
- Settings persistence: Dart and Swift clamp identically (interval 5..20 tenths, countdown 0..15, beats 1..5, non-finite → defaults). Legacy two-element `phaseBeatCounts` get prep=2 in both layers; old per-phase-seconds keys are ignored on read and dropped on first save.
- Integer-tenths math: interval stored as int tenths, ratio summary uses `tenths ~/ 10` and `% 10`, no float artifacts; `tenths / 10` sent to native rounds to the right milliseconds.
- Squat summary uses `buildPlan` phases, so it includes the prep ratio ('{prep} : {descend} : {ascend} · 1회 {t}초'), matching native duration math.
- Lifecycle: observer and snapshot listener are removed in `dispose`; every async continuation checks `mounted`; scroll and wheel controllers are disposed; ring controller disposed; `requestSnapshot` errors are swallowed.
- No exercise-id branching anywhere in lib/ (ids only used for lookup and sanitizing); no stray '박' in user-facing strings.
- Wheel picker: stale closure is not an issue (`widget.config` is read at call time); dismiss discards; initial item and range are correct; min/max tests exist.
