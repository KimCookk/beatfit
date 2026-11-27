# rep_breath 구조 분석: 유지보수·확장·재사용 관점

작성일: 2026-11-21 · 기준 커밋: `8dda1b2` (main) · 범위: 코드 읽기와 `flutter analyze`만 수행했고, 코드는 수정하지 않았어요.

## 1. 결론

지금 구조는 핵심 경계가 이미 잘 잡혀 있어서 전면 재작성은 필요 없어요. 다만 배포 전에 손볼 곳이 네 군데 있어요.

1. **`lib/`가 평평하고 파일 하나가 여러 역할을 가져요.** 가장 큰 곳은 `exercise.dart`(564줄)로, 모델·콘텐츠·설정 저장 규칙이 한 파일에 섞여 있어요.
2. **화면 로직이 위젯 상태에 들어 있어요.** `main.dart`의 `_WorkoutHomeState`가 상태 전환, 오류 문구, 저장 호출을 모두 맡아요.
3. **iOS 네이티브 엔진이 `AppDelegate.swift` 한 파일(1,583줄)에 있고, CI가 이 코드를 한 번도 실행하지 않아요.** 제품의 핵심인데 자동 검증이 없는 상태예요.
4. **Android 범위와 문서·CI가 어긋나 있어요.** 코드는 "iOS 전용, Android는 컴파일만 되는 stub"인데 README와 배포 워크플로는 Android 배포를 전제로 해요.

권장 순서는 "경계는 그대로 두고, 파일을 쪼개고, 화면 로직을 컨트롤러로 빼고, 네이티브 테스트를 CI에 연결"하는 거예요. 상세 로드맵은 7장에 있어요.

## 2. 프로젝트 현황

### 2.1 규모와 기술 스택

| 영역 | 파일 | 줄 수 |
|---|---|---|
| Dart 앱 | `lib/` 7개 파일 | 2,792 |
| iOS 네이티브 | `ios/Runner/AppDelegate.swift` | 1,583 |
| Android 네이티브 | `MainActivity.kt`, `WorkoutService.kt` | 167 |
| Dart 테스트 | `test/` 11개 파일 | 2,813 |
| Swift 테스트 | `ios/RunnerTests/RunnerTests.swift` (테스트 61개) | 756 |
| 도구 | `tool/render_audio.py`, `tool/prepare_signing.py` | 119 |

- Flutter 3.44.4 / Dart 3.12.2, `.fvmrc`로 고정해요.
- 런타임 의존성이 Flutter SDK뿐이에요. 상태관리·라우팅·저장 패키지가 없어요.
- `flutter analyze`는 경고 없이 통과해요(이번 분석에서 직접 실행).
- 사용자 기능은 두 화면이에요. 설정 화면과 세션 화면이에요. 운동 7종, 리듬 간격(0.5~2.0초), 동작 비율(1~5), 시작 카운트다운, 리마인더, 호흡 안내가 있어요.

### 2.2 런타임 구조

```
┌─ Dart (Flutter) ───────────────────────────────┐        ┌─ iOS 네이티브 ──────────────────┐
│ main.dart  WorkoutHome (상태 + 화면 전환)        │        │ AppDelegate: 채널 등록            │
│   ├ ui/settings_screen.dart                     │ plan   │ WorkoutEngine (상태 머신)         │
│   ├ ui/session_screen.dart                      │ ─────► │   ├ PhaseClock (타이머 + keep-alive)│
│   └ ui/rep_theme.dart                           │        │   ├ SessionTimeline (순수 로직)    │
│ workout.dart  WorkoutPlatform ◄── 채널 경계       │ ◄───── │   ├ MetronomePlayer / CuePlayer   │
│ session_plan.dart  SessionPlan·Snapshot·buildPlan│snapshot│   └ VoiceGuide (한국어 TTS)        │
│ exercise.dart  운동 카탈로그·설정 모델            │        └─────────────────────────────────┘
└─────────────────────────────────────────────────┘        ┌─ Android ─ RepAudio stub ───────┐
                                                            │ 설정 저장 + `unsupported` 응답    │
                                                            └─────────────────────────────────┘
```

- 채널은 두 개예요. `rep_breath/control`(메서드 7개)과 `rep_breath/events`(스냅샷 스트림)예요.
- Dart는 진행 상황을 계산하지 않고 네이티브가 보낸 `SessionSnapshot`을 그대로 그려요. 백그라운드에서도 시간이 정확해야 해서 이 결정이 맞아요.
- 설정은 Dart가 아니라 네이티브가 저장해요. iOS는 `UserDefaults`, Android는 `SharedPreferences`예요.

## 3. 이미 잘 된 부분 (유지할 것)

변경 범위를 정할 때 이 부분은 건드리지 않는 쪽으로 잡았어요.

| 항목 | 근거 | 왜 가치가 있나 |
|---|---|---|
| 플랫폼 경계 추상화 | `workout.dart`의 `WorkoutPlatform` 인터페이스. `RepBreathApp(platform: ...)`으로 주입 | 테스트에서 가짜 플랫폼으로 교체 가능. 엔진 구현 교체 지점이 명확해요 |
| 운동 지식이 데이터에만 있음 | `Exercise`·`BreathingPattern`이 단계 순서·호흡·라벨을 데이터로 가짐. 네이티브에 운동 id 분기가 없음 | 운동 추가가 목록 항목 하나로 끝나요 |
| 계획 변환 지점이 하나 | `buildPlan()`만 운동 지식을 `SessionPlan`으로 바꿈 | 변환 규칙을 한 곳에서 테스트해요 |
| 순수 로직 분리 | Swift `SessionTimeline`은 AVFoundation·시계 읽기가 없는 순수 함수 | 타이밍 로직을 단위 테스트할 수 있어요 |
| 방어적 검증 | `validatePlan`과 설정 정규화가 NaN·범위 초과·타입 오류를 거부하거나 보정 | 잘못된 입력으로 앱이 죽지 않아요 |
| 비동기 콜백 방어 | `generation`·`segmentToken`·`StageTicket`으로 오래된 콜백을 무시 | 일시정지·재시작 경합에서 안전해요 |
| 의존성 최소 | 외부 패키지 없음 | 업데이트·보안·빌드 부담이 작아요 |
| 테스트 습관 | Dart 테스트 11개 파일, Swift 61개 테스트, 설계·리뷰 문서가 `.agents/tasks/`에 남아 있음 | 리팩터링 안전망이 있어요 |

## 4. 구조 문제 (우선순위순)

심각도 기준은 이래요. **높음**은 배포나 유지보수에 직접 영향을 주는 문제, **중간**은 기능이 늘수록 비용이 커지는 문제, **낮음**은 정리 수준의 문제예요.

### P1. 네이티브 엔진이 자동 검증 밖에 있어요 (높음)

- `.github/workflows/check.yml`은 Linux 러너에서 포맷·분석·Flutter 테스트·Android debug 빌드만 실행해요.
- Swift 테스트 61개(`RunnerTests.swift`)는 Xcode에서 수동으로 돌릴 때만 실행돼요. iOS 빌드도 CI에 없어요.
- 앱의 실제 동작(시계, 일시정지·재개, 리마인더, 호흡음)은 전부 Swift에 있어서, 리팩터링이나 설정 변경이 엔진을 깨뜨려도 CI가 알려주지 못해요.
- README 검증 상태 절에도 "iOS 전체 빌드는 완료하지 못했다"고 적혀 있어요.

### P2. `AppDelegate.swift` 한 파일에 책임이 12개 이상 몰려 있어요 (높음)

한 파일에 이런 것들이 같이 있어요.

| 줄 범위(대략) | 내용 |
|---|---|
| 1–41 | 앱 델리게이트와 채널 등록 |
| 43–420 | 계약 타입, `SessionTimeline`(순수 시간 계산·검증), 리마인더 상수 |
| 420–540 | 설정 검증, `ReminderSpeaker` |
| 543–1176 | `WorkoutEngine` (상태 머신, 시작 단계, 일시정지·재개, 스냅샷 발행, 중단 처리, Now Playing) |
| 1178–1359 | `PhaseClock` (타이머, keep-alive, 무음 WAV 생성) |
| 1361–1431 | `MetronomePlayer`, `BreathingCuePlayer` |
| 1433–1571 | `VoiceGuide`(TTS), 한국어 숫자 읽기 변환 |
| 1573–1583 | `AssetLoader` |

문제는 세 가지예요.

- **테스트 가능 범위가 좁아요.** `WorkoutEngine`, `PhaseClock`, 플레이어들이 `private`이고 구체 클래스(`AVAudioPlayer`, `AVSpeechSynthesizer`)를 직접 만들어요. 그래서 테스트는 순수 함수(`SessionTimeline`, `ReminderSpeaker`)에만 있고, 상태 전이 전체(시작 → 카운트다운 → 위상 → 일시정지 → 재개)를 검증하는 테스트가 없어요.
- **변경 영향이 넓어요.** 호흡 안내 추가(진행 중이던 `phase-voice-cue` 설계)처럼 기능이 늘 때마다 같은 파일의 `enterPhase`, `resume`, `VoiceGuide`를 모두 건드려야 해요.
- **한국어 지식이 네이티브에 박혀 있어요.** 숫자 읽기(`sinoKorean`, 순우리말 서수), TTS 언어 `ko-KR`, 오류 문구, Now Playing 문구가 Swift에 하드코딩돼 있어요(i18n과 충돌, P6 참고).

### P3. Dart 쪽 상태·화면 로직이 위젯에 있어요 (높음)

`main.dart`의 `_WorkoutHomeState`가 한꺼번에 맡는 일은 이래요.

- 설정 로드·저장, 시작·정지·미리듣기·일시정지·재개 호출과 `_busy` 잠금
- 앱 생명주기 대응(`requestSnapshot`)
- 스냅샷 → 화면 전환 판단(`_workout` 플래그, `_workoutStates` 집합, `_lastState` 비교)
- 오류 문구 4개를 한국어 리터럴로 보유

구체적인 약점은 이래요.

- `_workout`은 스냅샷 상태에서 파생되는 값인데 별도 필드로 따로 관리돼요. 같은 사실의 출처가 둘이라서 `_lastState` 비교 같은 보정 코드가 필요해졌어요. 이전 코드 리뷰(`.agents/tasks/code-review/review.md`)의 L2·L3·L4·L5도 모두 이 한 클래스에서 나온 상태 꼬임이에요.
- 이 로직을 검증하려면 위젯 테스트(`app_test.dart` 672줄)를 거쳐야 해요. 컨트롤러 단위 테스트가 불가능해요.
- 화면이 늘어나면(기록, 리마인더 편집 등) 같은 클래스에 계속 쌓여요.

### P4. `exercise.dart`가 도메인·콘텐츠·설정 저장 규칙을 함께 가져요 (중간)

한 파일(564줄)에 다섯 가지가 있어요.

1. 패턴 모델(`ExercisePhase`, `BreathingPattern`, `PhaseBeats`)
2. 운동 카탈로그 데이터 7종과 한국어 이름·리마인더 문장 전부(약 200줄)
3. `ExerciseRepository` 정적 전역 목록
4. 사용자 설정 모델 `ExerciseSessionConfiguration`
5. 설정의 직렬화·정규화(`fromMap`, `toMap`, `_sanitizeBeats`, 범위 상수)

연결된 문제는 이래요.

- `ExerciseSessionConfiguration`의 생성자가 전역 `ExerciseRepository`를 직접 호출해요(`resolveId`, `_sanitizeBeats`). 설정 모델이 전역 카탈로그에 묶여서, 다른 카탈로그로 테스트하거나 카탈로그를 원격·JSON에서 불러오는 구조로 바꾸기 어려워요.
- 콘텐츠(운동 이름, 리마인더 문장)가 코드에 있어서, 문구만 고쳐도 코드 변경이 돼요. `ReminderCue.id`는 다국어·사전 녹음용 키로 설계됐는데 아직 쓰이는 곳이 없어요.
- 범위 상수(리듬 5~20, 카운트다운 0~15, 비율 1~5)가 Dart·Swift·Kotlin 세 곳에 따로 있어요(P5).

### P5. 계약이 세 언어에 손으로 복제돼 있어요 (중간)

Dart ↔ 네이티브 계약은 문자열 키(`'beatIntervalSeconds'`, `'phaseBeatCounts'`…), 열거형 이름(`firstPhase`, `breathingPreparation`…), 채널·메서드 이름으로 이뤄져요. 이 정의가 Dart(`session_plan.dart`, `workout.dart`), Swift(`AppDelegate.swift`), Kotlin(`WorkoutService.kt`)에 각각 따로 있고 공유 스키마가 없어요.

- 키 이름이 한 곳에서 달라져도 컴파일러가 못 잡아요. 런타임에 값이 기본값으로 조용히 대체돼요(Dart `fromMap`이 관대한 디코더라서 더 눈에 띄지 않아요).
- 설정 정규화가 Dart(`fromMap`), Swift(`validatedSettings`), Kotlin(`saveSettings`)에서 세 번 구현돼요. 어느 한쪽만 고치면 값이 어긋나요.
- Dart 테스트는 타이밍 로직을 `test/support/session_timeline.dart`에 다시 구현해서 Swift와 맞춰요. 의도된 설계지만 두 구현이 벌어질 위험이 있고, 이를 잡는 공용 기준 데이터가 없어요.
- 설정을 네이티브에 저장하는 방식이 이 중복의 원인이에요. 설정 저장을 Dart로 옮기면 정규화는 Dart 한 곳이면 돼요. 앱이 아직 출시 전(`0.1.0+1`)이라 마이그레이션 부담이 작은 지금이 옮기기 좋은 때예요.

### P6. 다국어(i18n)가 구조에 반영돼 있지 않아요 (중간)

- Dart에 한글이 포함된 줄이 약 120개예요(`exercise.dart` 48, `settings_screen.dart` 33, `session_screen.dart` 25 등). 목록·문구가 위젯 코드에 직접 들어 있어요.
- 네이티브는 완성된 한국어 오류 문장을 Dart로 보내요(예: "기기 설정에서 한국어 음성 데이터를 확인해주세요."). Dart는 이를 그대로 화면에 띄워요.
- TTS 언어가 `ko-KR`로 고정이고, 한국어 숫자 읽기가 Swift 안에 있어요.
- `.agents/tasks/i18n/design.md`에 4개 언어(en·ko·zh·ja) 설계가 이미 있어요(설계 리뷰는 CHANGES_REQUESTED 상태). 그 설계의 핵심은 "네이티브는 오류 코드만 보내고, 문구는 Flutter가 만든다"예요. 이 방향은 이번 구조 정리와 겹치므로 같이 설계하는 편이 효율적이에요.
- 구조 정리 시 지금 정해야 할 것은 이래요: 오류를 코드로 바꾸는 계약, 운동 콘텐츠를 `ReminderCue.id` 키 기반으로 분리, TTS 언어와 숫자 읽기를 plan에서 주입.

### P7. Android 범위와 문서·CI가 어긋나요 (높음, 결정 필요)

- 코드: Android는 `start` 호출 시 `unsupported`("iOS 전용 기능이에요")만 내보내는 stub이에요. 매니페스트에도 서비스·권한이 없어요.
- README: Android foreground media service 사용, 영어 1~10 음성, 수축·이완 모델, `ffmpeg`로 `source/*.mp3` 렌더링 등을 설명해요. 현재 코드(한국어 TTS, 위상·비율 모델, 렌더 완료 WAV 4개)와 달라요.
- CI: `android-distribute.yml`이 main 푸시마다 Android APK를 서명해 Firebase 테스터에게 배포하도록 구성돼 있어요. 켜면 "iOS 전용" 화면만 보이는 앱이 배포돼요.
- 파일명 문제: `WorkoutService.kt`에는 서비스가 없고 `RepAudio` 객체만 있어요.

배포 방향(iOS만 낼지, Android도 낼지)이 구조 선택을 좌우해요. 8장에서 질문으로 정리했어요.

### P8. UI 코드의 재사용성이 낮아요 (중간)

- `session_screen.dart`(750줄)와 `settings_screen.dart`(753줄)에 비공개 위젯이 각각 6~7개씩 들어 있어요(`_PhaseLayout`, `_PhaseProgressRing`, `_RingPainter`, `_StepperSetting`, `_ToggleSetting`, `_WheelSheet` 등). 다른 화면에서 쓸 수 없고 파일이 길어요.
- 링 그래픽이 세션 화면 파일 안에 있고, 링 관련 치수·색은 `RepTheme`에 있어 위치가 흩어져요.
- 레이아웃에 매직 넘버가 있어요(글로우 크기 296/388/472/404, 위치 비율 0.489/0.474). 이미지 에셋 크기에 묶인 값이라 에셋을 바꾸면 같이 바꿔야 해요.
- 에셋 선택에 문자열(`'paused'`, `'preparation'`, `'release'`, `'contraction'`)을 써요. 옛 모델 이름이 남아 있고 열거형이 아니라서 오타를 컴파일러가 못 잡아요.
- `rep_theme.dart`에 디자인 토큰과 `RepActionButton` 위젯이 함께 있어요.
- 화면 이동은 `Navigator` 없이 `bool` 플래그로 두 뷰를 바꿔요. 화면이 두 개일 때는 충분하지만 세 번째 화면이 생기면 한계가 와요.

### P9. 문서·저장소 정리가 필요해요 (낮음)

- 코드 주석이 `design §1.6`, `AC-NFR-2.1`, `FEAT-004`, `spec §32` 같은 내부 문서 번호를 가리켜요. 이 문서들은 `.agents/tasks/`에 있고 프로젝트가 진행되면 바뀌거나 사라질 수 있어요. 주석은 규칙 자체를 설명하고 번호는 보조로만 두는 편이 오래 가요.
- `ios/Runner.xcodeproj/project.pbxproj.bak`이 git에 추적돼요.
- `.agents/tasks/`에 설계·리뷰 산출물이 40개 넘게 쌓여 있고 일부(`code-review/`, `i18n/`, `phase-voice-cue/`)는 아직 커밋되지 않았어요.

## 5. 목표 구조 제안

### 5.1 Dart: 기능 우선 폴더 + 계층 분리

패키지를 추가하지 않고 폴더와 파일 분리만으로 가능해요. 앱이 작아서 레이어별 폴더(`domain/data/presentation`)를 최상위에 두기보다 기능별 폴더 안에 계층을 두는 구성이 읽기 쉬워요.

```
lib/
├─ main.dart                      # 조립만: 플랫폼·컨트롤러 생성, runApp
├─ app.dart                       # MaterialApp, 테마, (i18n 대리자)
├─ core/
│   ├─ contract/                  # Dart ↔ 네이티브 계약 (기존 workout.dart, session_plan.dart 분리)
│   │   ├─ workout_platform.dart  # 추상 인터페이스
│   │   ├─ native_workout_platform.dart
│   │   ├─ session_plan.dart      # SessionPlan, WorkoutPhase
│   │   ├─ session_snapshot.dart  # SessionSnapshot, SessionState
│   │   └─ wire_keys.dart         # 채널·메서드·키 이름 상수 한 곳
│   └─ theme/                     # rep_theme.dart 분리: tokens, theme
├─ features/
│   ├─ exercise/
│   │   ├─ model/                 # Exercise, BreathingPattern, PhaseBeats, ReminderCue
│   │   ├─ catalog/               # 운동 7종 데이터 (콘텐츠). 이후 JSON/ARB로 이전 가능
│   │   └─ exercise_catalog.dart  # 전역 static 대신 주입 가능한 인터페이스
│   ├─ settings/
│   │   ├─ model/session_configuration.dart   # 설정 모델 + 범위 상수
│   │   ├─ settings_store.dart                # 저장 인터페이스 (현재는 네이티브 채널 구현)
│   │   └─ ui/ (settings_screen, stepper_setting, toggle_setting, wheel_sheet …)
│   └─ session/
│       ├─ build_plan.dart                    # 순수 함수
│       ├─ workout_controller.dart            # ChangeNotifier: 상태·오류·busy·화면 전환
│       └─ ui/ (session_screen, phase_layout, progress_ring, ring_painter …)
└─ widgets/                       # 공용 위젯 (RepActionButton 등)
```

상태관리는 `ChangeNotifier`(또는 `ValueNotifier`)와 생성자 주입으로 충분해요. Riverpod·Bloc은 화면 2개 규모에 과해요. 화면이 5개 이상으로 늘거나 의존성이 복잡해지면 그때 도입을 검토해도 늦지 않아요.

핵심 구성 요소는 이래요.

- **`WorkoutController`**: `main.dart`의 로직을 옮겨 `snapshot`·`config`·`busy`·`error`를 가지고, `isWorkoutView`는 스냅샷에서 계산해요(`_workout` 필드 제거). 위젯 없이 단위 테스트할 수 있어요.
- **`ExerciseCatalog` 인터페이스**: 설정 모델이 전역 목록 대신 카탈로그를 받아요(`resolveId`, 정규화에 사용).
- **`wire_keys.dart` + 공용 샘플 JSON**: 키 이름을 한 곳에 모으고, `contract/*.json` 샘플을 Dart·Swift 테스트가 함께 읽어서 두 구현의 어긋남을 잡아요.

### 5.2 iOS: 파일 분리와 테스트 가능한 경계

`AppDelegate.swift`를 책임별 파일로 나눠요. 파일 이동은 동작을 바꾸지 않아서 안전해요. Xcode 프로젝트 파일(`project.pbxproj`) 수정이 필요한 점만 주의해요.

```
ios/Runner/
├─ AppDelegate.swift              # 채널 등록만
├─ Engine/
│   ├─ WorkoutEngine.swift        # 상태 머신
│   ├─ StartStage.swift           # 시작 단계 시퀀스
│   └─ SnapshotEmitter.swift      # emit() 분리
├─ Timeline/                      # 순수 로직 (SessionTimeline, validatePlan, validatedSettings)
├─ Clock/PhaseClock.swift         # 타이머 + keep-alive
├─ Audio/                         # MetronomePlayer, BreathingCuePlayer, AssetLoader
├─ Voice/                         # VoiceGuide, ReminderSpeaker, 숫자 읽기
└─ Contract/                      # 계약 타입, 오류 코드
```

더 효과가 큰 변경은 구조 쪽이에요.

- 순수 로직(`Timeline/`, 계약 타입)을 **로컬 Swift 패키지**로 빼면 `swift test`로 macOS 러너에서 빠르게 돌릴 수 있어요. Xcode 시뮬레이터 없이도 검증돼요.
- 엔진이 `MetronomePlayer`, `BreathingCuePlayer`, `VoiceGuide`, `PhaseClock`을 **프로토콜로 받게** 해요(이미 `ReminderSpeechOutput`이 같은 패턴이에요). 가짜 구현을 넣으면 "시작 → 카운트다운 → 위상 → 일시정지 → 재개" 전체 흐름을 단위 테스트할 수 있어요.
- 한국어 문구·숫자 읽기·TTS 언어를 plan 또는 별도 로케일 설정으로 주입해요.

### 5.3 Android

방향에 따라 둘 중 하나예요(8장 질문 1).

- **iOS 전용으로 출시**: Android stub을 최소화하거나 제거하고, 배포 워크플로를 비활성화·삭제해요. README도 현재 동작에 맞춰 고쳐요. 가장 낮은 비용이에요.
- **Android도 지원**: 설정 저장 중복(P5)을 먼저 없애는 것이 선행이에요. Android 엔진은 Foreground Service와 Kotlin 구현이 필요하고, 타이밍·오디오 포커스 로직을 Swift에서 포팅해야 해요. `WorkoutPlatform` 인터페이스 덕분에 Dart 쪽은 변경이 적어요. Dart 엔진으로 옮기는 안은 백그라운드에서 Dart isolate가 중단될 수 있어 권장하지 않아요.

## 6. 하지 않을 것

- 상태관리 패키지 도입, 코드 생성, 모노레포 도구 도입. 현재 규모에서는 비용이 이득보다 커요.
- 네이티브 시계·상태 머신의 동작 변경. 파일 분리와 프로토콜 도입만 하고 타이밍 로직은 그대로 둬요.
- 채널 이름과 계약 키의 임의 변경. 바꿀 때는 Dart·Swift·Kotlin·테스트를 한 번에 맞춰요.
- 운동 콘텐츠를 서버에서 받는 구조. 필요가 생기기 전에는 JSON 에셋 정도까지만 열어 둬요.

## 7. 단계별 로드맵

각 단계는 독립적으로 병합할 수 있고, 매 단계가 끝날 때 `flutter analyze`, `flutter test`, Swift 테스트가 모두 통과해야 해요.

| 단계 | 작업 | 위험 | 효과 |
|---|---|---|---|
| 0 | 기준선 확보: 현재 `flutter test`와 Xcode 테스트 결과 기록, 미커밋 `.agents` 문서 정리 | 낮음 | 이후 회귀를 비교할 기준 |
| 1 | CI에 macOS 잡 추가(`xcodebuild test`), README·워크플로를 현재 범위에 맞춰 수정 | 낮음 | 네이티브 엔진 자동 검증 (P1, P7) |
| 2 | Dart 파일 분리: `exercise.dart`, `session_plan.dart`, 설정 모델, UI 비공개 위젯 → 파일·폴더 이동. 동작 변경 없음 | 낮음 | 가독성, 변경 범위 축소 (P4, P8) |
| 3 | `WorkoutController` 추출, `_workout` 필드 제거, 오류를 코드(열거형)로 표현 | 중간 | 화면 로직 단위 테스트, 상태 꼬임 제거 (P3) |
| 4 | Swift 파일 분리 + 프로토콜 도입 + 순수 로직 패키지화, 엔진 흐름 단위 테스트 추가 | 중간 | 엔진 테스트 가능, 기능 추가 비용 감소 (P2) |
| 5 | 계약 정리: `wire_keys.dart`, 공용 샘플 JSON 테스트, 설정 저장을 Dart로 이전 검토 | 중간 | 3언어 중복 제거 (P5) |
| 6 | i18n 적용: 오류 코드 계약, 콘텐츠 키 분리, TTS 언어·숫자 읽기 주입 | 중간 | 다국어 대응 (P6). 기존 i18n 설계 재검토 후 진행 |
| 7 | 정리: 코드 주석의 문서 번호 정리, `project.pbxproj.bak` 삭제, `WorkoutService.kt` 파일명 정리 | 낮음 | 위생 (P9) |

단계 2와 3을 같은 PR에 섞지 않는 편이 좋아요. 이동만 한 커밋과 로직을 바꾼 커밋이 나뉘어야 리뷰와 되돌리기가 쉬워요.

## 8. 결정이 필요한 질문

1. **출시 범위가 어디까지인가요?** iOS만 출시하면 5.3의 첫 번째 안으로 가고 Android 배포 워크플로는 꺼요. Android도 지원한다면 엔진 포팅 일정이 필요해요.
2. **다국어는 이번 릴리스에 들어가나요?** 들어간다면 6단계를 앞당기고, 단계 3·4에서 오류 코드와 로케일 주입 구조를 같이 만들어요. 아니라면 구조만 열어 두고 문구 이전은 뒤로 미뤄요.
3. **설정 저장을 Dart로 옮겨도 될까요?** 출시 전이라 기존 사용자 데이터 이전 부담이 거의 없어요. 옮기면 정규화 중복이 사라지지만 `shared_preferences` 의존성이 하나 생겨요.
4. **진행 중인 기능(`phase-voice-cue`, `i18n`)을 구조 정리 전에 끝낼까요, 후에 할까요?** 둘 다 `AppDelegate.swift`와 `exercise.dart`를 크게 건드려서, 정리 후에 얹는 편이 충돌이 적어요.

## 9. 근거 자료

- 직접 읽은 파일: `lib/*.dart` 전체, `lib/ui/*.dart`(구조 위주), `ios/Runner/AppDelegate.swift` 전체, `android/.../*.kt`, `.github/workflows/check.yml`, `android-distribute.yml`(앞부분), `README.md`, `pubspec.yaml`, `Info.plist`, `AndroidManifest.xml`
- 실행: `flutter analyze` → "No issues found"
- 참고 문서: `.agents/tasks/code-review/review.md`(기존 통합 리뷰), `.agents/tasks/i18n/design.md`, `.agents/tasks/phase-voice-cue/design.md`
- 확인하지 못한 것: `flutter test` 전체 결과, Swift 테스트 실행 결과, iOS 실기기 동작. 줄 번호 범위(2.2·P2의 표)는 대략적인 값이에요. 이 문서의 테스트 수는 `test(`/`func test` 패턴 집계예요.
