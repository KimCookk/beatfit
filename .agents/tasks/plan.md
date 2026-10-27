# Implementation Plan — 세션 UX + 네이티브 타이머 개선

> Source of truth: `.agents/tasks/design.md` (3차 리뷰 반영본, approved), `.agents/tasks/requirements.md`.
> 계획만 담는다. 설계는 재결정하지 않고 설계를 충실히 순서화한다.
>
> 검증 명령은 README 기준 `fvm flutter ...`를 사용한다. (Flutter 3.44.4 / Dart 3.12.2, `.fvmrc` 고정, `fvm`/`ffmpeg` 존재 확인됨.)
>
> **알려진 테스트 한계(새로 깨면 안 됨, 환경적 사유):** README "검증 상태"에 기록된 대로 로컬 loopback socket 생성 제한으로 일부 위젯 테스트 실행이 환경에 따라 막힐 수 있다. 네이티브 타이머/재개 타이밍·오디오 길이·다크 위 fill 가독성은 위젯 테스트로 검증 불가(NFR-6) — 코드 경로 리뷰 + 시뮬레이터/기기 육안·청음으로 보증하고 한계로 기록한다. 기존에 환경적 사유로 실패하는 뷰포트성 설정화면 테스트는 이번 변경으로 **새로 깨지지 않아야** 한다(기능 회귀와 환경 실패를 구분).

## 의존성 개요

- Task 2(네이티브 `resume()` 3초 준비 삽입)와 Task 1(준비-일시정지 Dart UI)은 같은 pause/resume 경로를 다루므로 함께 묶는다.
- Task 3(0.5초 반초 인코딩)은 네이티브 `playPhase()`의 `half` 값과 `phaseSeconds = half/2.0`를 바꾸므로 Task 4(fill duration = `phaseSeconds`)의 **선행 조건**이다.
- 따라서 순서: **Task 1+2 → Task 3 → Task 4**. 각 항목은 완료 시 빌드 가능 상태를 유지한다.

---

- [ ] 1. (Task 2) 네이티브 `resume()`에 "수축·이완 재개 시 고정 3초 준비 카운트다운" 분기를 삽입한다. iOS는 `resume()`의 `else` 가지를 `status="running"; playPhase()` → `prepare(3)`으로, Android는 `beginWhenVoiceReady(if (pausedInPreparation) pausedRemaining else 0)`의 `else 0` → `else 3`으로 바꾼다. 준비 재개 분기(`pausedInPreparation`)는 그대로 둔다. 회차 불변식(`phase=0`/`cycleCounted`)은 기존대로 유지되어 재증가하지 않는다.
      Files: `ios/Runner/AppDelegate.swift`, `android/app/src/main/kotlin/io/github/kimcookk/rep_breath/WorkoutService.kt`
      Verify: `fvm flutter analyze`(0 errors). 네이티브 타이밍(3초 선행 후 같은 회차 재개)은 위젯 테스트 불가 → 코드 경로 리뷰 + iOS/Android 시뮬레이터 육안(NFR-6, 한계 기록).

- [ ] 2. (Task 1) 준비 단계 일시정지를 "운동 멈춤" 화면 대신 준비 화면에서 표현하도록 `session_screen.dart`를 바꾼다. `_inPreparationContext`(= `_preparing || (_paused && state.phase == 'preparation')`) getter를 추가하고, `_assetState`를 `_inPreparationContext`가 `_paused`를 선점하도록 재정렬하고, glow 세로 위치식을 `_inPreparationContext || _paused ? 0.489 : 0.474`로 치환하고, `_phaseView`의 준비 분기 조건을 `if (_inPreparationContext)`로 바꿔 준비-일시정지 시 '준비' 라벨·`일시정지 · 재개하면 이어서 시작해요` 헬퍼/시맨틱을 분기한다. '준비 카운트 다운' 라벨은 쓰지 않는다(이미 '준비'). 일반 `_PhaseLayout`의 `운동 멈춤` 라벨은 수축·이완 일시정지에만 도달한다.
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter analyze`(0 errors), `fvm flutter test`로 Task 1 신규 위젯 테스트(아래 항목 3) 통과.

- [ ] 3. (Task 1 검증) `test/app_test.dart`에 준비-일시정지 위젯 테스트를 추가한다. `status=preparing, remaining=10` 주입 후 `status=paused, phase='preparation', remaining=9` 주입 시 `find.text('운동 멈춤')`이 없고 `find.text('준비')`·`find.text('9')`가 있으며 `재개` 버튼이 존재함을 검증(AC-1.1/1.3). 기존 "paused/release=운동 멈춤" 케이스는 `phase=='release'`라 그대로 통과함을 확인.
      Files: `test/app_test.dart`
      Verify: `fvm flutter test test/app_test.dart` — 신규 케이스 통과, 기존 케이스 불변.

- [ ] 4. (Task 3) Dart `WorkoutSettings`를 반초 정수 모델로 바꾼다. 필드 `contraction`/`release`를 `contractionHalf`(기본 2)/`releaseHalf`(기본 6)로 rename, `contractionSeconds`/`releaseSeconds` 접근자(`half/2`)와 clamp 상수(`contractionHalfMin/Max=2/10`, `releaseHalfMin/Max=2/16`) 추가, `fromMap`은 wire 키 `contraction`/`release`를 `round()` 후 clamp해 반초로 읽고, `toMap()`은 wire 키 유지(값=반초), `copyWith` 시그니처를 새 필드명으로 전면 교체. `preparation`은 초 정수(0..30) 불변.
      Files: `lib/workout.dart`
      Verify: `fvm flutter analyze`(0 errors). (호출부 깨짐은 항목 5에서 전파.)

- [ ] 5. (Task 3) `settings_screen.dart`의 `_TimeSetting`을 "정수 틱 + `format` 포매터 주입"으로 일반화하고(±버튼 ±1 틱, `value>min`/`value<max` enable 유지, 표시 `'$value 초'` → `format(value)`), 수축·이완 호출부를 `value: settings.contractionHalf`(min 2 max 10)·`value: settings.releaseHalf`(min 2 max 16)·`format: _formatHalf`로, 준비 호출부는 `format: (t) => '$t 초'`로 바꾼다. `copyWith(contractionHalf:/releaseHalf:/preparation:)` 호출부도 전파. `_formatHalf`(틱→"1 초"/"1.5 초", 불필요한 `.0` 제거) 헬퍼를 추가한다. 시작 순서 토글·tabular/FittedBox 레이아웃 불변.
      Files: `lib/ui/settings_screen.dart`
      Verify: `fvm flutter analyze`(0 errors), `fvm flutter test`로 항목 11의 스테퍼 위젯 테스트 통과.

- [ ] 6. (Task 3) iOS 네이티브 저장/파싱/파일명을 반초로 확장한다. 단일 `validated()`를 `validatedForStorage()`(storage `...Half` 키, clamp 2..10 / 2..16, wire→storage 매핑)와 `loadSettings()`(채널 반환 wire 키 `contraction`/`release`, 값=반초)로 분리하고, `saveSettings()`는 `validatedForStorage`로 저장, `start()`는 `settings = validatedForStorage(values)`로 바꾸며, `playPhase()`의 파일명을 `settings["contractionHalf"/"releaseHalf"]`의 `half`로 `"\(phase)_\(half)"`로 바꾼다. `preparation` clamp(0..30) 불변.
      Files: `ios/Runner/AppDelegate.swift`
      Verify: `fvm flutter analyze`(Dart만; Swift typecheck는 가능 시 Xcode/시뮬레이터 빌드). 코드 경로 리뷰로 키 스페이스 일관성 확인.

- [ ] 7. (Task 3) Android 네이티브를 iOS와 1:1로 맞춘다. 내부 전용 `storedSettings()`(항상 `...Half` 키, `mutableMapOf` 반환, coerceIn 2..10 / 2..16)를 추가하고, `loadSettings()`는 wire 키 반환, `saveSettings()`는 `contractionHalf`/`releaseHalf`로 저장, `start()`는 `storedSettings()`를 base로 쓰고 intent wire 키(`contraction`/`release`)를 `...Half`로 remap하는 루프(설계 verbatim)로 덮어쓰며, `playPhase()`의 파일명을 `settings[...Half]`의 `half`로 `"${phase}_$half"`로 바꾼다. `preparation` coerceIn(0..30) 불변. `loadSettings().toMutableMap()` base 변형은 쓰지 않는다.
      Files: `android/app/src/main/kotlin/io/github/kimcookk/rep_breath/WorkoutService.kt`
      Verify: 코드 경로 리뷰로 iOS와 키/범위/파일명 1:1 대응 확인. Kotlin 컴파일은 가능 시 Gradle(환경 제한 시 한계 기록).

- [ ] 8. (Task 3) `tool/render_audio.py`를 반초 해상도로 바꾼다. `phase(name, half, ...)`로 시그니처 변경(`seconds = half/2.0`, `total = round(seconds*RATE)`, 비트 루프 `beats = ceil(seconds)`+`offset >= total` break+`if offset+i < total` 가드, 파일명 `f"{name}_{half}.wav"`), `main()`의 수축 루프 `range(2,11)`·이완 루프 `range(2,17)`, preparation/start_gap 블록 불변, `print()` 문구 "27 cues"로 갱신.
      Files: `tool/render_audio.py`
      Verify: 정수-초 큐 무회귀 — 재생성 후 새 `contraction_6`(3.0초)과 구 `contraction_3`(3초)의 전체 샘플 바이트 해시/`max-abs diff==0` 동일성 기계 검증(설계 `[R4]`).

- [ ] 9. (Task 3) 오디오 에셋을 재생성하고 구 정수-초 파일을 교체한다. `assets/audio/rendered/`를 비우고 `python3 tool/render_audio.py` 실행 → 수축 9 + 이완 15 + 준비 2 + gap 1 = 27 WAV 생성, 구 `contraction_1..5`/`release_1..8` 삭제. pubspec은 디렉터리 glob이라 편집 불필요. 짧은 반초(1.0/1.5초) 청음으로 `atempo` 아티팩트 확인(심하면 FR-3.7로 보고).
      Files: `assets/audio/rendered/*`
      Verify: 생성물 27개 확인, 항목 8의 정수-큐 해시 동일성 통과, `fvm flutter analyze`(0 errors).

- [ ] 10. (Task 3 검증) `test/workout_test.dart`의 기대값을 반초로 갱신한다. 테스트 1(clamp): `contractionHalf==10`(입력 100)·`releaseHalf==2`(입력 0)·`preparation==0`·왕복 `fromMap(toMap()).toMap()==toMap()`. 테스트 2(기본): `toMap()=={preparation:5, contraction:2, release:6, contractionFirst:true}`. 테스트 3(`WorkoutState` 준비 재개)은 불변.
      Files: `test/workout_test.dart`
      Verify: `fvm flutter test test/workout_test.dart` — 통과.

- [ ] 11. (Task 3 검증) `test/app_test.dart`에 0.5초 스테퍼 위젯 테스트를 추가한다. 설정 화면에서 수축 `＋` 탭 시 표시가 "1 초"→"1.5 초"→"2 초"로 바뀌고 불필요한 `.0`이 없음을 검증(FR-3.2/AC-3.2/3.3).
      Files: `test/app_test.dart`
      Verify: `fvm flutter test test/app_test.dart` — 신규 케이스 통과.

- [ ] 12. (Task 4) 네이티브가 `emit()` payload에 `phaseSeconds`(double, 초)를 올리도록 iOS/Android에 인스턴스 변수 `phaseSeconds=0.0`을 추가하고, `prepare()`에서 `emit()` 직전 `0.0`으로 리셋, `playPhase()`에서 `half/2.0`로 세팅, `emit()` 딕셔너리/맵에 `"phaseSeconds"` 추가한다(양쪽 1:1). `pause()/stop()/fail()`은 불변.
      Files: `ios/Runner/AppDelegate.swift`, `android/app/src/main/kotlin/io/github/kimcookk/rep_breath/WorkoutService.kt`
      Verify: `fvm flutter analyze`(0 errors, Dart). 코드 경로 리뷰로 준비/멈춤에서 `phaseSeconds=0` 보장 확인.

- [ ] 13. (Task 4) Dart `WorkoutState`에 `phaseSeconds`(double, 기본 0) 필드와 `fromMap`의 `(map['phaseSeconds'] as num?)?.toDouble() ?? 0` 파싱을 추가한다.
      Files: `lib/workout.dart`
      Verify: `fvm flutter analyze`(0 errors), `fvm flutter test test/workout_test.dart`.

- [ ] 14. (Task 4) `rep_theme.dart`에 fill 색 상수를 추가한다: `contractionFill = Color(0xFFC7F24B)`(라임), `releaseFill = Color(0xFF3FB5A6)`(teal/blue-green), `fillMaxOpacity = 0.22`.
      Files: `lib/ui/rep_theme.dart`
      Verify: `fvm flutter analyze`(0 errors).

- [ ] 15. (Task 4) `session_screen.dart`에 `_PhaseProgressFill`(StatefulWidget, `AnimationController` 소유, linear 0→1)을 추가하고 `build`의 `Stack` children 맨 앞(z 최하단)에 `Positioned.fill`로 삽입한다. `active = !_paused && !_inPreparationContext && (_assetState=='contraction'||'release')`, `color = _release ? releaseFill : contractionFill`, `phaseKey = '${state.phase}-${state.count}'`, `duration = Duration(milliseconds: (state.phaseSeconds*1000).round().clamp(300,60000))`. `didUpdateWidget`/`initState`에서 active+phaseKey 변경 시 reset→forward(0%부터), `active==false`면 stop+투명. 렌더는 `Align(bottomCenter)`+`FractionallySizedBox(heightFactor: active? value:0)`+세로 `LinearGradient`(바닥 alpha 0 → 상단 `fillMaxOpacity`)+`IgnorePointer`. 준비/준비-일시정지/멈춤/starting 제외.
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter analyze`(0 errors), `fvm flutter test`로 항목 16 통과.

- [ ] 16. (Task 4 검증) `test/app_test.dart`에 fill active/inactive 위젯 테스트를 추가한다. `phase='contraction', phaseSeconds=2.0, status=running` 주입 시 `_PhaseProgressFill`이 active(핵심 위젯 find + 중간 진행 프레임을 `pump(Duration)`로 확인), `phase='preparation'` 또는 `status=paused` 주입 시 비활성(heightFactor 0/미표시)임을 검증. controller.forward는 1회성이라 settle 안전.
      Files: `test/app_test.dart`
      Verify: `fvm flutter test test/app_test.dart` — 신규 케이스 통과.

- [ ] 17. (전체 통합 검증) 포맷·분석·테스트 게이트를 통과시킨다.
      Files: (없음 — 검증 전용)
      Verify: `fvm dart format lib test` 후 `fvm flutter analyze`(0 errors), `fvm flutter test`(갱신·신규 테스트 통과; 환경적 사유로 실패하는 뷰포트성 테스트가 **새로** 깨지지 않음). 가능하면 iOS 시뮬레이터/Android에서 네 흐름 육안 확인(준비-일시정지 준비화면 유지·9초 재개 / 수축·이완 재개 3초 준비 / 0.5초 스테퍼·오디오 길이 / fill 애니메이션) — 네이티브 타이밍·오디오·가독성 한계는 NFR-6로 기록.

## 설계가 플래그한 "기술적 불가" 항목 (사용자 보고용)

- **불가능한 부분 없음(FR-3.7/AC-3.1).** ffmpeg(`/opt/homebrew/bin/ffmpeg`) 존재, 0.5배수는 정수 샘플(`round(seconds*44100)`), 저장/채널은 반초 정수로 확장 가능. 0.5초는 end-to-end로 실제 적용된다.
- **유일한 품질 주의점:** 짧은 길이(1.0/1.5초) WAV에서 `atempo` 압축 아티팩트 가능성. 재생성 후 청음으로 확인하고, 심하면 사용자에게 보고(소스 mp3 교체는 Out of Scope).
- **검증 한계(NFR-6):** 실제 재개 타이밍(준비 9초·수축 3초 선행), 재생 WAV 길이/음성 일치, 다크 위 fill 가독성, 백그라운드 복귀 시 fill 진행도 정합(알려진 한계 D-6)은 위젯 테스트로 검증 불가 — 코드 경로 리뷰 + 시뮬레이터/기기 육안·청음으로 보증.
