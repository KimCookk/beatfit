# 리듬 간격 + 동작 박자 기반 운동 시간 / 시작 플로우 재정의 (사용자 원문 요구사항)

# 1. 목적

운동 수행 방식을 기존의 고정 초 단위 설정에서 **리듬 간격 + 동작별 박자 수** 기반으로 변경한다.

또한 운동 시작 플로우를 다음과 같이 재정의한다.

```text
리마인더
→ 전환 텀
→ 사용자 설정 카운트다운
→ 전환 텀
→ 운동 시작
```

운동 세션의 실제 시간축은 기존 방향대로 Native Runtime이 관리한다.

---

# 2. 핵심 변경 사항

1. Phase별 직접 시간 설정 제거
2. `리듬 간격` 설정 추가
3. Phase별 `박자 수` 설정 추가
4. 실제 Phase 시간 자동 계산
5. 사용자 설정 `시작 카운트다운` 유지
6. 리마인더와 카운트다운 사이 전환 텀 추가
7. 카운트다운과 운동 시작 사이 전환 텀 추가
8. 호흡 Cue와 운동 시간 분리 유지
9. Native Runtime을 운동 세션의 Source of Truth로 유지

---

# 3. 운동 시간 개념

기존 방식: 접기 1초 / 펴기 2초

변경 방식: 리듬 간격 1.0초 / 접기 1박 / 펴기 2박

```text
Phase Duration = Beat Interval × Phase Beat Count
```

예: 리듬 간격 0.8초, 접기 1박, 펴기 2박 → 접기 0.8초, 펴기 1.6초

---

# 4. 리듬 간격

- 사용자 노출 명칭: `리듬 간격` (BPM 표현은 MVP에서 사용하지 않음)
- 예: `리듬 간격 1.0초` = 1박마다 1초
- 개발 내부 네이밍: `beatIntervalSeconds`

# 5. 동작 박자

- 각 Phase가 몇 박 동안 유지될지. 예: 팔 접기 1박 / 팔 내리기 2박
- 개발 내부 네이밍: `beatCount` 또는 `phaseBeatCount`

# 6. 역할

- 리듬 간격: 운동 전체 속도 결정
- 동작 박자: 각 Phase 사이 상대 길이 결정
- 예: 1.0초, 1박/2박 → 1초:2초. 0.7초로 바꾸면 0.7초:1.4초 (비율 유지, 속도만 변경)

# 7. 권장 설정 범위

- 리듬 간격: 0.5초 ~ 2.0초, 0.1초 단위, 기본 1.0초
- Phase 박자: 1박 ~ 5박, 1박 단위

# 8. 운동별 기본 박자 (Exercise Definition에 위치, 사용자 변경 가능)

| 운동 | 첫 Phase | 두 번째 Phase |
|---|---|---|
| 체스트프레스 | 밀기 1박 | 돌아오기 2박 |
| 랫풀다운 | 당기기 1박 | 돌아오기 2박 |
| 숄더프레스 | 밀어올리기 1박 | 내려오기 2박 |
| 레그프레스 | 밀기 1박 | 돌아오기 2박 |
| 레그컬 | 다리 접기 1박 | 다리 펴기 2박 |
| 바이셉컬 | 팔 접기 1박 | 팔 내리기 2박 |
| 스쿼트 | 내려가기 3박 | 올라오기 1박 |

# 9. 호흡 Cue

- 호흡 사운드는 Phase 시간을 표현하지 않는다. 역할: 호흡 방향이 바뀌는 시점을 알려주는 Cue.
- 예: Phase 시작 → "후" + Metronome tick, tick / Phase 시작 → "스읍" + tick, tick, tick
- 호흡 사운드 길이는 beatIntervalSeconds, phaseBeatCount, phaseDuration과 독립. 늘이거나 줄이지 않는다.

# 10. 메트로놈

- 메트로놈이 실제 운동 리듬 담당.
- 예: 리듬 간격 0.8초, Phase 3박 → tick, 0.8초, tick, 0.8초, tick, 0.8초, 다음 Phase. Phase 총 2.4초.

# 11~12. 사용자 시작 카운트다운

- 사용자 노출 명칭: `시작 카운트다운`, 개발 내부: `countdownSeconds`
- `preparationDuration` 등의 명칭 사용 금지. 도메인 명칭을 countdown으로 통일.
- 범위 0초 ~ 15초, 1초 단위, 기본 5초, 0초 허용.

# 13. 전환 텀

- 리마인더/카운트다운/운동 Phase 사이 앱 내부 전환 시간. 기본 1.0초.
- 개발 내부: `transitionInterval` (예: `const workoutTransitionInterval = Duration(seconds: 1);`)
- 사용자 설정에 노출하지 않음.

# 14. 기본 Flow (리마인더 ON + 카운트다운 존재)

Start → Reminder → Transition 1초 → User Countdown (5,4,3,2,1) → Transition 1초 → First Workout Phase

# 15. Reminder OFF

Start → User Countdown → Transition 1초 → First Workout Phase.
Reminder OFF일 경우 시작 전에 불필요한 transition을 추가하지 않는다.

# 16. 카운트다운 0초

- Reminder ON: Reminder → Transition 1초 → Workout
- Reminder OFF: Start → Transition 1초 → Workout
- 카운트다운 0이면 숫자 음성 재생하지 않음.

# 17. State Machine

권장 상태: idle, reminder, transition, countdown, firstPhase, secondPhase, repCompleted, stopped.
필요 시 `enum TransitionType { afterReminder, beforeWorkout }` 로 구분 가능. 동작이 같으면 하나의 transition 상태로 처리해도 됨.

# 18. 일반 흐름

idle → reminder(optional) → transition(if reminder) → countdown(if >0) → transition → firstPhase → secondPhase → repCompleted → firstPhase ...

# 19. 스쿼트 흐름

스쿼트의 반복별 호흡 준비는 시작 카운트다운과 별개의 운동 로직.
idle → reminder(optional) → transition(optional) → countdown → transition → breathingPreparation → descendingPhase → ascendingPhase → repCompleted → breathingPreparation ...

# 20. Session Configuration (권장 Dart)

```dart
class ExerciseSessionConfiguration {
  final double beatIntervalSeconds;
  final int firstPhaseBeatCount;
  final int secondPhaseBeatCount;
  final int countdownSeconds;
  final bool reminderEnabled;
  final bool breathingCueEnabled;
}
```

# 21. WorkoutPhase

```dart
class WorkoutPhase {
  final String id;
  final String displayName;
  final int beatCount;
  final BreathingCue breathingCue;
  final bool completesRep;
}
```

# 22. SessionPlan (Dart → Native)

```dart
class SessionPlan {
  final double beatIntervalSeconds;
  final int countdownSeconds;
  final List<WorkoutPhase> phases;
  final bool breathingCueEnabled;
}
```

전환 시간은 앱 정책이므로 사용자 Session 설정과 별도로 관리. 필요하면 Native Runtime 설정값으로 전달 가능.

# 23. SessionPlan 예시 (바이셉컬)

```dart
SessionPlan(
  beatIntervalSeconds: 1.0,
  countdownSeconds: 5,
  phases: [
    WorkoutPhase(id: 'curl', displayName: '팔 접기', beatCount: 1, breathingCue: BreathingCue.exhale, completesRep: false),
    WorkoutPhase(id: 'lower', displayName: '팔 내리기', beatCount: 2, breathingCue: BreathingCue.inhale, completesRep: true),
  ],
  breathingCueEnabled: true,
);
```

# 24. Native Runtime 책임

관리 정보: 현재 State, 현재 Countdown, 현재 Phase, 현재 Beat, 현재 Rep, Phase 시작 시각, Phase 종료 예정 시각.
Flutter는 운동 시간의 Source of Truth가 아니다.

# 25. Phase Duration 계산 — Native에서

Phase Duration = beatIntervalSeconds × phaseBeatCount (예: 0.8 × 3 = 2.4초)

# 26. Audio Completion과 Phase 전환 분리

Phase 전환은 Audio Completion Callback으로 결정하지 않는다.
Phase Clock 시작 → (Breathing Cue 재생, Metronome 재생, 설정 시간 진행) → Phase Clock 완료 → 다음 Phase.

# 27. 반복 횟수

`completesRep: true` 인 Phase 완료 시 Rep +1.

# 28. 설정 UI 예시 (바이셉컬)

```text
바이셉컬

운동 리듬
리듬 간격        [-] 1.0초 [+]

동작 박자
팔 접기          [-] 1박 [+]
팔 내리기        [-] 2박 [+]

시작 카운트다운  [-] 5초 [+]
리마인더         ON
호흡 안내        ON

[ 운동 시작 ]
```

# 29. 스쿼트 예시

동일 구조, 내려가기 3박 / 올라오기 1박.

# 30. 바이셉컬 실행 예시

설정: 리듬 간격 1초, 접기 1박, 내리기 2박, 카운트다운 5초, 리마인더 ON
실행: Reminder Voice → 1초 → 5,4,3,2,1 → 1초 → Exhale Cue + tick → Inhale Cue + tick tick → "하나" → 반복

# 31. 백그라운드 정책

화면이 꺼져도 Countdown, Transition, Phase Clock, Metronome, Breathing Cue, Rep Counting 정상 동작. Native Runtime이 세션 진행 지속.

# 32. Foreground 복귀

Flutter는 Native Runtime의 현재 Snapshot을 조회 (예: rep 8, phase secondPhase, beat 2/3). Flutter 자체 상태로 운동 위치 추정 금지.

# 33. Stop

Reminder, Transition, Countdown, Workout Phase 어느 상태에서도 Stop 가능.
Stop 시: Countdown/Transition/Phase Clock/Metronome/Breathing Audio/Reminder Audio 모두 정지, State = stopped.

# 34. Validation (Flutter + Native 양쪽)

beatIntervalSeconds > 0, phaseBeatCount >= 1, countdownSeconds >= 0

# 35~40. 테스트 Case

1. 리듬 1초, A 1박, B 2박 → A 1초, B 2초, 1 Rep 3초
2. 리듬 0.5초, A 2박, B 3박 → A 1초, B 1.5초, 1 Rep 2.5초
3. Reminder ON, Countdown 5 → Reminder → 1초 → 5..1 → 1초 → Workout
4. Reminder OFF, Countdown 5 → 5..1 → 1초 → Workout
5. Reminder ON, Countdown 0 → Reminder → 1초 → Workout
6. Background: 화면 끈 후 리듬/Phase 전환/Breathing Cue/Rep Counting 유지, 복귀 시 표시 상태 = Native 상태

# 41. 완료 조건

- 리듬 간격 설정 가능
- Phase별 박자 설정 가능
- Phase 직접 초 설정 제거
- 실제 Phase 시간 자동 계산
- 사용자 시작 카운트다운 설정 가능
- Reminder → Countdown 사이 약 1초 텀
- Countdown → Workout 사이 약 1초 텀
- Reminder OFF 정상 처리
- Countdown 0초 정상 처리
- 호흡 Cue와 Phase Duration 독립
- 메트로놈이 리듬 시간 담당
- Native Runtime이 시간축 관리
- 백그라운드에서도 운동 정상 진행
- Rep Count 정상 작동
- Stop 시 모든 세션 요소 즉시 종료

# 42. 최종 제품 규칙

- 시간: 리듬 간격 × 동작 박자 = 실제 동작 시간
- 시작: 리마인더 → 잠깐 인지 → 사용자 카운트다운 → 잠깐 준비 → 운동
- 오디오 역할: Reminder = 운동 전 자세/자극 정보, Countdown = 운동 시작 준비, Breathing Cue = 호흡 방향 알림, Metronome = 운동 리듬, Rep Voice = 반복 횟수
- 운동의 실제 진행 시간은 Audio 길이가 아니라 Native Session Clock이 결정한다.
