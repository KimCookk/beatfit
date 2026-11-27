# 러닝 케이던스 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 운동 목록에 "러닝"을 추가해 케이던스(160/165/170/175/180)에 맞춘 한 발 기준 박자를 재생하고, 횟수 대신 스톱워치를 보여 준다.

**Architecture:** 러닝은 박자 1개짜리 구간 하나로 이루어진 `SessionPlan`이다. 간격은 `120 / 케이던스`초이며 기존 iOS 엔진이 그대로 반복한다. 케이던스는 별도 설정 값(`runningCadence`)으로 저장하고, 스톱워치는 스냅샷 상태에 따라 앱 쪽에서 센다.

**Tech Stack:** Flutter 3.44.4 / Dart 3.12.2(`fvm flutter`), iOS Swift(`ios/Runner/AppDelegate.swift`, XCTest `ios/RunnerTests`).

**Spec:** `.agents/tasks/running-cadence/design.md`

## Global Constraints

- 케이던스 프리셋은 `160, 165, 170, 175, 180`이고 기본값은 `170`이다.
- 박자 간격(초) = `120 / 케이던스`. 170 → 0.706초. 0.1초 단위로 반올림하지 않는다.
- 박자음은 기존 `tick_active`를 쓴다. 새 음원은 만들지 않는다.
- 러닝 플랜: 호흡음·동작 안내(reminder)·횟수 음성은 모두 끈다. `breathingCueEnabled=false`, `reminderEnabled=false`, `reminderMessages=[]`, `completesRep=false`.
- 러닝에서는 "미리 듣기"를 숨긴다.
- 기존 운동 6개의 플랜과 동작은 바뀌지 않는다.
- Android 네이티브는 스텁이라 범위 밖이다.
- 화면 문구는 한국어 해요체다.
- 커밋 메시지는 `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`로 끝낸다.

## Review Focus

- 이전 버전에서 저장된 설정(`runningCadence` 없음) → 케이던스 170으로 복원된다.
- 범위를 벗어난 케이던스(0, 999, NaN) → 100..220으로 고정된다. 앱이 죽지 않는다.
- 러닝 중 일시정지 → 스톱워치가 멈추고, 재개하면 이어서 센다.
- 카운트다운·전환 중 → 스톱워치가 0:00에서 움직이지 않는다.
- 러닝을 마친 뒤 같은 운동을 다시 시작 → 스톱워치가 0부터 시작한다.
- 1시간이 넘는 러닝 → `1:00:00`처럼 표시된다.

---

### Task 1: 러닝 운동 데이터와 케이던스 설정

**Files:**
- Modify: `lib/exercise.dart`
- Test: `test/running_cadence_test.dart` (create)
- Modify: `test/exercise_test.dart:7`, `test/workout_test.dart:254`, `test/reminder_mode_test.dart:111` (카탈로그 7 → 8)

**Interfaces:**
- Produces: `BreathingPattern.cadence({required String label})` — 구간 하나(`id:'active'`, `PhaseType.active`, `BreathingCue.none`, 기본 박자 1). `bool get isCadence` on `BreathingPattern`과 `Exercise`.
- Produces: `abstract final class RunningCadence { static const presets = [160, 165, 170, 175, 180]; static const defaultSpm = 170; static const min = 100; static const max = 220; }`
- Produces: `ExerciseSessionConfiguration.runningCadence` (`int`, 생성자 `int runningCadence = RunningCadence.defaultSpm`로 받아 `min..max`로 고정), `copyWith(runningCadence:)`, `toMap()`의 `'runningCadence'` 키, `fromMap`의 같은 키(없거나 숫자가 아니면 170).
- Produces: `ExerciseRepository.items` 끝에 `id: 'running'`, `name: '러닝'` 추가.
- 기존 getter 처리: `Exercise.defaultBeats`는 cadence면 `PhaseBeats(1, 1)`을 돌려준다. `Exercise.secondPhaseLabel`은 cadence면 `''`을 돌려준다. `BreathingPattern.secondNonPrepPhase`는 cadence에서 호출하지 않는다.
- `withPhaseBeats`, `_sanitizeBeats`, `copyWith`는 `runningCadence`를 보존해야 한다(모든 생성 경로에서 전달).

- [ ] **Step 1: Write the failing tests** in `test/running_cadence_test.dart`
  - `'running is the last catalog entry and is a cadence exercise'`: `ExerciseRepository.byId('running').name == '러닝'`, `.isCadence == true`, `items.last.id == 'running'`, 다른 6개는 `isCadence == false`.
  - `'defaults to 170'`: `ExerciseSessionConfiguration().runningCadence == 170`.
  - `'clamps out-of-range and keeps presets'`: `runningCadence: 0` → 100, `999` → 220, `175` → 175.
  - `'round-trips through toMap/fromMap'`: `runningCadence: 160` 후 복원하면 160.
  - `'old settings without the key restore 170'`: `fromMap({'exerciseId': 'squat'}).runningCadence == 170`; `fromMap({'runningCadence': 'x'})`와 `double.nan`도 170.
  - `'withPhaseBeats and copyWith preserve the cadence'`.
  - 기존 세 테스트의 카탈로그 개수·이름 목록 기대값에 `'running'`/`'러닝'`을 추가한다.

- [ ] **Step 2: Run tests to verify they fail** — `fvm flutter test test/running_cadence_test.dart` → FAIL(`runningCadence`, `isCadence` 미정의).

- [ ] **Step 3: Implement** the interfaces above in `lib/exercise.dart`. 러닝 `Exercise`는 `reminders`를 비운다. 기존 `fromMap`의 `_intOrNull`을 재사용한다.

- [ ] **Step 4: Run** `fvm flutter test && fvm flutter analyze` → 모두 통과, 경고 0. (`reminder_mode_test`/`settings_scroll_test`가 러닝 선택 시 깨지면 Task 4에서 고친다고 표시하지 말고 여기서 최소 수정한다.)

- [ ] **Step 5: Commit** — `git add lib/exercise.dart test && git commit -m "feat: add running exercise and cadence setting"`

---

### Task 2: 러닝 플랜 생성

**Files:**
- Modify: `lib/session_plan.dart` (`buildPlan`)
- Test: `test/running_cadence_test.dart`

**Interfaces:**
- Consumes: Task 1의 `Exercise.isCadence`, `ExerciseSessionConfiguration.runningCadence`.
- Produces: `buildPlan`이 cadence 운동에서 `SessionPlan`을 돌려준다. `beatIntervalSeconds = 120 / runningCadence`(반올림 없음), `phases`는 하나(`id:'active'`, `displayName:'러닝'`, `beatCount:1`, `breathingCue:none`, `metronomeTickSource:'tick_active'`, `completesRep:false`), `breathingCueEnabled:false`, `reminderEnabled:false`, `reminderMessages:[]`, `countdownSeconds`는 설정값, `transitionIntervalSeconds`는 기존 정책값.

- [ ] **Step 1: Write the failing tests**
  - `'170 spm plans one tick per 0.706 s'`: `plan.beatIntervalSeconds` closeTo `120 / 170` (1e-12), `(plan.beatIntervalSeconds * 1000).round() == 706`.
  - `'every preset maps to 120/spm'`: 프리셋 5개 각각 closeTo `120 / spm`. 160 → 0.75, 180 → 0.6667.
  - `'single silent phase'`: `phases.length == 1`, 위 필드 값 전부, `plan.toMap()['phases']` 길이 1.
  - `'reminder and breathing flags are off even when enabled in config'`: `reminderEnabled: true`, `breathingCueEnabled: true`인 설정에서도 플랜은 꺼짐·빈 메시지.
  - `'other exercises are unchanged'`: `bicepCurl` 플랜이 `build_plan_test.dart`의 기대와 같다(기존 테스트가 그대로 통과).

- [ ] **Step 2: Run** `fvm flutter test test/running_cadence_test.dart` → FAIL.

- [ ] **Step 3: Implement** — `buildPlan` 맨 앞에서 `exercise.isCadence`이면 위 플랜을 만들어 반환한다. 기존 경로는 건드리지 않는다.

- [ ] **Step 4: Run** `fvm flutter test && fvm flutter analyze` → 통과.

- [ ] **Step 5: Commit** — `git commit -am "feat: build a single-phase cadence plan for running"`

---

### Task 3: iOS 설정 저장에 케이던스 추가

**Files:**
- Modify: `ios/Runner/AppDelegate.swift` (`validatedSettings`, 약 429~450행)
- Test: `ios/RunnerTests/RunnerTests.swift` (`SettingsValidationTests`)

**Interfaces:**
- Produces: `validatedSettings`가 `"runningCadence"`(`Int`)를 돌려준다. 값이 없거나 숫자가 아니면 170, 있으면 반올림 후 100..220으로 고정한다. 큰 값도 `Int` 변환 전에 먼저 고정한다(기존 방식과 동일).

- [ ] **Step 1: Write the failing tests** — `SettingsValidationTests`에 추가:
  - `testRunningCadenceDefaultsTo170`: `validatedSettings([:])["runningCadence"] as? Int == 170`.
  - `testRunningCadencePassesThroughAndClamps`: 175 → 175, 0 → 100, 999 → 220, `Double.nan` → 170, `"x"` → 170.
  - 기존 `testUnknownKeysAreDropped`의 허용 키 집합에 `"runningCadence"`를 추가한다.

- [ ] **Step 2: Run** `cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:RunnerTests/SettingsValidationTests` → FAIL. (`Runner` 스킴 이름은 `xcodebuild -list`로 확인한다. 실행이 막히면 막힌 이유를 보고하고 Step 3의 타입 검사로 대신한 사실을 남긴다.)

- [ ] **Step 3: Implement** the clamp in `validatedSettings` and add the key to the returned dictionary.

- [ ] **Step 4: Run** 같은 명령 → PASS. 이어서 `RunnerTests` 전체를 실행해 기존 테스트가 깨지지 않았는지 확인한다.

- [ ] **Step 5: Commit** — `git commit -am "feat(ios): persist running cadence setting"`

---

### Task 4: 설정 화면 — 케이던스 칩

**Files:**
- Modify: `lib/ui/settings_screen.dart` (약 86~300행의 `build`)
- Test: `test/running_cadence_test.dart` (위젯 테스트, 기존 `FakeWorkout` 패턴은 `test/app_test.dart:9`를 따른다)

**Interfaces:**
- Consumes: `Exercise.isCadence`, `ExerciseSessionConfiguration.runningCadence`, `RunningCadence.presets`, `copyWith(runningCadence:)`.
- Produces: 러닝 선택 시 화면 구성 — "리듬 간격"·"동작 비율" 블록(비율 요약, 구간 스테퍼 전부), 리마인더/호흡 안내 토글, "한 번 미리 듣기" 버튼을 숨긴다. 대신 `_SectionHeader('케이던스')`와 프리셋 5개 `ChoiceChip`(각 라벨 `'170'` 형식, 선택된 칩은 `runningCadence`와 같은 값)과 보조 문구 `'걸음/분 · 한 발 기준 0.71초마다 박자가 울려요'`(초는 선택값에서 계산해 소수 둘째 자리)를 보여 준다. "시작 카운트다운" 스테퍼와 "운동 시작" 버튼은 유지한다. 칩은 `widget.busy`일 때 비활성화한다. 각 칩의 `Semantics` 라벨은 `'케이던스 170 걸음/분'`.

- [ ] **Step 1: Write the failing widget tests**
  - `'running hides rhythm, ratio, toggles and preview'`: 러닝 선택 후 `find.text('리듬 간격')`, `'동작 비율'`, `'리마인더'`, `'호흡 안내'`, `'한 번 미리 듣기'`가 없고 `'케이던스'`와 칩 5개(`'160'..'180'`)가 있다. `'시작 카운트다운'`과 `'운동 시작'`은 있다.
  - `'tapping 175 saves the cadence'`: `175` 칩을 탭하면 `FakeWorkout.saveSettings`로 `runningCadence == 175`가 전달된다.
  - `'other exercises keep the current layout'`: 체스트 프레스에서는 기존 문구가 모두 있고 `'케이던스'`는 없다.
  - 기존 설정 스크롤 테스트(`test/settings_scroll_test.dart`)가 러닝 포함 전 운동에서 통과한다(가로 화면에서 "운동 시작" 접근 가능).

- [ ] **Step 2: Run** `fvm flutter test test/running_cadence_test.dart` → FAIL.

- [ ] **Step 3: Implement** — `build`에서 `exercise.isCadence`로 분기한다. 칩 줄은 `Wrap`으로 두어 큰 글씨에서도 줄바꿈된다. 기존 위젯 스타일(`RepTheme`)을 따른다.

- [ ] **Step 4: Run** `fvm flutter test && fvm flutter analyze` → 통과.

- [ ] **Step 5: Commit** — `git commit -am "feat: cadence chips on the settings screen for running"`

---

### Task 5: 스톱워치와 세션 화면

**Files:**
- Create: `lib/running_stopwatch.dart`
- Modify: `lib/main.dart` (`_WorkoutHomeState`, `_workoutView`)
- Modify: `lib/ui/session_screen.dart` (`RepSessionScreen`, `_phaseView`)
- Test: `test/running_stopwatch_test.dart` (create), `test/running_cadence_test.dart`

**Interfaces:**
- Produces: `class RunningStopwatch { RunningStopwatch({Duration Function()? now}); Duration get elapsed; void onState(SessionState state); void reset(); static String format(Duration d); }` — `now`는 테스트용 시계(기본은 `Stopwatch` 기반 단조 시계). `onState`는 상태가 `firstPhase`, `secondPhase`, `repCompleted`, `breathingPreparation`이면 시간을 세고, 그 외(`paused`, `countdown`, `transition`, `reminder`, `idle`, `stopped`, `completed`, `error`, `unsupported`)이면 멈춘다. `idle`/`stopped`/`completed`/`error`는 멈춘 뒤 0으로 초기화한다. `format`은 1시간 미만 `mm:ss`(예 `07:05`), 이상이면 `h:mm:ss`(예 `1:00:00`)이다.
- Produces: `RepSessionScreen({... int? cadenceSpm, Duration? elapsed})`. `cadenceSpm != null`이면 활성 구간과 일시정지 화면이 아래처럼 바뀐다 — 큰 숫자 자리에 `RunningStopwatch.format(elapsed ?? Duration.zero)`, 단위(`unit`)는 빈 문자열, 라벨은 `'러닝'`(일시정지 중에는 `'러닝 멈춤'`), 보조 문구는 `'$cadenceSpm 걸음/분'`, 진행 링과 박자 표시(`beat`)는 숨긴다. `Semantics` 라벨은 `'경과 시간 ${format}'`. 카운트다운·전환·reminder 화면은 그대로다.
- `_WorkoutHomeState`는 `RunningStopwatch`를 하나 갖고, `_onSnapshot`에서 `onState(snapshot.state)`를 호출한다. `_start()`에서 시작 전에 `reset()`한다. 러닝 운동이고 세션 중일 때만 200ms 주기 `Timer`로 `setState`해 화면을 갱신하며, 세션이 끝나거나 `dispose`되면 타이머를 취소한다. `_workoutView`는 `ExerciseRepository.byId(_config.exerciseId).isCadence`일 때 `cadenceSpm: _config.runningCadence`, `elapsed: _stopwatch.elapsed`를 넘긴다.

- [ ] **Step 1: Write the failing tests**
  - `test/running_stopwatch_test.dart` (가짜 `now` 사용):
    - `'counts only in phase states'`: `countdown`에서 5초 진행 → `elapsed == 0`; `firstPhase`에서 3초 → 3초.
    - `'pauses and resumes'`: `firstPhase` 3초 → `paused` 10초 → `firstPhase` 2초 → `elapsed == 5초`.
    - `'repCompleted and secondPhase keep counting'`.
    - `'resets after stop'`: `firstPhase` 3초 → `stopped` → `elapsed == 0`; 다시 `firstPhase` 1초 → 1초.
    - `'reset() clears even while running'`.
    - `'format'`: `0` → `00:00`, `65초` → `01:05`, `59분59초` → `59:59`, `3600초` → `1:00:00`, `3725초` → `1:02:05`.
  - `test/running_cadence_test.dart` 위젯 테스트:
    - `'running session shows stopwatch and cadence, no rep count'`: 스냅샷 `firstPhase`로 `RepSessionScreen(cadenceSpm: 170, elapsed: 65초)`를 그리면 `'01:05'`, `'170 걸음/분'`, `'러닝'`이 보이고 `'회'`는 보이지 않는다.
    - `'paused running shows the frozen time and 러닝 멈춤'`.
    - `'non-running session still shows the rep count'`: `cadenceSpm: null`이면 기존대로 `repCount`와 `'회'`가 보인다(`app_test.dart`의 기존 기대가 그대로 통과).
    - 통합: `WorkoutHome` + `FakeWorkout`으로 러닝을 선택해 시작하면 `FakeWorkout.started` 플랜의 `phases.length == 1`이다.

- [ ] **Step 2: Run** `fvm flutter test test/running_stopwatch_test.dart test/running_cadence_test.dart` → FAIL.

- [ ] **Step 3: Implement** the interfaces above. 일시정지 `_phaseView`의 기존 호출부는 `cadenceSpm == null`이면 바꾸지 않는다.

- [ ] **Step 4: Run** `fvm format lib test && fvm flutter analyze && fvm flutter test` → 포맷 변경 없음, 경고 0, 전체 통과.

- [ ] **Step 5: Commit** — `git add lib test && git commit -m "feat: stopwatch session screen for running"`

---

### Task 6: 실기기 확인과 문서

**Files:**
- Modify: `README.md` ("첫 버전" 근처에 러닝 항목 설명, "기기에서 확인할 흐름"에 러닝 확인 항목)
- Create: `.agents/tasks/running-cadence/verification.md`

- [ ] **Step 1: 시뮬레이터에서 실행** — 실행 중인 `flutter run`에서 `R`(핫 리스타트) 후 러닝 선택 → 칩 5개, 스톱워치, 일시정지 동작을 `mcp__Claude_Code_iOS_Simulator__control`로 확인하고 결과를 `verification.md`에 기록한다.

- [ ] **Step 2: 박자 간격 측정** — 170 선택 후 시뮬레이터에서 소리 간격이 일정한지 확인하고(디버그 로그 `os_log`의 `beat` 타임스탬프 또는 녹음), 결과와 한계(시뮬레이터 오디오로는 소리 틈을 판정하기 어려움)를 기록한다. 실기기 항목(5개 케이던스, 잠금 10분)은 "미검증"으로 남긴다.

- [ ] **Step 3: README 갱신** — 러닝이 한 발 기준 박자이며 횟수 대신 스톱워치를 보여 준다는 점, 케이던스 5개, 호흡·안내 음성이 없다는 점을 한국어로 짧게 적는다.

- [ ] **Step 4: Run** `fvm flutter analyze && fvm flutter test` → 통과.

- [ ] **Step 5: Commit** — `git add README.md .agents/tasks/running-cadence && git commit -m "docs: running cadence verification and README"`
