# Design — 세션 화면 단계별 UX 개선 (준비 재개 / 수축·이완 재개 / 0.5초 단위 / 진행 배경 애니메이션)

> Requirements: `.agents/tasks/requirements.md`
> Review status: **리뷰 3차 반영본(revision)**. 2차 리뷰(`design-review.json`, CHANGES_REQUESTED, HIGH 2 / MEDIUM 4 / NIT 4)의 10개 finding을 처리한 뒤, 3차 리뷰(`design-review.json`, CHANGES_REQUESTED, HIGH 0 / MEDIUM 2 / NIT 3)의 5개 finding을 모두 해소했다. 각 finding 대응은 문서 말미 "리뷰 대응(Review Responses)" 절에 정리했고, 본문 해당 위치에도 `[R#]` 표식으로 반영 지점을 표기했다(3차 신규 표식: `[R11]`).

## Overview

Rep Breath는 Flutter UI + iOS(`AppDelegate.swift`의 `RepAudio`) / Android(`WorkoutService.kt`의 `RepAudio` object) 네이티브 오디오 엔진으로 구성된다. 세션의 "진짜 타이머"는 네이티브가 미리 렌더된 WAV(각 단계=`seconds * 44100` 샘플의 정확한 길이)를 재생하고 완료 콜백으로 다음 단계를 진행하는 구조다. Flutter는 네이티브가 `EventChannel`로 올려주는 `WorkoutState`(status/phase/count/remaining)를 **거울처럼 표시**할 뿐 타이밍을 소유하지 않는다. 이 설계는 이 구조를 유지하면서 네 가지를 바꾼다:

1. 준비 단계 일시정지를 "운동 멈춤" 화면 대신 준비 화면에서 표현(Dart 전용 변경 — 네이티브는 이미 준비 재개를 지원).
2. 수축·이완 재개 시 3초 준비 카운트다운을 **추가**(iOS/Android 네이티브 `resume()` 분기 변경). `[R7]` 현재 코드(저장소 초기 커밋 0dd2acd가 확립한 baseline)는 수축·이완 재개 시 카운트다운이 없다. 이 설계는 "제거된 것을 되돌리는" 것이 아니라 **baseline 동작에 `prepare(3)`을 삽입**하는 것이다.
3. 수축·이완만 0.5초 단위 — 네이티브 저장/채널/오디오가 정수 초 전용이므로 **반초(half-second) 정수 인코딩**으로 end-to-end 확장 + 오디오 에셋 재생성.
4. 수축·이완 진행 배경 fill 애니메이션 — `rep_theme.dart`에 색 상수 추가, 세션 화면에 `_PhaseLayout` 뒤 레이어 추가, 단계 길이를 네이티브가 실어주는 값으로 구동.

기술 스택은 고정이다: **Flutter(Dart, Material 3) + Swift(AVFoundation/AVAudioPlayer) + Kotlin(MediaPlayer/foreground service) + Python 렌더러(ffmpeg)**. 새 패키지·플러그인·상태관리 라이브러리는 도입하지 않는다(NFR-4).

핵심 설계 원칙: **네이티브가 단일 진실원(single source of truth)**. 단계 전환, 남은 초, 회차(count), 그리고 (신규) **현재 단계의 총 길이**를 네이티브가 `emit()`으로 올리고, Dart는 그 값으로만 UI(숫자/라벨/애니메이션)를 그린다. 이렇게 하면 iOS/Android 패리티(NFR-1)가 "같은 이벤트 payload를 올린다"로 환원된다.

### 키 스페이스 규약 (Task 3 선행 정의 — 모든 네이티브 변경이 의존) `[R1][R2]`

0.5초 마이그레이션에서 **세 개의 키 스페이스**가 등장한다. 혼동이 전체 설계의 주된 블로커였으므로 먼저 못 박는다:

| 키 스페이스 | 사용처 | 키 이름 | 값 단위 |
|---|---|---|---|
| **Wire(채널)** | Dart `toMap()`/`fromMap`, `start` intent extra, `loadSettings` 반환 dict | `contraction`, `release` | **반초 정수**(seconds×2) |
| **Storage(영속)** | iOS `UserDefaults`, Android `SharedPreferences` | `contractionHalf`, `releaseHalf` | **반초 정수** |
| **Preparation** | 세 곳 모두 | `preparation` | **초 정수**(불변, 0..30) |

규칙:
- **Wire key는 영구히 `contraction`/`release`**(Dart `fromMap`이 읽는 키). 값만 반초 정수.
- **Storage key는 `...Half`**. 구 사용자의 `contraction`/`release`(초 정수) 값을 반초로 오역하지 않기 위한 이름 분리(마이그레이션 가드). 구 키가 있고 신 키가 없으면 → 신 키 기본값으로 시작(자동 승격은 범위 밖, D-2).
- 네이티브는 **wire→storage 변환**을 입력 경로에서, **storage→wire 변환**을 `loadSettings()` 반환 경로에서 명시적으로 수행한다. 단일 `validated()`가 두 역할을 겸하지 않는다(이것이 HIGH finding 1의 핵심).
- **Dart `fromMap`의 안전성(`[R11]`):** Dart `fromMap`은 wire 키(`contraction`/`release`)를 **반초로 재해석**한다. 이는 **wire 맵의 유일한 생산자가 `toMap()`(항상 반초) 또는 네이티브 `loadSettings()` 반환(항상 반초)**뿐이기 때문에 안전하다. 레거시 정수-초 wire 맵(예: 마이그레이션 이전 캐시된 `contraction:3`=3초)은 **Dart `fromMap`에 절대 도달하지 않는다** — 영속성은 전적으로 네이티브가 `...Half` storage 키로 소유하며, Dart는 설정을 디스크에서 직접 읽지 않고 네이티브가 반초로 돌려준 값만 소비한다. 따라서 wire 키 재해석으로 인한 무음 반감(silent halving)은 발생할 수 없다.

---

## Task 1 — 준비 단계 일시정지는 준비 화면에서 (Dart 전용)

### 조사 결과

네이티브는 이미 준비 재개를 올바르게 처리한다. iOS `pause()`는 `pausedInPreparation = currentPhase == "preparation" && remaining > 0`, `pausedRemaining = remaining`을 저장하고, `resume()`은 `if pausedInPreparation { prepare(pausedRemaining) }`로 남은 초부터 잇는다. Android도 동일(`beginWhenVoiceReady(if (pausedInPreparation) pausedRemaining else 0)`). 즉 **"9초부터 재개"는 네이티브 코드 경로상 이미 보장**된다(FR-1.3, AC-1.2). Task 1의 미해결 부분은 **Dart UI가 준비 중 일시정지를 "운동 멈춤" 레이아웃으로 그린다**는 점뿐이다.

일시정지 시 네이티브가 올리는 상태: `status = "paused"`, `phase`(=`currentPhase`)는 `"preparation"`(준비 중이었다면), `remaining`은 보존된 남은 초(>0). 수축·이완 중 일시정지면 `phase`는 `"contraction"`/`"release"`, `remaining`은 0. **따라서 Dart는 `status==paused && phase=="preparation"`으로 준비-일시정지를 완벽히 구별할 수 있다.** 추가 네이티브 변경 불필요.

### 변경 (session_screen.dart)

`RepSessionScreen`에 "준비 맥락" 판별자를 추가한다:

```dart
bool get _paused => state.status == WorkoutStatus.paused;
bool get _preparing => state.status == WorkoutStatus.preparing;
bool get _release => state.phase == 'release';
// 준비 중 일시정지 포함: 준비 화면 표현을 유지해야 하는 모든 경우
bool get _inPreparationContext =>
    _preparing || (_paused && state.phase == 'preparation');
```

`_assetState`(글로우 이미지 선택)를 `_inPreparationContext`가 `_paused`를 **선점**하도록 재정렬한다:

```dart
String get _assetState => _inPreparationContext
    ? 'preparation'
    : _paused
    ? 'paused'
    : _release
    ? 'release'
    : 'contraction';
```

#### glow 크기·위치의 명시적 결정 `[R6]`

`glowWidth`/`glowHeight`는 `switch (_assetState)`로 결정되므로, **준비-일시정지의 `_assetState`가 `'paused'`→`'preparation'`으로 바뀌면 glow 크기도 바뀐다.** 이는 의도된 동작이며 명시한다:

- **준비-일시정지:** `_assetState == 'preparation'` → glow 에셋 `preparation_glow.png`, 크기 **388×388**, 세로 위치 **0.489**. 즉 **진행 중인 준비 카운트다운과 완전히 동일한 glow**(맥락 연속성). 이것이 Task 1의 UX 목표.
- **수축·이완 일시정지:** `_assetState == 'paused'`(불변) → glow 크기 **404**(height), 세로 위치 **0.489**. 종전 그대로(FR-2.1/AC-2.1 불변).

세로 위치 식은 `_preparing`을 `_inPreparationContext`로 **치환**한다(수축·이완 일시정지는 어차피 `_paused`로 0.489를 쓰고 있었으므로 값 자체는 두 경우 모두 변동 없음). 최종 라인(verbatim):

```dart
top:
    constraints.maxHeight *
        (_inPreparationContext || _paused ? 0.489 : 0.474) -
    glowHeight * scale / 2,
```

> 검증 메모: `_inPreparationContext || _paused`는 기존 `_paused || _preparing`과 결과가 동일하다. (a) 준비 중(`_preparing`)=true→0.489, (b) 준비-일시정지(`_paused && prep`)=true→0.489, (c) 수축·이완 일시정지(`_paused`)=true→0.489, (d) 수축·이완 진행=false→0.474. 즉 **위치는 어느 경우도 바뀌지 않고**, `_assetState` 변경에 따른 **크기만** 준비-일시정지에서 388로 바뀐다 — 이것이 의도.

#### `_phaseView` 분기

`_phaseView`의 준비 분기 조건 `if (_preparing)` → `if (_inPreparationContext)`. 준비-일시정지도 준비 레이아웃을 쓰되, 일시정지임을 알 수 있도록 보조 문구/시맨틱을 분기한다:

```dart
Widget _phaseView(double width) {
  if (_inPreparationContext) {
    final pausedPrep = _paused; // 준비 맥락에서 paused면 준비-일시정지
    return _PhaseLayout(
      width: width,
      dotAsset: null,
      label: '준비',                       // '준비 카운트다운' 라벨 없음(사용자 요청 취지)
      labelColor: RepTheme.accent,
      value: state.remaining > 0 ? '${state.remaining}' : '…',
      semanticsLabel: pausedPrep
          ? '준비 일시정지, 남은 ${state.remaining}초'
          : '준비 ${state.remaining}초',
      unit: '초',
      helper: pausedPrep ? '일시정지 · 재개하면 이어서 시작해요' : '초 후 시작',
    );
  }
  return _PhaseLayout(
    width: width,
    dotAsset: 'assets/design/${_assetState}_dot.png',
    label: _paused
        ? '운동 멈춤'
        : _release
        ? '이완 · 들이쉬기'
        : '수축 · 내쉬기',
    labelColor: RepTheme.foreground,
    value: '${state.count}',
    semanticsLabel: '안내 횟수 ${state.count}회',
    unit: '회',
    helper: _paused
        ? '호흡을 고르고 준비하세요'
        : _release
        ? '숨을 들이쉬며 힘을 풀어요'
        : '천천히 힘을 주세요',
  );
}
```

> 주의: 두 번째(일반) `_PhaseLayout`의 `_paused` 분기는 이제 **수축·이완 일시정지에만** 도달한다(준비-일시정지는 첫 분기가 선점). 따라서 `'운동 멈춤'` 라벨은 수축·이완 일시정지에서만 보인다 — FR-1.1/FR-2.1 양립.

하단 일시정지/재개 버튼 Row는 그대로 동작한다(별도 화면 전환 없음 → FR-1.1/1.2). `main.dart`의 `_workoutView`/`onPauseOrResume`는 `status`만 보고 pause/resume을 호출하므로 변경 불필요(검증됨).

### 엣지 케이스

- 준비 남은 초가 1에서 일시정지 → 재개 시 네이티브가 `prepare(1)` → `remaining=1` 틱 재생 후 본 운동. Dart는 "1초" 준비 표시 후 수축·이완으로 전환. 정상.
- 준비 0초 설정(`preparation=0`)은 애초에 카운트다운이 없어(`hasCountdown=false`) 곧장 `starting`/`running`. 이 경우 일시정지는 수축·이완 단계에서 발생하므로 Task 2 규칙을 탄다. `_inPreparationContext`가 false → 운동 멈춤 화면. 정상.
- "starting" 무음 갭 중 일시정지: 네이티브 `pausedInPreparation`은 `currentPhase == "preparation"` 조건 때문에 `starting`에서는 false → 수축·이완 재개 경로(Task 2)로 처리. Dart에서도 `phase=="starting"`은 준비 맥락이 아니므로 운동 멈춤 화면. iOS/Android 동일.

### 검증

- 위젯 테스트(app_test.dart 신규 케이스): `status=preparing, remaining=10` → `status=paused, phase='preparation', remaining=9`를 주입하고 `find.text('운동 멈춤')`이 **없어야** 하고 `find.text('준비')`·`find.text('9')`가 있어야 하며 `재개` 버튼 존재. FakeWorkout이 네이티브 없이 상태를 직접 주입하므로 단위 검증 가능(AC-1.1/1.3).
- "9초부터 재개"의 실제 타이밍(AC-1.2)은 네이티브 영역 → 코드 경로 검증 + 시뮬레이터 육안(NFR-6). 한계로 기록.

---

## Task 2 — 수축·이완 재개 시 3초 준비 카운트다운 삽입 (iOS + Android 네이티브)

### 조사 결과 / 변경 대상 `[R7]`

현재(baseline) `resume()`은 준비 재개가 아니면 **카운트다운 없이 곧장 본 운동**을 재생한다:

- iOS: `if pausedInPreparation { prepare(pausedRemaining) } else { status = "running"; playPhase() }`
- Android: `beginWhenVoiceReady(if (pausedInPreparation) pausedRemaining else 0)` — `else 0`이면 `prepare(0)` → `hasCountdown=false` → 곧장 `playPhase()`.

(참고: `git show 0dd2acd`는 저장소 **초기 커밋**으로, 이 no-countdown 동작은 처음부터의 baseline이다. "제거된 것의 복원"이 아니라 **새 분기 삽입**이다.)

Task 2는 이 `else` 분기를 **"3초 준비 후 같은 회차 재개"**로 바꾼다. 준비 재개(`pausedInPreparation==true`) 분기는 **그대로 둔다**(Task 1이 의존).

### iOS 변경 (AppDelegate.swift, `RepAudio.resume()`)

```swift
func resume() throws {
  guard status == "paused" else { return }
  try activate()
  if pausedInPreparation {
    prepare(pausedRemaining)            // Task 1: 남은 초부터 준비 재개
  } else {
    prepare(3)                          // Task 2: 고정 3초 준비 후 같은 회차 수축·이완
  }
}
```

`prepare(3)`은 기존 준비 카운트다운 경로를 재사용: `hasCountdown=true`, `remaining=3`, `currentPhase="preparation"`, `status="preparing"`, 틱 3→2→1 → 무음 `start_gap` → `status="running"` → `playPhase()`. `playPhase()`는 pause에서 0으로 리셋된 `phase`와 `cycleCounted`를 기준으로 **같은 회차**를 재생.

> `prepare()`가 `phaseSeconds` 인스턴스 변수를 **0.0으로 리셋**한다는 점이 Task 4(fill 제외)와 맞물린다 — Task 4의 `[R3]` 참조.

### Android 변경 (WorkoutService.kt, `RepAudio.resume()`)

```kotlin
fun resume() {
    if (status != "paused") return
    generation++
    beginWhenVoiceReady(if (pausedInPreparation) pausedRemaining else 3)
}
```

`else 0` → `else 3`. `beginWhenVoiceReady(3)` → `prepare(3)` → `hasCountdown=true` → iOS와 1:1 대응(NFR-1/AC-2.5).

### 불변식: `cycleCounted`의 소유 레이어 (검증됨)

- `pause()` 시 `phase = 0`으로 리셋(그 회차의 첫 단계로). `cycleCounted`는 pause에서 **건드리지 않는다**(현 코드 그대로).
- 수축 중 일시정지였다면 `cycleCounted==true` 유지 → 재개 수축 시 재증가 안 함. ✅
- 이완 중(수축 먼저 설정) 일시정지였다면 `cycleCounted==true`(그 회차 수축에서 이미 증가). `phase=0`으로 수축부터 다시 재생되지만 재증가 안 함. ✅
- 3초 카운트다운은 `prepare()`/`tick()` 경로라 `totalCount`를 건드리지 않으므로 회차 불변식(FR-2.3/AC-2.4) 유지.

**명시적 결정 D-1:** 수축·이완 재개는 **회차 보존 + 그 회차 첫 단계부터 재생**(멈춘 하위 단계부터가 아님). 요구는 "같은 회차"를 명시하나 "정확히 멈춘 하위 단계부터"는 요구하지 않는다. US-2의 "호흡을 고른 뒤 이어가기" 취지에 부합. (대안: `phase` 보존 시 수축을 건너뛰어 리듬이 깨짐 → 기각.)

### 엣지 케이스

- 준비시간 설정이 0/1/2/5/10이어도 재개 카운트다운은 **항상 3초**(FR-2.4/AC-2.3). `prepare(3)`은 설정값을 참조하지 않음.
- 재개 3초 카운트다운 중 다시 일시정지: 그 시점 `currentPhase=="preparation" && remaining>0` → `pausedInPreparation=true` → 다음 재개는 남은 카운트부터(Task 1 경로). 일관된 동작. 허용.
- preview 모드는 pause/resume 대상이 아님. 영향 없음.

### 검증

- 위젯 테스트로는 "3초가 실제로 흐른 뒤 수축 재개" 타이밍 검증 불가(네이티브). FakeWorkout 레벨에서는 resume 후 네이티브가 `preparing`을 올린다는 전제만 확인 가능(현 app_test의 resume mock이 이미 `preparing`을 올림). **코드 경로 리뷰 + 시뮬레이터/기기 육안**으로 보증(NFR-6, AC-2.2).

---

## Task 3 — 수축·이완만 0.5초 단위 (end-to-end, iOS + Android + 렌더러 + Dart)

### 네이티브 타이머/오디오 정밀도 조사 (AC-3.1)

1. **단계 길이 = WAV 파일 길이.** 네이티브는 정수 초를 읽어 `"contraction_\(seconds)"` 파일명을 조회·재생. 타이머는 `AVAudioPlayer`/`MediaPlayer` 재생 완료 콜백. 즉 네이티브 타이머 자체가 소수를 못 쓰는 게 아니라 **"해당 길이의 WAV가 존재해야"** 한다.
2. **저장/채널 타입이 정수 전용.** Dart `toMap()` int, iOS `UserDefaults` `Int`, Android `putInt`/`getInt`. clamp도 정수(`1..5`,`1..8`). → 타입 확장 필수.
3. **렌더러는 소수 초로도 동작.** `phase()`의 `result=[0.0]*(seconds*RATE)`에서 0.5배수는 `seconds*44100`이 항상 정수. 정수 전용 제약은 (a)샘플 수 정수, (b)루프 `range(1,6)`/`range(1,9)`, (c)파일명 규칙뿐. `range(float)`은 에러이므로 정수화 필요.
4. **ffmpeg 존재 확인:** `/opt/homebrew/bin/ffmpeg`.

**결론(AC-3.1):** 0.5초는 **기술적으로 가능하며 실제 적용**한다. (a)채널/저장을 **반초 정수(실제초×2)**로 인코딩, (b)수축·이완 WAV를 0.5초 해상도로 재생성, (c)파일명/조회 규칙을 반초 정수로 변경. **불가능한 부분 없음(FR-3.7).** 유일한 품질 주의점: 짧은 길이(1.0/1.5초)에서 `atempo` 압축 아티팩트 가능성 → 재생성 후 청음 확인·필요 시 보고(에셋 소스 교체는 Out of Scope, 재렌더만 범위 내).

### 인코딩 선택: "반초 정수(halfSeconds = seconds × 2)"

(A) double 초 — 로캘/포맷 불일치 위험, clamp 전면 교체. (B) 밀리초 — 과잉. (C) **반초 정수** — 선택. 0.5 해상도를 무손실 정수로 표현, 기존 정수 인프라 최소 변경으로 재사용, `Int` 유지 가능. 예: 1.0초=2, 1.5초=3, 5.0초=10.

`preparation`은 초 정수 그대로(AC-C.2). `contractionFirst` 불변.

### 값 모델 (Dart, workout.dart)

```dart
@immutable
class WorkoutSettings {
  const WorkoutSettings({
    this.preparation = 5,       // 초(정수) 유지
    this.contractionHalf = 2,   // 반초 = 1.0초 (기본)
    this.releaseHalf = 6,       // 반초 = 3.0초 (기본)
    this.contractionFirst = true,
  });

  final int preparation;
  final int contractionHalf;    // 수축: 실제초 × 2
  final int releaseHalf;        // 이완: 실제초 × 2
  final bool contractionFirst;

  // 실제 초(double) 뷰 — UI/표시 전용
  double get contractionSeconds => contractionHalf / 2;
  double get releaseSeconds => releaseHalf / 2;

  // 반초 clamp 경계 (A-3: 정수 경계 유지, 사이에 .5 허용)
  static const contractionHalfMin = 2;  // 1.0초
  static const contractionHalfMax = 10; // 5.0초
  static const releaseHalfMin = 2;      // 1.0초
  static const releaseHalfMax = 16;     // 8.0초

  factory WorkoutSettings.fromMap(Map<Object?, Object?> values) {
    int readHalf(String key, int fallback, int min, int max) {
      final raw = (values[key] as num?)?.round() ?? fallback;
      return raw.clamp(min, max);
    }
    return WorkoutSettings(
      preparation: (((values['preparation'] as num?)?.toInt() ?? 5)).clamp(0, 30),
      contractionHalf: readHalf('contraction', 2, contractionHalfMin, contractionHalfMax),
      releaseHalf: readHalf('release', 6, releaseHalfMin, releaseHalfMax),
      contractionFirst: values['contractionFirst'] as bool? ?? true,
    );
  }

  Map<String, Object> toMap() => {
    'preparation': preparation,
    'contraction': contractionHalf, // wire key 유지, 값=반초 정수
    'release': releaseHalf,
    'contractionFirst': contractionFirst,
  };

  // 필드 rename에 맞춘 전체 시그니처 [R8]
  WorkoutSettings copyWith({
    int? preparation,
    int? contractionHalf,
    int? releaseHalf,
    bool? contractionFirst,
  }) => WorkoutSettings(
    preparation: preparation ?? this.preparation,
    contractionHalf: contractionHalf ?? this.contractionHalf,
    releaseHalf: releaseHalf ?? this.releaseHalf,
    contractionFirst: contractionFirst ?? this.contractionFirst,
  );
}
```

> `copyWith`의 필드명 변경은 `settings_screen.dart`의 모든 호출부(`copyWith(contraction: v)` 등)를 깨뜨리므로 아래 설정 화면 변경과 함께 전파한다(`[R8]`).

**입력 검증 규칙(FR-3.4/AC-3.5):** 모든 경계에서 `round()` 후 `[min,max]` clamp. 비-0.5 배수(실수로 들어온 double 0.25초 등)는 `round()`가 가장 가까운 반초로 보정. iOS/Android/Dart 동일 경계. 실패(범위 밖)는 clamp 흡수 — throw 없음(UI 스테퍼가 이미 경계를 강제, 방어적 보정이면 충분).

### 설정 화면 (settings_screen.dart)

`_TimeSetting`을 **정수 틱(초 또는 반초) + 포매터 주입**으로 일반화한다(별도 위젯 분기보다 재사용성↑, tabular 유지 용이):

```dart
class _TimeSetting extends StatelessWidget {
  const _TimeSetting({
    required this.label,
    required this.hint,
    required this.value,      // 내부는 항상 정수 틱
    required this.min,
    required this.max,
    required this.enabled,
    required this.format,     // 틱 → "1 초" / "1.5 초"
    required this.onChange,
  });
  final String label;
  final String hint;
  final int value;
  final int min;
  final int max;
  final bool enabled;
  final String Function(int tick) format;
  final ValueChanged<int> onChange;
  // ... ± 버튼은 틱 ±1, enable 조건 value>min / value<max 그대로.
  //    표시 Text는 '$value 초' → format(value) 로 교체.
}
```

호출부:

```dart
_TimeSetting(
  label: '준비시간', hint: '운동 시작 전',
  value: settings.preparation, min: 0, max: 30, enabled: !busy,
  format: (t) => '$t 초',                                   // 1초 단위 유지(AC-C.2)
  onChange: (t) => onChange(settings.copyWith(preparation: t)),
),
_TimeSetting(
  label: '수축시간', hint: '힘을 주는 구간',
  value: settings.contractionHalf, min: 2, max: 10, enabled: !busy,
  format: _formatHalf,                                      // 틱=반초 → 0.5초 증감
  onChange: (t) => onChange(settings.copyWith(contractionHalf: t)),
),
_TimeSetting(
  label: '이완시간', hint: '힘을 푸는 구간',
  value: settings.releaseHalf, min: 2, max: 16, enabled: !busy,
  format: _formatHalf,
  onChange: (t) => onChange(settings.copyWith(releaseHalf: t)),
),
```

표시 포매터(FR-3.2/AC-3.3) — 파일 상단 또는 공용 유틸:

```dart
String _formatHalf(int halfTicks) {
  final seconds = halfTicks / 2;             // 정수 또는 x.5
  final text = seconds == seconds.roundToDouble()
      ? seconds.toStringAsFixed(0)           // "1" (불필요한 .0 제거)
      : seconds.toStringAsFixed(1);          // "1.5"
  return '$text 초';
}
```

tabular/FittedBox 레이아웃 불변(NFR-2). 시작 순서 토글 불변(AC-C.1).

### 세션 화면 숫자 포맷 (session_screen.dart) — FR-3.6/AC-3.6 `[R9]`

조사(A-5, 소스 검증됨): 세션 화면의 **큰 숫자**는 수축·이완에서 `value: '${state.count}'`(회차, `unit: '회'`, 항상 정수)를, 준비에서는 `state.remaining`(정수 초, 별도로 `0..30` clamp)을 보여준다. `session_screen.dart`를 직접 확인한 결과 **수축·이완 단계에서 화면에 렌더되는 "초" 값은 존재하지 않는다** — 큰 숫자는 "회차"이고, 유일한 "초" 숫자는 준비의 `remaining`이다.

**결정 D-4 (decided):** AC-3.6의 "세션 화면 숫자가 수축·이완에서 소수를 자연스럽게 표시" 조항은 **공허하게(vacuously) 충족된다.** 근거: 수축·이완의 세션 큰 숫자는 회차(`state.count`, 정수, 단위 '회' — `session_screen.dart`에서 검증)이고, 수축·이완 중 렌더되는 초 값이 없으므로 `.5`를 포매팅할 경로 자체가 존재하지 않는다. AC-3.6의 "tabular 숫자 포맷 유지" 조항은 기존 `fontFeatures: [FontFeature.tabularFigures()]`를 **그대로 두어** 충족한다. 따라서 **세션 화면 숫자 포맷 코드는 변경하지 않는다**(승인 대기 항목 아님). 0.5초 해상도는 설정 화면 표시(`_formatHalf`)와 Task 4 애니메이션 duration에만 영향을 준다.

> 예외(사용자 확인이 필요한 유일한 경우): 만약 사용자가 수축·이완 **세션 화면에 "초" 읽기(예: 현재 단계 남은 초)를 새로 추가**하기를 원한다면 이는 AC-3.6의 범위 밖 신규 요구이며, 그때만 질문으로 올린다. 현재 요구/코드 기준으로는 추가 UI가 없으므로 D-4는 코드 무변경으로 종결된다.

### 네이티브 저장/파싱/파일명 — iOS (AppDelegate.swift) `[R1]`

**단일 `validated()`를 두 함수로 분리**한다(HIGH finding 1). 저장은 `...Half` 키, 반환은 wire 키(값=반초).

```swift
// Storage dict(UserDefaults): 반초 키. wire 키로 들어온 값을 ...Half로 매핑하며 clamp.
private func validatedForStorage(_ values: [String: Any]) -> [String: Any] {
  func read(_ key: String, _ fallback: Int, _ lower: Int, _ upper: Int) -> Int {
    min(upper, max(lower, (values[key] as? NSNumber)?.intValue ?? fallback))
  }
  return ["preparation": read("preparation", 5, 0, 30),          // preparation 불변 [R10]
    "contractionHalf": read("contraction", 2, 2, 10),            // wire in → storage out
    "releaseHalf":     read("release", 6, 2, 16),
    "contractionFirst": values["contractionFirst"] as? Bool ?? true]
}

// Channel-return dict: wire 키, 값=반초. Dart fromMap('contraction')이 읽는 키로 되돌림.
func loadSettings() -> [String: Any] {
  let s = validatedForStorage(UserDefaults.standard.dictionary(forKey: "workoutSettings") ?? [:])
  return ["preparation": s["preparation"]!,
    "contraction": s["contractionHalf"]!,
    "release":     s["releaseHalf"]!,
    "contractionFirst": s["contractionFirst"]!]
}

func saveSettings(_ values: [String: Any]) {
  UserDefaults.standard.set(validatedForStorage(values), forKey: "workoutSettings")
}
```

`start()`는 `settings = validatedForStorage(values)`로 바꿔 `playPhase()`가 `settings["contractionHalf"]`를 읽게 한다:

```swift
func start(_ values: [String: Any]) throws {
  stopAudio()
  settings = validatedForStorage(values)   // was: validated(values)
  // ... 나머지 동일 ...
  prepare(preview ? 0 : settings["preparation"] as! Int)
}
```

`playPhase()` 파일명:

```swift
let half = settings[contraction ? "contractionHalf" : "releaseHalf"] as! Int
emit()
playAsset(name: "\(contraction ? "contraction" : "release")_\(half)")   // 반초 파일명
```

### 네이티브 저장/파싱/파일명 — Android (WorkoutService.kt) `[R2]`

iOS와 1:1. 핵심은 **단일 base map 규약**이다(MEDIUM finding 2): `start()`는 **내부 전용 `storedSettings()`(항상 `...Half` 키)를 base로 쓰고**, intent extra로 들어온 **wire 키를 `...Half` 키로 remap**해 덮어쓴다. 이렇게 하면 `settings`에 담기는 키가 전부 `...Half`가 되어 `playPhase()`의 조회 키와 일치한다(crash/오역 방지).

먼저 Android에 **내부 전용 `storedSettings()`**(항상 `...Half` 키, `MutableMap` 반환)를 두고, 채널 반환용 `loadSettings()`는 wire 키로 매핑한다:

```kotlin
// 내부 소비용: SharedPreferences → ...Half 키(반초). start()/playPhase()가 사용.
private fun storedSettings(): MutableMap<String, Any> {
    val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    return mutableMapOf(
        "preparation" to prefs.getInt("preparation", 5).coerceIn(0, 30),   // 불변 [R10]
        "contractionHalf" to prefs.getInt("contractionHalf", 2).coerceIn(2, 10),
        "releaseHalf" to prefs.getInt("releaseHalf", 6).coerceIn(2, 16),
        "contractionFirst" to prefs.getBoolean("contractionFirst", true))
}

// 채널 반환용: wire 키(contraction/release), 값=반초. Dart fromMap이 읽음.
fun loadSettings(): Map<String, Any> {
    val s = storedSettings()
    return mapOf("preparation" to s["preparation"]!!,
        "contraction" to s["contractionHalf"]!!,
        "release" to s["releaseHalf"]!!,
        "contractionFirst" to s["contractionFirst"]!!)
}

fun saveSettings(values: Map<*, *>) {
    val edit = context.getSharedPreferences("settings", Context.MODE_PRIVATE).edit()
    edit.putInt("preparation", ((values["preparation"] as? Number)?.toInt() ?: 5).coerceIn(0, 30))
    edit.putInt("contractionHalf", ((values["contraction"] as? Number)?.toInt() ?: 2).coerceIn(2, 10))
    edit.putInt("releaseHalf", ((values["release"] as? Number)?.toInt() ?: 6).coerceIn(2, 16))
    edit.putBoolean("contractionFirst", values["contractionFirst"] as? Boolean ?: true)
    check(edit.commit()) { "Could not save settings" }
}
```

그리고 **단 하나의 권위 있는 `start()`**(base=`storedSettings()`, wire→`...Half` remap 루프를 verbatim):

```kotlin
fun start(intent: Intent) {
    stopAudio()
    generation++
    val values = storedSettings()   // ...Half 키(반초). MutableMap — 아래에서 덮어씀.
    for (key in listOf("preparation", "contraction", "release")) {
        if (intent.hasExtra(key)) {
            val storeKey = when (key) {
                "contraction" -> "contractionHalf"
                "release" -> "releaseHalf"
                else -> key
            }
            val fallback = (values[storeKey] as? Number)?.toInt() ?: 0
            values[storeKey] = intent.getIntExtra(key, fallback)
        }
    }
    values["contractionFirst"] = intent.getBooleanExtra("contractionFirst", true)
    settings = values
    // ... 나머지 동일 ...
    beginWhenVoiceReady(if (preview) 0 else (settings["preparation"] as Int))
}
```

> `storedSettings()`는 `mutableMapOf(...)`를 반환하므로 `values[storeKey] = ...` 할당이 컴파일된다. `start()` 정의는 이 하나뿐이다 — `loadSettings().toMutableMap()`을 base로 쓰는 변형은 wire/`...Half` 키 불일치 버그를 재도입하므로 **쓰지 않는다**.

`playPhase()`:

```kotlin
val half = settings[if (contraction) "contractionHalf" else "releaseHalf"] as Int
val name = "${if (contraction) "contraction" else "release"}_$half"
```

iOS(`validatedForStorage`+`loadSettings` 분리)와 Android(`storedSettings`+`loadSettings` 분리)가 **구조적으로 1:1 대응**(NFR-1/FR-3.8/AC-3.5). `preparation` clamp(0..30)는 양쪽에서 불변 — 마이그레이션 편집이 preparation 경계를 건드리지 않도록 주의(`[R10]`).

### 파일명 규칙 (반초 정수, 소수 안전) — FR-3.3

- 규칙: `"{phase}_{half}"` where `half = seconds × 2`. 예: 1.0초 수축→`contraction_2.wav`, 1.5초→`contraction_3.wav`, 5.0초→`contraction_10.wav`. 이완 1.0~8.0초→`release_2`…`release_16`.
- 점(`.`)을 파일명에 쓰지 않으므로 번들/asset 조회 안전.
- iOS/Android/렌더러가 동일 파일명.

> **호환성(D-3):** 새 `contraction_2`=1.0초로 **의미가 바뀐다**(구 `contraction_2`=2초). 기존 WAV 15개(`contraction_1..5`, `release_1..8` → 실측 13개 + 중복 명칭)는 재생성으로 **전량 교체·구 파일 삭제**. 의도된 변경.

### 오디오 에셋 재생성 (tool/render_audio.py) — FR-3.5/AC-3.4

```python
def phase(name, half, breath, beat, every_second):
    seconds = half / 2.0
    original = decode(SOURCE / breath)
    ratio = (len(original) / RATE) / seconds
    fitted = normalize(decode(SOURCE / breath, tempo_filter(ratio)), 0.16)
    total = round(seconds * RATE)                  # 0.5배수 → 항상 정수
    result = [0.0] * total
    for i, value in enumerate(fitted[:total]):
        fade = min(1.0, i / (RATE * 0.01), (total - 1 - i) / (RATE * 0.01))
        result[i] = value * max(0, fade)
    rhythm = normalize(decode(SOURCE / beat), 0.65)
    # 매초 비트: 정수 길이는 종전과 동일(0..n-1), 반초 꼬리만 신규. [R4]
    beats = int(math.ceil(seconds)) if every_second else 1
    for second in range(beats):
        offset = second * RATE
        if offset >= total:
            break
        for i, value in enumerate(rhythm[:RATE]):
            if offset + i < total:
                result[offset + i] += value
    assert len(result) == total
    assert all(math.isfinite(value) and abs(value) <= 1 for value in result)
    write(f"{name}_{half}.wav", result)            # 반초 파일명

def main():
    # ... ffmpeg 체크, OUTPUT.mkdir 동일 ...
    for half in range(2, 11):   # 수축 1.0~5.0초, 0.5 단위 → 반초 2..10 (9개)
        phase("contraction", half, "exhale.mp3", "contraction_beat.mp3", not args.phase_start_only)
    for half in range(2, 17):   # 이완 1.0~8.0초 → 반초 2..16 (15개)
        phase("release", half, "inhale.mp3", "release_beat.mp3", not args.phase_start_only)
    # preparation_tick/start, start_gap은 정수초 그대로 (준비=1초 단위, AC-C.2)
    # ... preparation/start_gap 블록 변경 없음 ...
```

#### 정수-초 큐 무회귀 검증(렌더러 validation) `[R4]`

MEDIUM finding 4: 리라이트가 **정수 길이 큐를 지각적으로 동일하게** 남겨야 한다. 등가성을 주장만 하지 말고 **회귀 체크를 명시**한다. 구현 시 다음을 수행·기록한다:

1. **샘플 수 등가:** 모든 정수 초 n에 대해 새 `{name}_{2n}.wav`의 샘플 수 == `round(n * RATE)` == 구 `{name}_{n}.wav`의 `n*RATE`. (예: 구 `contraction_3`(3초)=132300 샘플 == 새 `contraction_6`(3.0초)=`round(3.0*44100)`=132300.) 수학적으로 정확히 일치.
2. **비트 배치 등가:** 정수 초에서 `ceil(seconds)==seconds==n` → `range(n)` → 비트가 0,1,…,n-1초에 배치. 이는 **구 렌더러 `range(seconds)`와 동일 배치**. `offset >= total` break는 정수에서 `offset=(n-1)*RATE < n*RATE=total`이므로 절대 발동하지 않아 구 동작과 동일. 즉 **정수 큐의 비트는 역사적 0..n-1 배치 유지**, 반초 꼬리(1.5초의 0.5초 잔여)에만 새 리듬이 생긴다.
3. **구현 수용 단계:** 재생성 후 (a) 최소 한 정수 길이(예 `contraction_6`=3.0초)를 구 `contraction_3`과 **전체 샘플 바이트 해시(또는 샘플별 max-abs diff == 0)**로 비교해 정수 큐가 **비트 동일(bit-identical)**함을 기계적으로 증명한다. 새 인너 가드 `if offset + i < total`은 정수 길이에서 항상 참이라 출력이 바뀌지 않아야 하므로, 피크 스팟 비교가 아니라 **전체 샘플 체크섬 동일성**을 수용 기준으로 요구한다(가드가 매 샘플 누적 경로를 지나므로 체크섬이 더 강한 증명). 비트 오프셋(0/1/2초 지점 피크) 스팟 비교는 보조 확인으로만 둔다. (b) 짧은 반초(1.0/1.5초) 샘플을 청음해 `atempo` 아티팩트를 확인한다. 아티팩트가 심하면 사용자에게 보고(FR-3.7).

- **비트 배치 결정:** 1.5초 등 소수 길이에서 매초 비트는 `ceil`로 올려 "0초/1초" 2개를 깔고 total 초과분을 clamp(0.5초 꼬리가 호흡 꼬리와 맞물림). (대안 `round`=1비트는 리듬이 성겨 기각.)
- 생성물: 수축 9 + 이완 15 + 준비 2 + gap 1 = **27개 WAV**. `assets/audio/rendered/`는 pubspec **디렉터리 glob**(확인: `pubspec.yaml:21 - assets/audio/rendered/`)이라 새 파일 자동 포함, pubspec 편집 불필요. **구 파일(`contraction_1..5`, `release_1..8`)은 생성되지 않으므로 수동 삭제**(OUTPUT 비우고 재생성) — 구현 단계에서 처리.
- `print()` 문구도 "27 cues"로 갱신.

> **FR-3.7 불가 항목 보고:** **불가능한 부분 없음.** ffmpeg 존재, 0.5배수는 정수 샘플, 저장/채널은 반초 정수로 확장. 유일한 주의점(짧은 길이 `atempo` 아티팩트)은 위 수용 단계에서 청음·보고.

### 검증 — 단위/위젯 테스트 (workout_test.dart) `[R5]`

현재 `workout_test.dart`에는 **`WorkoutSettings` 테스트 2개 + `WorkoutState` 테스트 1개**가 있다(리뷰가 지적한 "6/7/8번째"는 오기 — 아래가 정확한 대상). 정확한 갱신:

**테스트 1 — `'restores saved settings and bounds corrupt numeric values'`** (입력 `contraction:100, release:0`):
```dart
// 기존:
//   expect(settings.contraction, 5);
//   expect(settings.release, 1);
// 변경:
expect(settings.contractionHalf, 10); // 100 → clamp contractionHalfMax(10) = 5.0초
expect(settings.releaseHalf, 2);      // 0  → clamp releaseHalfMin(2)     = 1.0초
expect(settings.preparation, 0);      // -10 → clamp 0 (불변)
expect(settings.contractionFirst, isFalse); // 불변
// 왕복: fromMap(settings.toMap()).toMap() == settings.toMap() 는 그대로 성립.
//   toMap()은 wire 키(contraction=10, release=2)로 내보내고 fromMap이 readHalf로 다시 읽어 10/2 유지.
expect(WorkoutSettings.fromMap(settings.toMap()).toMap(), settings.toMap());
```

**테스트 2 — `'a new installation starts with the agreed breathing rhythm'`**:
```dart
// 변경: 기본 반초값 contractionHalf=2(1.0초), releaseHalf=6(3.0초) → wire로 2/6 방출
expect(settings.toMap(), {
  'preparation': 5,
  'contraction': 2,   // 반초 = 1.0초 (구 1)
  'release': 6,       // 반초 = 3.0초 (구 3)
  'contractionFirst': true,
});
```

**테스트 3 — `'resumed preparation countdown carries the preserved remaining'`**: `WorkoutState`만 다루고 `preparation`/반초와 무관 → **변경 없음**.

**신규(포맷 헬퍼):** `_formatHalf`가 `settings_screen.dart`의 private이면 직접 단위테스트가 어렵다. 포매터 규칙 검증은 **위젯 테스트(설정 화면)**로 대체: 수축 `＋` 탭 시 표시가 "1 초"→"1.5 초"→"2 초"로 바뀌고 불필요한 `.0`이 없음을 확인(FR-3.2/AC-3.2/3.3).

- 재생 길이/음성 일치(AC-3.4)·음질은 네이티브 영역 → 시뮬레이터/기기 청음(NFR-6). 한계 기록.

---

## Task 4 — 수축·이완 진행 배경 fill 애니메이션 (Dart + 테마 + 상태 전파)

### 단계 길이를 세션까지 전파 (전제) + phaseSeconds 리셋 규칙 `[R3]`

fill은 **현재 단계의 총 길이(초)**를 알아야 한다(FR-4.1/4.8). `WorkoutState`에 없으므로 **네이티브가 `emit()` payload에 `phaseSeconds`(double, 초)를 추가**한다.

MEDIUM finding 3: `emit()`은 `prepare/tick/playPhase/pause/stop/fail/onListen` 등 여러 곳에서 호출되므로, `playPhase()`에서만 세팅하면 단계 종료 후 **값이 stale**로 남고 "준비/멈춤에선 0" 불변식(AC-4.3)이 어디에도 구현되지 않는다. 따라서 **전용 인스턴스 변수 + 두 지점 세팅**으로 못 박는다:

- **`playPhase()`**: 재생 직전 `phaseSeconds = half / 2.0`(수축·이완 길이) 세팅 후 `emit()`.
- **`prepare()`**: `emit()` **직전** `phaseSeconds = 0.0`으로 리셋. 준비·재개 3초 카운트다운이 이전 단계 길이를 흘리지 않도록 보장(AC-4.3). 이것이 누락 지점이었다.
- `pause()`/`stop()`/`fail()`은 건드릴 필요 없음(Dart가 `active`를 status로 게이트하므로 수축·이완이 아니면 fill 자체가 비활성). 단 **`prepare()`의 0.0 리셋은 필수** — 재개 3초 준비 중 fill이 꺼져 있어야 한다.

#### iOS (AppDelegate.swift)

인스턴스 변수 추가:
```swift
private var phaseSeconds = 0.0
```
`prepare()`에 한 줄 추가(기존 `emit()` 전):
```swift
private func prepare(_ seconds: Int) {
  hasCountdown = seconds > 0
  isStartingGap = false
  phaseSeconds = 0.0                 // [R3] 준비/재개 카운트다운: fill 꺼짐
  remaining = seconds; currentPhase = "preparation"; status = "preparing"; emit(); tick()
}
```
`playPhase()`에서 길이 세팅(파일명과 같은 `half` 사용):
```swift
let half = settings[contraction ? "contractionHalf" : "releaseHalf"] as! Int
phaseSeconds = Double(half) / 2.0  // [R3]
emit()
playAsset(name: "\(contraction ? "contraction" : "release")_\(half)")
```
`emit()`에 payload 추가:
```swift
var values: [String: Any] = ["status": status, "preview": preview,
  "count": totalCount, "phase": currentPhase, "remaining": remaining,
  "phaseSeconds": phaseSeconds]            // [R3]
```
(`isStartingGap` 무음 갭은 `currentPhase="starting"`이고 `phaseSeconds`는 직전 `prepare()`에서 0.0 상태 — fill 비활성 유지. 갭 종료 후 `playPhase()`가 올바른 길이로 세팅.)

#### Android (WorkoutService.kt)

인스턴스 변수:
```kotlin
private var phaseSeconds = 0.0
```
`prepare()`:
```kotlin
private fun prepare(seconds: Int) {
    hasCountdown = seconds > 0
    remaining = seconds
    currentPhase = "preparation"
    status = "preparing"
    phaseSeconds = 0.0                 // [R3]
    emit()
    tick()
}
```
`playPhase()`:
```kotlin
val half = settings[if (contraction) "contractionHalf" else "releaseHalf"] as Int
phaseSeconds = half / 2.0              // [R3]
emit()
val name = "${if (contraction) "contraction" else "release"}_$half"
```
`emit()`:
```kotlin
events?.success(mapOf("status" to status, "preview" to preview, "message" to error,
    "count" to totalCount, "phase" to currentPhase, "remaining" to remaining,
    "phaseSeconds" to phaseSeconds))   // [R3]
```

#### Dart (workout.dart)

```dart
class WorkoutState {
  const WorkoutState({
    // ... 기존 ...
    this.phaseSeconds = 0,
  });
  // ...
  factory WorkoutState.fromMap(Map<Object?, Object?> map) => WorkoutState(
    // ... 기존 ...
    phaseSeconds: (map['phaseSeconds'] as num?)?.toDouble() ?? 0,
  );
  final double phaseSeconds;
}
```

이렇게 하면 0.5초 값(Task 3)도 그대로 전파되어 duration이 단계 길이와 정확히 일치(AC-4.1/4.4/4.8). **대안 검토:** Dart가 `WorkoutSettings`에서 직접 길이 계산 가능하나, "지금 수축/이완인지 + 그 길이"를 네이티브 타이밍과 어긋나지 않게 맞추려면 네이티브가 올려주는 게 단일 진실원 원칙에 맞다 → 네이티브 전파 채택(D-6).

### 색 상수 (rep_theme.dart) — FR-4.2/4.3/AC-4.2

```dart
abstract final class RepTheme {
  // ... 기존 토큰 ...
  // 수축: 라임 계열(기존 accent 0xFFC7F24B 패밀리)
  static const contractionFill = Color(0xFFC7F24B);
  // 이완: 차분한 teal/blue-green (A-4 확정값)
  static const releaseFill = Color(0xFF3FB5A6);
  // fill 최대 불투명도(바닥=투명 → 상단=이 값까지 그라데이션)
  static const fillMaxOpacity = 0.22;
}
```

- 이완색 `0xFF3FB5A6`: teal/blue-green, 라임과 명확히 구분, 다크(`0xFF0E100F`) 위 중간 명도(A-4 확정, D-5).
- `fillMaxOpacity = 0.22`: 흰 숫자(`0xFFF4F5F2`) 가독성을 해치지 않는 상한. 그라데이션으로 바닥은 거의 투명, 채워지는 경계 쪽만 색이 보인다(FR-4.4).

### 애니메이션 위젯 (session_screen.dart) — FR-4.5/4.6/4.7/AC-4.3/4.4/4.5

세션 화면은 Stateless 유지. fill은 **자체 `StatefulWidget` `_PhaseProgressFill`**로 캡슐화해 `AnimationController`를 소유(세션 화면을 Stateful로 바꾸지 않아 구조/테스트 영향 최소화).

배치: `build`의 `Stack` children **맨 앞(= z-order 최하단)**에 `Positioned.fill`로 삽입 → 글로우·숫자가 그 위에 그려짐(FR-4.7 `_PhaseLayout` 뒤).

```dart
Stack(
  clipBehavior: Clip.hardEdge,
  children: [
    // z 최하단: 진행 fill
    Positioned.fill(
      child: _PhaseProgressFill(
        active: !_paused && !_inPreparationContext &&
                (_assetState == 'contraction' || _assetState == 'release'),
        color: _release ? RepTheme.releaseFill : RepTheme.contractionFill,
        phaseKey: '${state.phase}-${state.count}',
        duration: Duration(
          milliseconds: (state.phaseSeconds * 1000).round().clamp(300, 60000),
        ),
      ),
    ),
    // 기존 glow Positioned(...),
    // 기존 Positioned.fill(SingleChildScrollView(... _phaseView ...)),
  ],
),
```

`_PhaseProgressFill`(StatefulWidget) 동작:

- `AnimationController(vsync, duration)`로 0→1 **linear**(FR-4.1 "선형 또는 ease" 중 linear: 남은 시간을 정직 반영 — D-6).
- `didUpdateWidget`/`initState`에서 **`active && phaseKey 변경`** 시 `controller..duration=...``..reset()``..forward()` → 단계마다 0%부터(AC-4.4/FR-4.6). `phaseKey`에 `count`+`phase`를 넣어 같은 phase 문자열이라도 회차/전환마다 리셋.
- `active==false`(일시정지/준비/준비-일시정지/starting)면 `controller.stop()` + fill 투명(미표시). 재개 후 Task 2의 3초 준비가 끝나고 `contraction`/`release`가 올라오면 `active=true` + 새 `phaseKey`로 0%부터 재시작(FR-4.6). ✅
- 렌더: `AnimatedBuilder` + `Align(alignment: Alignment.bottomCenter)` + `FractionallySizedBox(heightFactor: active ? controller.value : 0)` + `DecoratedBox`(세로 `LinearGradient`: 바닥 `color.withValues(alpha:0)` → 상단 `color.withValues(alpha: RepTheme.fillMaxOpacity)`). 아래→위 차오름(US-4). `IgnorePointer`로 터치 방해 없음.
- `duration` clamp 300ms~60s. **유효 범위(수축·이완 1.0~8.0초 → 1000~8000ms)에서는 clamp가 절대 발동하지 않으므로** duration이 단계 길이와 정확히 일치해 AC-4.1/4.8 정확성이 보존된다. 300ms/60s 경계는 **네이티브가 0/비정상 `phaseSeconds`를 올린 경우에 대한 방어 가드일 뿐**이며, 정상 경로의 0.5초 값(예 1.5초→1500ms)에는 영향을 주지 않는다.

**준비/멈춤 제외(FR-4.5/AC-4.3):** `active` 조건이 `!_paused && !_inPreparationContext && (contraction|release)`이므로 준비·준비-일시정지(`_inPreparationContext`)·운동멈춤(`_paused`)·starting(`_assetState` 미해당) 모두 fill 없음. 네이티브 `phaseSeconds=0.0`(prepare 리셋)과 Dart `active=false`가 **이중 가드**로 AC-4.3을 보장.

### 엣지 케이스

- 아주 짧은 단계(1.0초): duration 1000ms. 전환이 빨라 깜빡일 수 있으나 `phaseKey` 리셋으로 각 단계 0부터 시작 → 논리적으로 정확.
- 백그라운드→포그라운드 복귀: 네이티브는 계속 재생 중, 마지막 `emit`의 `phaseSeconds`로 UI 재구성. 애니메이션이 복귀 시점 **처음부터 다시** 달려 진행도가 실제와 어긋날 수 있음 — **알려진 한계**(네이티브 재생 위치를 ms로 역추적하지 않음). 세션 UX상 비치명적(다음 단계부터 정합). D-6에 기록.
- 0.5초 값과 결합: `phaseSeconds=1.5` → duration 1500ms. 일치(AC-4.1/4.8). ✅

### 검증 `[R5-유관]`

- 위젯 테스트: `phase='contraction', phaseSeconds=2.0` 주입 후 `_PhaseProgressFill`이 active(핵심 위젯 find)하고, `phase='preparation'` 또는 `status=paused` 주입 시 비활성(heightFactor 0/미표시). **유한 duration**이므로 `pumpAndSettle` 가능하나, 안전하게는 `pump(Duration(...))`로 중간 진행 프레임을 확인하고 settle은 완료 확인에만 사용(반복 Listenable 없음 — controller.forward 1회성이라 settle 안전). `pumpAndSettle` 무한 대기 위험 없음.
- 색 상수 2개 + `fillMaxOpacity`가 `rep_theme.dart`에 존재(AC-4.2) 코드 검토.
- 다크 위 가독성(AC-4.5)은 육안 — 시뮬레이터(NFR-6). 한계 기록.

---

## 플랫폼 패리티 요약 (NFR-1)

| 항목 | iOS AppDelegate.swift | Android WorkoutService.kt |
|---|---|---|
| 준비 재개 | `prepare(pausedRemaining)` (유지) | `beginWhenVoiceReady(pausedRemaining)` (유지) |
| 수축·이완 재개 | `else { prepare(3) }` (신규) | `else 3` (신규) |
| storage 함수 | `validatedForStorage()` → `...Half` 키, clamp 2..10 / 2..16 | `storedSettings()` → `...Half` 키, coerceIn 동일 |
| 채널 반환 | `loadSettings()` → wire 키(`contraction`/`release`, 값=반초) | `loadSettings()` → wire 키, 값=반초 |
| extra/시작 매핑 | `start()`가 `validatedForStorage(values)` 사용 | `start()`가 `storedSettings()` base + wire→Half remap 루프 |
| 파일명 | `{phase}_{half}` | 동일 |
| phaseSeconds | `prepare()` 0.0 / `playPhase()` `half/2.0` / `emit()` 포함 | 동일 |
| preparation | 불변(0..30) | 불변(0..30) |

분기 규칙·기본값·범위·반초 해상도·파일명·emit payload가 1:1 대응.

---

## 변경 파일 목록

- `lib/workout.dart` — `WorkoutSettings`(반초 필드 `contractionHalf`/`releaseHalf`, 초 접근자, clamp 상수, 전체 `copyWith`, from/to Map), `WorkoutState.phaseSeconds`.
- `lib/ui/settings_screen.dart` — `_TimeSetting`에 `format` 주입(틱 기반), 수축·이완 반초 스테퍼, `_formatHalf` 헬퍼, `copyWith` 호출부 필드명 변경.
- `lib/ui/session_screen.dart` — `_inPreparationContext`, `_assetState` 재정렬, glow 위치식 치환, 준비-일시정지 표현, `_PhaseProgressFill` 레이어.
- `lib/ui/rep_theme.dart` — `contractionFill`/`releaseFill`/`fillMaxOpacity` 상수.
- `ios/Runner/AppDelegate.swift` — `resume()` `prepare(3)`, `validatedForStorage`/`loadSettings`/`saveSettings` 분리, `start()` base 교체, `playPhase` 파일명+`phaseSeconds`, `prepare()` `phaseSeconds=0.0`, `emit()` payload.
- `android/.../WorkoutService.kt` — `resume()` `else 3`, `storedSettings`/`loadSettings`/`saveSettings` 분리, `start()` base+remap, `playPhase` 반초+`phaseSeconds`, `prepare()` `phaseSeconds=0.0`, `emit()` payload.
- `tool/render_audio.py` — 반초 루프·파일명·비트 배치·정수 큐 무회귀 검증·print 문구.
- `assets/audio/rendered/` — 재생성(수축 9 + 이완 15 + 준비 2 + gap 1 = 27 WAV), 구 정수-초 파일 삭제.
- `test/workout_test.dart` — 테스트 1(clamp 10/2)·테스트 2(기본 2/6) 기대값 수정, 테스트 3 불변.
- `test/app_test.dart` — Task 1(준비-일시정지=준비 화면 유지) + Task 3(스테퍼 "1.5 초" 전환) + Task 4(fill active/inactive) 신규 케이스. 기존 "paused/release=운동 멈춤" 케이스는 phase가 `release`라 `_inPreparationContext=false`로 유지되어 **그대로 통과**.

---

## 테스트 전략 요약 (AC-C.3, NFR-6)

- **단위 테스트 가능:** `WorkoutSettings` 반초 왕복/clamp 경계(2/10/16), 기본 toMap(2/6), `WorkoutState.phaseSeconds` 파싱.
- **위젯 테스트 가능:** 준비-일시정지가 준비 화면 유지(Task 1), 0.5초 스테퍼 표시 전환(Task 3), fill active/inactive(Task 4). FakeWorkout이 상태 직접 주입.
- **위젯 테스트 불가(한계 기록):** 실제 재개 타이밍(준비 9초·수축 3초 선행), 재생 WAV 길이/음성 일치, 오디오 품질(`atempo` 아티팩트), 다크 위 fill 가독성, 백그라운드 복귀 fill 정합 — **코드 경로 리뷰 + iOS/Android 시뮬레이터·기기 육안**으로 보증.
- **렌더러 검증(Task 3):** 재생성 후 정수 큐 샘플 수·비트 오프셋 스팟 비교(`[R4]`), 짧은 반초 청음.
- **빌드 게이트:** `dart format`, `flutter analyze` 무경고, `flutter test`(갱신 테스트 통과). iOS/Android 빌드 성공.

---

## 명시적 가정 / 의사결정

- **D-1** 수축·이완 재개는 **회차 보존 + 그 회차 첫 단계부터 재생**. 기존 `phase=0` 계약 유지.
- **D-2** 0.5초는 **반초 정수(seconds×2)** 인코딩. Wire key `contraction`/`release` 유지(값만 반초), storage key는 `...Half`로 분리해 구-값 오역 방지(자동 마이그레이션은 범위 밖, 기본값 리셋 허용).
- **D-3** 파일명은 반초 정수(`contraction_2`=1.0초) — 구 정수-초와 의미 충돌하므로 전량 재생성·구 파일 삭제.
- **D-4 (decided)** 세션 화면 큰 숫자는 수축·이완에서 **회차(정수, `state.count`, 단위 '회' — 소스 검증)**이고 수축·이완 중 렌더되는 초 값이 없다 → AC-3.6 "소수 표시"는 **공허하게 충족(변경 불필요)**, "tabular 유지"는 `FontFeature.tabularFigures()` 불변으로 충족. 세션 숫자 포맷 코드 무변경(`[R9]`). 세션 화면에 초 읽기를 새로 넣는 것은 범위 밖 신규 요구로만 질문.
- **D-5** fill 색: 수축 `0xFFC7F24B`(라임), 이완 `0xFF3FB5A6`(teal/blue-green), 최대 불투명도 0.22.
- **D-6** fill은 **linear**, 단계 길이는 **네이티브 `phaseSeconds` emit**으로 구동. 백그라운드 복귀 시 진행도 미세 어긋남은 알려진 한계.
- **A-2 재확인** ffmpeg `/opt/homebrew/bin/ffmpeg` 존재 → 재생성 가능. **FR-3.7 "불가 항목" 없음.** 짧은 길이 `atempo` 아티팩트만 청음 확인·필요 시 보고.

---

## 리뷰 대응 (Review Responses — `design-review.json` 10개 finding)

- **F1 [HIGH] 해결(addressed).** iOS `validated()`를 **`validatedForStorage()`(storage, `...Half` 키) + `loadSettings()`(채널 반환, wire 키·반초 값)**로 분리하고 `start()`가 `validatedForStorage(values)`를 쓰도록 명시. 코드 스니펫 제공. 상단 "키 스페이스 규약" 표로 세 키 스페이스를 못 박음. → silent reset 제거.
- **F2 [MEDIUM] 해결.** Android에 내부 전용 **`storedSettings()`**(항상 `...Half`)를 도입, `start()`가 이를 base로 쓰고 extra 파싱 루프에서 **wire→`...Half` remap**을 수행하도록 코드로 명시. `loadSettings()`는 wire 키 반환. `playPhase()`가 `...Half`를 읽어 키 불일치/crash 제거. iOS와 1:1 대응 서술.
- **F3 [MEDIUM] 해결.** `phaseSeconds`를 인스턴스 변수로 두고 **`prepare()`에서 0.0 리셋**, **`playPhase()`에서 `half/2.0`** 세팅, `emit()`에 포함하도록 iOS/Android 양쪽 한 줄 추가를 verbatim 제시. 준비/재개 카운트다운이 이전 길이를 흘리지 않아 AC-4.3이 메커니즘으로 보장.
- **F4 [MEDIUM] 해결.** 렌더러 리라이트에 **정수-초 무회귀 검증 단계**(샘플 수 등가, 비트 0..n-1 배치 유지, `offset>=total` break가 정수에서 미발동, 스팟 비교, 짧은 반초 청음)를 Task 3 수용 단계로 명시.
- **F5 [HIGH] 해결.** 잘못된 "6/7/8번째" 표기를 바로잡아 실제 대상(테스트 1·2)과 **정확한 새 단언**을 제시: clamp 테스트 `contractionHalf==10`/`releaseHalf==2`, 기본 테스트 `toMap()=={preparation:5,contraction:2,release:6,contractionFirst:true}`, 왕복 라인 유지, 테스트 3 불변.
- **F6 [MEDIUM] 해결.** 준비-일시정지 glow를 `'preparation'` 에셋/크기(388×388)/위치(0.489)로 명시, 수축·이완 일시정지는 `'paused'`(404) 유지. 최종 위치식을 verbatim 제시하고 "크기만 바뀌고 위치는 불변"을 증명.
- **F7 [NIT] 해결.** 0dd2acd가 초기 커밋(baseline)임을 명시하고 "제거/되돌리기" 표현을 "baseline에 `prepare(3)` 삽입"으로 재서술.
- **F8 [NIT] 해결.** `copyWith`의 전체 시그니처(`contractionHalf`/`releaseHalf`)를 제시하고 `settings_screen.dart` 호출부 전파를 변경 목록에 명시.
- **F9 [NIT] 해결.** AC-3.6의 "소수 표시" 조항을 D-4에 명시적으로 표면화했다(3차 리뷰에서 "decided"로 승격 — 아래 3차 F1 참조).
- **F10 [NIT] 반영.** preparation clamp(0..30) 불변을 iOS/Android 두 절과 패리티 표에 `[R10]`로 유지.

### 3차 리뷰 대응 (`design-review.json` — HIGH 0 / MEDIUM 2 / NIT 3)

- **3차 F1 [MEDIUM] 해결.** D-4를 "N/A(승인 필요)"에서 **decided**로 전환. 근거: `session_screen.dart`에서 수축·이완의 세션 큰 숫자는 `value: '${state.count}'`(회차, 단위 '회', 정수)이고 수축·이완 중 렌더되는 초 값이 없으므로 AC-3.6의 "소수 표시"는 **공허하게 충족**, "tabular 유지"는 `FontFeature.tabularFigures()` 불변으로 충족, 세션 숫자 코드 무변경으로 종결. 사용자가 세션 화면에 초 읽기를 **새로** 추가하길 원하는 경우에만 질문으로 올리도록 단일 예외를 명시(`[R9]`).
- **3차 F2 [MEDIUM] 해결.** Android `start()`를 **단 하나의 권위 있는 정의**로 정리. `loadSettings().toMutableMap()` base + "혼선" 서술 블록을 삭제하고, `storedSettings()`(= `...Half` 키, `mutableMapOf` 반환) base + wire→`...Half` remap 루프를 verbatim으로 하나만 남겼다. 첫 블록을 복사해 키 불일치 버그를 재도입할 여지를 제거(`[R2]`).
- **3차 F3 [NIT] 해결.** 키 스페이스 규약 표 아래에 **Dart `fromMap` 안전성** 한 줄 추가: wire 맵의 유일한 생산자가 `toMap()`/네이티브 `loadSettings()`(둘 다 반초)이고 레거시 정수-초 wire 맵은 Dart에 도달하지 않으므로(영속성은 네이티브가 `...Half`로 소유) wire 키 재해석이 안전함을 명시(`[R11]`).
- **3차 F4 [NIT] 해결.** 렌더러 `[R4]` 수용 단계를 "스팟 비교"에서 **전체 샘플 바이트 해시(또는 max-abs diff == 0)** 비교로 강화해 정수 큐의 비트 동일성을 기계적으로 증명하도록 요구. 피크 스팟 비교는 보조 확인으로 격하.
- **3차 F5 [NIT] 해결.** `_PhaseProgressFill`의 duration clamp(300ms/60s)가 **유효 범위(1.0~8.0초→1000~8000ms)에서는 절대 발동하지 않아 AC-4.1/4.8 정확성이 보존**되며, 경계는 네이티브의 0/비정상 emit에 대한 방어 가드일 뿐임을 한 줄로 명시.

> 3차 리뷰가 소스 대비 검증한 사항(iOS/Android resume 분기, 0.5초 end-to-end 인코딩, Task 4 스코핑/패리티, glow 크기/위치, 테스트 기대값, phaseSeconds plumbing)은 모두 correct로 확인됨. 미검증 항목(실제 재개 타이밍, 재생성 WAV 음질/`atempo` 아티팩트, 다크 위 fill 가독성)은 NFR-6/FR-3.7에 따라 코드 경로 리뷰 + 시뮬레이터·기기 육안·청음으로 보증하는 한계로 기록된 채 유지한다.
