# 운동별 리마인더 (사용자 원문 요구사항)

리마인더 문구(§10~16)는 글자 하나 바꾸지 말고 그대로 사용한다.

# 1. 목적

운동 시작 전 사용자가 자세와 움직임을 짧게 이미지 트레이닝할 수 있도록 운동별 리마인더를 제공한다.
리마인더는 운동 설명을 길게 제공하는 기능이 아니라, 운동 직전 사용자가 기억해야 할 핵심 포인트를 짧게 전달하는 기능이다.

기본 원칙: 자세 세팅 + 안정 포인트 + 움직임 이미지 Cue

리마인더 재생 후 바로 다음 음성이 이어지지 않도록 전환 시간을 제공한다.

# 2. 전체 시작 Flow (리마인더 ON + 카운트다운 ON)

운동 시작 → Reminder 재생 → Transition 1초 → 사용자 설정 Countdown (5,4,3,2,1) → Transition 1초 → First Phase

# 3. 리마인더 OFF

운동 시작 → 사용자 설정 Countdown → Transition 1초 → 운동 시작

# 4. 카운트다운 OFF 또는 0초

- 리마인더 ON: Reminder → Transition 1초 → 운동 시작
- 리마인더 OFF: Start → Transition 1초 → 운동 시작

# 5. Transition 정책

리마인더와 카운트다운 사이, 카운트다운과 운동 사이에 1초의 전환 시간을 둔다.

```dart
const Duration workoutTransitionInterval = Duration(seconds: 1);
```

사용자 설정으로 노출하지 않는다. 목적은 음성 겹침 방지, 정보 인지 시간 확보, 운동 시작 직전 준비 시간 확보다.

# 6. 리마인더 UX 원칙

- 운동별 리마인더는 기본 3문장. 필요한 운동만 최대 4문장.
- 구성: 1. 자세 세팅 / 2. 안정 포인트 / 3. 움직임 이미지 Cue / 4. 추가 중요 사항(필요 시)
- 각 문장은 가능한 한 하나의 행동만 설명한다.
- 운동 중에는 리마인더를 반복하지 않는다.

# 7. Reminder 데이터 모델

운동 정보에 리마인더를 포함한다.

```dart
class ExerciseDefinition {
  final String id;
  final String name;
  final List<ExercisePhaseDefinition> phases;
  final List<String> reminderMessages;
}
```

(최종 권장 형태는 §26~27의 ReminderCue를 참고.)

# 8. Reminder Audio 구조

ExerciseDefinition의 메시지를 순서대로 재생한다: Reminder Start → Message 1 → Message 2 → Message 3 → Reminder Completed.
문장 사이에 별도의 긴 Delay를 두지 않는다. TTS 또는 사전 생성 음성의 자연스러운 문장 간 간격을 사용한다.

# 9. Reminder 완료 판단 (중요)

Reminder의 마지막 음성이 실제로 끝난 뒤에 Transition 상태로 이동한다.

사용하지 않는 방식: 예상 음성 길이 계산 → Timer 종료 → 다음 상태
사용하는 방식: Reminder Audio Playback → Playback Completed Callback → Transition 1초

단, Workout Phase 전환에는 Audio Completion을 사용하지 않는다. Reminder는 음성 콘텐츠 자체가 하나의 단계이므로 Completion Callback을 써도 된다.

# 10. 체스트프레스

Flow: Reminder → Transition → Countdown → Transition → 밀기 → 돌아오기 → Rep Complete
Phase 1 밀기 / Phase 2 돌아오기

Reminder:
1. 등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.
2. 손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.
3. 손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고 생각해주세요.

# 11. 랫풀다운

Flow: Reminder → Transition → Countdown → Transition → 당기기 → 돌아오기 → Rep Complete
Phase 1 당기기 / Phase 2 돌아오기

Reminder:
1. 허벅지를 패드에 고정하고 가슴을 살짝 들어주세요.
2. 어깨는 으쓱하지 않도록 귀에서 멀리 내려주세요.
3. 손잡이를 당기기보다 팔꿈치를 바닥이나 바지 뒷주머니 쪽으로 끌어내린다고 생각해주세요.

# 12. 숄더프레스

Flow: Reminder → Transition → Countdown → Transition → 밀어올리기 → 내려오기 → Rep Complete
Phase 1 밀어올리기 / Phase 2 내려오기

Reminder:
1. 엉덩이와 등을 패드에 붙이고 배에 힘을 주세요.
2. 허리가 과하게 꺾이지 않도록 갈비뼈가 앞으로 들리지 않게 유지해주세요.
3. 덤벨이나 손잡이를 들어 올리기보다 천장을 밀어낸다고 생각해주세요.

# 13. 레그프레스

Flow: Reminder → Transition → Countdown → Transition → 밀기 → 돌아오기 → Rep Complete
Phase 1 밀기 / Phase 2 돌아오기

Reminder:
1. 엉덩이와 허리를 패드에 안정적으로 붙여주세요.
2. 발바닥 전체가 발판에서 떨어지지 않게 하고, 무릎은 발끝 방향으로 움직여주세요.
3. 발판을 멀리 보내기보다 발바닥으로 발판을 강하게 밀어낸다고 생각해주세요.

# 14. 레그컬

Flow: Reminder → Transition → Countdown → Transition → 다리 접기 → 다리 펴기 → Rep Complete
Phase 1 다리 접기 / Phase 2 다리 펴기

Reminder:
1. 무릎 위치를 머신의 회전축과 맞추고 몸을 패드에 고정해주세요.
2. 다리를 접을 때 허벅지와 엉덩이가 패드에서 들리지 않게 해주세요.
3. 발로 패드를 당기기보다 뒤꿈치를 엉덩이 쪽으로 가져온다고 생각해주세요.

# 15. 바이셉컬

Flow: Reminder → Transition → Countdown → Transition → 팔 접기 → 팔 내리기 → Rep Complete
Phase 1 팔 접기 / Phase 2 팔 내리기

Reminder:
1. 몸통을 세우고 팔꿈치를 몸 옆에 편안하게 고정해주세요.
2. 손목은 꺾지 않고 팔꿈치가 앞뒤로 움직이지 않게 해주세요.
3. 손으로 무게를 들어 올리기보다 팔꿈치를 접어서 아래팔을 끌어올린다고 생각해주세요.

# 16. 스쿼트

Flow: Reminder → Transition → Countdown → Transition → Breathing Preparation → 내려가기 → 올라오기 → Rep Complete
Breathing Preparation / Phase 1 내려가기 / Phase 2 올라오기

Reminder (4문장):
1. 발바닥 전체로 바닥을 단단하게 누르고 서주세요.
2. 숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.
3. 내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.
4. 올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.

# 17. Reminder 상태

```dart
enum WorkoutState {
  idle, reminder, transition, countdown, breathingPreparation,
  firstPhase, secondPhase, repCompleted, stopped,
}
```

breathingPreparation은 필요한 운동에만 사용한다.

# 18. Session 설정

```dart
class ExerciseSessionConfiguration {
  final bool reminderEnabled;
  final int countdownSeconds;
  final double beatIntervalSeconds;
  final int firstPhaseBeatCount;
  final int secondPhaseBeatCount;
  final bool breathingCueEnabled;
}
```

# 19. Reminder ON 처리 (Pseudo)

```dart
if (configuration.reminderEnabled) {
  state = WorkoutState.reminder;
  await reminderPlayer.play(exercise.reminderMessages);
  await transition();
  startCountdown();
} else {
  startCountdown();
}
```

실제 Background Runtime 구조에 맞게 async 구현 방식은 조정할 수 있다.

# 20. Countdown 처리

countdownSeconds > 0이면 Countdown 시작 → 완료 → Transition 1초 → Workout.
countdownSeconds == 0이면 Countdown State를 Skip한다.

# 21. 공통 Start Flow 결정 로직

START → Reminder Enabled? (YES: Reminder → Transition / NO: Skip) → Countdown > 0? (YES: Countdown / NO: Skip) → Transition → Workout

주의: Reminder가 OFF라고 해서 운동 시작 전 Transition을 두 번 실행하지 않는다.

# 22. 권장 State Transition

- Reminder ON / Countdown ON: idle → reminder → transition → countdown → transition → firstPhase
- Reminder OFF / Countdown ON: idle → countdown → transition → firstPhase
- Reminder ON / Countdown OFF: idle → reminder → transition → firstPhase
- 둘 다 OFF: idle → transition → firstPhase

# 23. Reminder Player 책임

```dart
abstract interface class ReminderPlayer {
  Future<void> play(List<String> messages);
  Future<void> stop();
}

abstract interface class WorkoutNativeBridge {
  Future<void> startSession(SessionPlan plan);
  Future<void> stopSession();
}
```

Native에서 음성을 재생한다면 Flutter는 Command만 전달한다. 리마인더 재생도 Native Runtime의 세션 흐름 안에서 처리하는 방향을 우선한다.

# 24. Native SessionPlan 예시

```json
{
  "exerciseId": "lat_pulldown",
  "reminderEnabled": true,
  "reminderMessages": [
    "허벅지를 패드에 고정하고 가슴을 살짝 들어주세요.",
    "어깨는 으쓱하지 않도록 귀에서 멀리 내려주세요.",
    "손잡이를 당기기보다 팔꿈치를 바닥이나 바지 뒷주머니 쪽으로 끌어내린다고 생각해주세요."
  ],
  "countdownSeconds": 5,
  "transitionIntervalSeconds": 1.0
}
```

# 25. 사전 녹음 vs TTS

MVP에서는 TTS(수정과 운동 추가가 쉬움) 또는 사전 녹음(톤과 호흡이 자연스러움, 일관성)을 쓸 수 있다.
Domain Model과 Session Flow는 Audio 구현 방식에 의존하지 않는다. Reminder Content ≠ Reminder Audio Implementation.

# 26. Reminder Content ID

```dart
class ReminderCue {
  final String id;
  final String text;
}
// 예: ReminderCue(id: 'lat_pulldown_setup_chest', text: '허벅지를 패드에 고정하고 가슴을 살짝 들어주세요.')
```

# 27. ExerciseDefinition 권장 최종 형태

```dart
class ExerciseDefinition {
  final String id;
  final String name;
  final List<ReminderCue> reminders;
  final List<ExercisePhaseDefinition> phases;
  final BreathingPattern breathingPattern;
}
```

# 28. 예시 — Squat

```dart
ExerciseDefinition(
  id: 'squat',
  name: '스쿼트',
  reminders: [
    ReminderCue(id: 'squat_foot_pressure', text: '발바닥 전체로 바닥을 단단하게 누르고 서주세요.'),
    ReminderCue(id: 'squat_bracing', text: '숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.'),
    ReminderCue(id: 'squat_knee_direction', text: '내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.'),
    ReminderCue(id: 'squat_head_up', text: '올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.'),
  ],
  phases: [ /* 실제 Phase Definition */ ],
  breathingPattern: BreathingPattern.bracing,
);
```

# 29. Stop 처리

Reminder, Transition, Countdown, Workout 어느 상태에서도 Session을 종료할 수 있다.
Stop 시: Reminder Audio Stop, Transition Timer Stop, Countdown Stop, Phase Clock Stop, Metronome Stop, Breathing Cue Stop, State = stopped.

# 30. Background 정책

Reminder, Countdown, Workout 중에도 앱이 Background로 이동할 수 있다. 화면이 꺼져도 Native Runtime 기준으로 흐름을 유지한다.
예: Reminder 재생 중 화면 OFF → Reminder 종료 → 1초 Transition → Countdown → Workout. Flutter 화면 상태와 무관하게 진행된다.

# 31~36. 테스트 케이스

31. 체스트프레스, Reminder ON, Countdown 5초 → Reminder 3문장 정상 재생 → 1초 → 5,4,3,2,1 → 1초 → 밀기
32. Reminder OFF, Countdown 5초 → 5..1 → 1초 → First Phase. 리마인더용 Transition이 발생하지 않아야 한다.
33. Reminder ON, Countdown 0초 → Reminder → 1초 → First Phase
34. Reminder OFF, Countdown 0 → Start → 1초 → First Phase
35. Reminder 재생 중 STOP → 음성 즉시 종료, Countdown 실행 안 됨, Workout 실행 안 됨, State = stopped
36. Reminder 실행 후 화면 잠금 → Reminder 정상 완료 → Transition → Countdown → Workout 정상 시작. Foreground 복귀 후 Native State와 Flutter UI가 일치해야 한다.

# 37. 콘텐츠 변경 원칙

Reminder 문구를 실행 로직에 직접 작성하지 않는다.
금지: `if (exercise == Exercise.squat) { speak('발바닥 전체로 바닥을...'); }`
권장: `exercise.reminders` (ExerciseDefinition 데이터를 사용)

# 38. MVP 완료 조건

- 7개 운동별 Reminder 데이터 존재
- 운동별 3~4개 Reminder Cue 지원
- Reminder ON/OFF 정상 동작
- Reminder 완료 후 1초 Transition
- 사용자 Countdown 정상 동작
- Countdown 완료 후 1초 Transition
- Reminder OFF 시 불필요한 Transition 없음
- Countdown 0초 처리
- Reminder 중 Stop 지원
- Background에서도 Flow 지속
- 운동별 Reminder가 실행 코드와 분리됨
- 신규 운동 추가 시 Engine 수정 없이 Reminder 추가 가능

# 39. 최종 구조

ExerciseDefinition (Reminder Cue, Phase Definition, Breathing Pattern) → SessionPlan → Native Workout Runtime → Reminder → 1초 → Countdown → 1초 → Workout

리마인더는 운동 시작 전에 사용자가 "어떻게 세팅하고, 어떤 느낌으로 움직일지" 떠올릴 수 있도록 하는 기능이다.
운동이 시작된 뒤에는 설명을 반복하지 않고 메트로놈, 호흡 Cue, Rep Count만 제공한다.
