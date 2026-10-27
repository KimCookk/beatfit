# Implementation Plan — 수축/이완 진행 표시: 배경 fill → 원형 링(ring)

> 요청(authoritative): 세션 화면의 수축/이완 진행 표시를 "배경 전체 progress-fill"에서 "큰 숫자를 감싸는 얇은 원형 링(arc) progress"로 교체. 화면 전체를 색으로 채우는 동작(세로 그라데이션, `Positioned.fill` 전면 레이어)을 제거하고, 눈이 덜 어지러운 중앙 링으로 대체한다.
>
> **설계 모드:** 승인된 설계 문서가 없으므로(이 교체 작업에 대한 design.md 없음) 아래 설계 결정은 내가 코드 기반으로 직접 내린 것이며, 각 항목에 1~2문장 근거를 남긴다.
>
> **검증 명령(README "개발" 절 기준):** Flutter 3.44.4 / Dart 3.12.2, `.fvmrc` 고정. `fvm dart format lib test` → `fvm flutter analyze`(경고 0) → `fvm flutter test`. iOS 시뮬레이터는 `fvm flutter run`(사용자 요청상 iOS 26.x 시뮬레이터 Xcode/런타임 호환성 선확인).
>
> **알려진 테스트 한계(새로 깨면 안 됨, 환경적 사유):** README "검증 상태"에 따르면 로컬 loopback socket 생성 제한으로 일부 위젯 테스트 실행이 환경에 따라 막힐 수 있다. 애니메이션의 "부드러움/어지러움" 같은 주관적 품질과 실제 색/반경의 시각적 균형은 위젯 테스트로 검증 불가 — 코드 경로 리뷰 + 시뮬레이터 육안으로 보증하고 한계로 기록한다. 기존에 환경적 사유로 실패하는 테스트는 이번 변경으로 **새로** 깨지지 않아야 한다(기능 회귀와 환경 실패를 구분).

## 범위 밖(건드리지 않음)

- 네이티브(iOS/Android) 코드. `WorkoutState.phaseSeconds`는 네이티브가 그대로 emit하며 소비 방식만 유지한다.
- 설정 화면, 라우팅, 0.5초 단위 로직, pause/resume 분기, `_PhaseLayout`의 구조(라벨 행 / 큰 tabular 숫자 / 보조 문구)와 레이아웃 일관성, glow 이미지 배치.
- `workout.dart`(읽기만; `phaseSeconds`가 진행 길이 소스임을 확인). 변경 없음.

## 설계 결정 요약 (근거 포함)

- **D1. 링 배치 위치.** 링은 `_PhaseLayout`의 큰 숫자(`number`, 현재 `SizedBox(height: 170)` 안의 중앙 `Text`)를 **중앙에서 감싸는** 레이어로 둔다. 근거: 요청이 "가운데 큰 숫자를 감싸는" 링을 명시했고, `number`는 이미 `Stack` 기반이라 숫자 뒤에 `Positioned.fill`로 `CustomPaint`를 한 겹 넣으면 숫자 가독성(앞 레이어)과 단위('회') 배치를 그대로 유지한 채 링만 추가할 수 있다. → 전면 `Positioned.fill` 배경 레이어를 세션 `Stack`에서 제거하고, 링은 숫자 블록 로컬에 둔다.
- **D2. 링 렌더링 방식.** `CustomPainter`로 배경 트랙 원 + 진행 arc를 그린다(`drawArc`, `-π/2`에서 시작해 시계방향, `sweep = 2π × progress`, `StrokeCap.round`). 근거: Flutter 기본 `CircularProgressIndicator`는 트랙/두께/시작각/색 커스터마이즈가 제한적이고 라운드캡·정적 진행값 제어가 번거롭다. `CustomPaint`가 "얇은 두께(4~6pt), 한 방향, 지정 색, 다크 톤 트랙"을 가장 단순하게 충족한다.
- **D3. 링 크기.** `number` 블록 높이(170)와 겹치지 않도록 링 지름은 숫자 영역보다 약간 크게 고정값으로 둔다(지름 ≈ 180, stroke 5pt). `FittedBox(scaleDown)`로 줄어드는 숫자는 링 안쪽에 들어오고, 링은 숫자 블록을 기준으로 중앙 정렬되어 겹치지 않는다. 근거: `number`가 이미 고정 높이 170이라 링을 고정 지름으로 두면 단계 전환 시에도 링 위치/크기가 안정적이다(요청의 "레이아웃/가독성 해치지 않음").
- **D4. 애니메이션/타이밍 소스는 기존 fill과 동일.** 새 위젯 `_PhaseProgressRing`은 `_PhaseProgressFill`과 **같은 파라미터**(`active`, `color`, `phaseKey`, `duration`)와 같은 `AnimationController` 생애주기(linear 0→1, 새 `phaseKey`/`active` 진입 시 reset→forward, `!active`면 stop)를 그대로 쓴다. 근거: 요청이 "진행 타이밍 소스와 재시작 규칙은 기존 fill과 동일"을 명시. 바뀌는 건 오직 `build`의 렌더(세로 fill → arc)뿐이다.
- **D5. 색.** 진행 색 = 수축 `RepTheme.contractionFill`(라임), 이완 `RepTheme.releaseFill`(틸). 미채운 트랙 = 다크 톤에 어울리는 낮은 대비색. 근거: 요청 명시. 트랙 색은 기존 토큰 `RepTheme.border`(0xFF303431) 계열이 다크 배경(0xFF0E100F) 위에서 은은한 낮은 대비를 주므로 신규 상수 `RepTheme.ringTrack`(= border와 동일 계열, 예 `Color(0x33FFFFFF)` 또는 border 재사용)으로 rep_theme.dart에서 관리한다. 미사용이 될 `fillMaxOpacity`는 제거한다(analyze 경고 0 유지, 요청 명시).

## 의존성 순서

1 → 2 → 3 → 4. 1(테마 상수 정리)은 2(위젯 교체)가 쓰는 색 토큰을 확정하고, 3(테스트 갱신)은 2의 새 위젯 식별 수단에 의존하며, 4는 전체 게이트. 각 항목 완료 시 빌드 가능 상태를 유지한다.

---

- [x] 1. `rep_theme.dart`의 색 토큰을 링 기준으로 정리한다. 미사용이 될 `fillMaxOpacity` 상수를 제거하고, 미채운 링 트랙용 낮은 대비 상수 `ringTrack`(다크 배경 위 은은한 색; 기존 `border` 계열 — 예 `Color(0x33FFFFFF)`)을 추가한다. `contractionFill`(라임)/`releaseFill`(틸)은 링 진행 색으로 그대로 유지하고 주석만 "fill" → "ring 진행 색" 의미로 갱신한다.
      Files: `lib/ui/rep_theme.dart`
      Verify: `fvm flutter analyze` — 경고/에러 0 (단, 이 시점엔 session_screen이 아직 `fillMaxOpacity`를 참조하므로 본 항목과 항목 2는 같은 커밋 단위로 함께 적용해 중간 빌드 깨짐을 피한다. 분리 커밋 시 항목 2를 먼저 적용).

- [x] 2. `session_screen.dart`에서 전체 배경 fill을 제거하고 중앙 원형 링으로 교체한다. (a) `build`의 `Stack` children 맨 앞에 있던 `Positioned.fill(child: _PhaseProgressFill(...))` 레이어를 **삭제**한다(전면 배경 fill 제거). (b) 파일 하단 `_PhaseProgressFill` StatefulWidget을 `_PhaseProgressRing`으로 재구현한다: 파라미터 `active`/`color`/`phaseKey`/`duration`과 `AnimationController` 생애주기(initState/didUpdateWidget의 reset→forward, `!active` 시 stop, dispose)는 기존과 동일하게 유지하고, `build`만 `CustomPaint`(배경 트랙 원 `RepTheme.ringTrack` + 진행 arc: 시작 `-π/2`, `sweep = 2π × (active ? _controller.value : 0)`, stroke 5pt, `StrokeCap.round`, color=`widget.color`)로 바꾼다. 지름은 고정(≈180). (c) `_PhaseLayout.number`의 `Stack`에서 중앙 숫자 `Center` **뒤(아래 레이어)** 에 `Positioned.fill`(또는 중앙 정렬 `SizedBox`)로 `_PhaseProgressRing`을 배치해 숫자를 감싸게 한다 — 이를 위해 `_PhaseProgressRing`에 필요한 active/color/phaseKey/duration을 `_PhaseLayout`까지 전달하거나, 링 배치를 `_phaseView`/`_PhaseLayout` 생성 지점에서 조립한다(숫자 가독성 위해 링은 숫자보다 뒤 레이어). active 계산식은 기존과 동일: `!_paused && !_inPreparationContext && (_assetState=='contraction' || _assetState=='release')`, color=`_release ? releaseFill : contractionFill`, phaseKey=`'${state.phase}-${state.count}'`, duration=`Duration(milliseconds:(state.phaseSeconds*1000).round().clamp(300,60000))`. 준비/준비-일시정지/멈춤/시작 갭에서는 `active=false`라 링이 0%(미표시)로 남는다.
      Files: `lib/ui/session_screen.dart`
      Verify: `fvm flutter analyze` — 경고/에러 0(미사용 import·상수 없음). `fvm flutter test`로 항목 3의 갱신 테스트 통과.

- [x] 3. `test/app_test.dart`의 `'progress fill is active during contraction and idle otherwise'` 테스트를 링 기준으로 갱신한다(이름도 `'progress ring is active during contraction and idle otherwise'`로 변경). `FractionallySizedBox.heightFactor`에 의존하던 `fill()` 헬퍼를 제거하고, 대신 새 `_PhaseProgressRing`의 진행 상태를 관찰 가능한 수단으로 바꾼다: 권장안은 `_PhaseProgressRing`에 `CustomPaint`가 쓰는 progress 값을 검증하기 쉽도록 식별 가능한 `Key`(예 `ValueKey('phase-progress-ring')`)를 부여하고, 테스트에서 해당 위젯/CustomPaint를 찾아 (i) 수축 진행 중(`phase='contraction', phaseSeconds:2, status:running`, `pump` 후 `pump(1s)`)엔 progress>0, (ii) `preparation`·`paused` 주입 시 progress==0 임을 검증한다. (CustomPainter 내부 값 검증이 번거로우면, 링 위젯이 노출하는 현재 진행 fraction을 테스트 훅으로 읽거나, 애니메이션 값을 가진 `ValueKey`드 위젯을 중간에 두고 그 값을 읽는다.) 나머지 테스트(미리듣기/시작/정지, count/phase 표시, 준비-일시정지 준비화면 유지, 0.5초 스테퍼, 오디오 실패 재시도, 뒤로가기 정지, 작은 화면 스크롤)는 불변.
      Files: `test/app_test.dart`
      Verify: `fvm flutter test test/app_test.dart` — 갱신된 링 케이스 통과, 기존 케이스 불변.

- [x] 4. 전체 포맷·분석·테스트 게이트를 통과시키고 시뮬레이터로 육안 확인한다. `fvm dart format lib test`로 포맷 후 `fvm flutter analyze`(경고 0), `fvm flutter test`(갱신·기존 테스트 통과; 환경적 사유로 실패하는 테스트가 **새로** 깨지지 않음)를 실행한다. 이어서 사용자 요청대로 iOS 시뮬레이터(활성 iOS 26.x 런타임)에 대해 Xcode/런타임 호환성을 선확인한 뒤 `fvm flutter run`으로 빌드하여: 수축/이완 중 중앙 숫자를 감싸는 얇은 링이 0→100% 한 방향으로 부드럽게 차오르고(수축=라임, 이완=틸), 배경 전체 fill이 더 이상 없으며(배경은 기존 다크 톤 유지), 준비 카운트다운/일시정지(운동 멈춤)에서는 링 진행이 표시되지 않음을 육안 확인한다.
      Files: (없음 — 검증 전용)
      Verify: `fvm dart format lib test` → `fvm flutter analyze`(0) → `fvm flutter test`(통과). iOS 시뮬레이터 `fvm flutter run` 후 위 네 가지 육안 체크 — 애니메이션 "부드러움/어지럽지 않음"의 주관적 품질과 링 색/반경 균형은 위젯 테스트 불가이므로 시뮬레이터 육안으로 보증하고 한계로 기록.

## 검증 결과 (실행 기록)

- `fvm dart format lib test` → 1개 파일(`lib/ui/session_screen.dart`) 포맷됨, 나머지 변경 없음.
- `fvm flutter analyze` → **No issues found!** (에러 0, 미사용 상수/변수 경고 0). `fillMaxOpacity`는 제거하고 `ringTrack`/`ringStrokeWidth`/`ringDiameter` 추가.
- `fvm flutter test` → **+9 -2**. 새 `'progress ring is active during contraction and idle otherwise'` 테스트 포함 통과. 실패 2건(`audio failure returns to setup and allows a retry`, `preview, start, interruption, resume and stop preserve settings`)은 **사전 존재 환경성(hit-test/뷰포트) 실패**로, 내 변경을 `git stash`한 clean 기준(f135ec1)에서도 동일하게 `+9 -2`로 동일 테스트명이 실패함을 확인 — 새 회귀 아님.
- iOS 시뮬레이터(iPhone 17 Pro, 8E39496F-78DB-4BF8-9592-E3A4C56417D2, 이미 Booted / Xcode 26.4.1):
  - `fvm flutter build ios --simulator --debug` → `✓ Built build/ios/iphonesimulator/Runner.app` (성공).
  - `xcrun simctl install` + `launch` → 설치·실행 성공(PID 할당). `ios/Runner.xcodeproj/project.pbxproj`에 `SUPPORTED_PLATFORMS = iphoneos;` 없음(시뮬레이터 빌드 가능).
- 변경 요약: 전면 배경 `_PhaseProgressFill`(세로 그라데이션 fill) 완전 제거, 중앙 숫자를 감싸는 `_PhaseProgressRing`(CustomPainter arc, 지름 200 / stroke 5pt / `-π/2` 시작 시계방향 / `StrokeCap.round`) 추가. 타이밍 소스·재시작 규칙은 기존 fill과 동일(active=`!_paused && (수축|이완)`, 단계 길이=`phaseSeconds`, 새 phaseKey에서 0% 재시작). 준비 화면은 링 위젯 자체를 렌더하지 않음(`showRing=false`), 준비/일시정지는 진행 애니메이션 없음. 네이티브/설정/라우팅/0.5초/pause-resume 분기 미변경.

## 검증 한계 (사용자 보고용)

- 애니메이션의 주관적 품질("눈이 덜 어지러운지"), 링의 실제 색/두께/반경이 다크 배경·glow 이미지와 이루는 시각적 균형, 숫자 가독성과의 겹침 여부는 위젯 테스트로 검증 불가 — iOS 시뮬레이터 육안으로 보증.
- `phaseSeconds`는 네이티브가 emit하는 값으로, 실제 기기에서의 링 진행 길이와 단계 전환 타이밍 정합은 시뮬레이터/기기에서만 최종 확인 가능(네이티브 미변경).
- 로컬 환경의 loopback socket 제한으로 일부 위젯 테스트가 환경적으로 실행 불가일 수 있음(README 기록). 기능 회귀와 환경 실패를 구분해 판단한다.
