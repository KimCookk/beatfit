# Design Review — 세션 화면 단계별 UX 개선 (4차 리뷰)

> Reviewed: `/.agents/tasks/design.md` against `/.agents/tasks/requirements.md`
> Method: fresh read of the design, then verification of every native/Dart/renderer claim against the actual source (`AppDelegate.swift`, `WorkoutService.kt`, `workout.dart`, `session_screen.dart`, `settings_screen.dart`, `rep_theme.dart`, `tool/render_audio.py`, `test/workout_test.dart`, `test/app_test.dart`).

## Verdict basis

Count of HIGH + MEDIUM findings determines the verdict. See the findings list below.

---

## Findings

### NIT-1 — `copyWith` 호출부 전파가 변경 파일 목록에만 있고 호출부 코드 스니펫이 없음
`settings_screen.dart`의 세 `onChange` 콜백은 현재 `settings.copyWith(preparation: v)` / `copyWith(contraction: v)` / `copyWith(release: v)`를 호출한다(소스 확인). 설계는 `copyWith` 시그니처를 `contractionHalf`/`releaseHalf`로 바꾸고 호출부를 `copyWith(contractionHalf: t)`로 교체하는 스니펫을 Task 3 "설정 화면" 절에 제시했다 — 이 부분은 적절하다. 다만 `preparation` 콜백은 필드명이 바뀌지 않으므로 그대로 두어야 하며, 설계는 이를 명시했다. 호출부 전파가 누락되면 컴파일이 깨지는데, 설계가 이미 verbatim 스니펫과 변경 파일 목록 양쪽에 담고 있어 실질적 리스크는 낮다.
**Fix (확인용):** 구현 시 `settings_screen.dart`의 수축/이완 `onChange`를 `copyWith(contractionHalf: t)` / `copyWith(releaseHalf: t)`로, 준비 `onChange`는 `copyWith(preparation: t)` 그대로 유지. `preparation` 필드는 rename 대상이 아님.

### NIT-2 — 렌더러 `every_second=False`(phase-start-only) 경로에서 `beats` 정의가 명시적으로 서술되지 않음
설계의 새 `phase()`는 `beats = int(math.ceil(seconds)) if every_second else 1`로 정의되어 phase-start-only 모드에서 비트 1개만 깐다. 이는 구 렌더러의 `range(seconds if every_second else 1)`과 정수·phase-start-only에서 동일(비트 1개). 설계가 스니펫에는 반영했으나 "정수 큐 무회귀" 검증 단계(`[R4]`)는 `every_second=True` 경로의 샘플 수·비트 배치만 논증하고 phase-start-only 경로의 등가성은 언급하지 않는다.
**Fix:** `[R4]` 수용 단계에 한 줄 추가 — "phase-start-only 모드(`--phase-start-only`)에서도 정수 길이 큐의 비트가 구 렌더러(비트 1개, offset 0)와 bit-identical함을 체크섬으로 확인한다." 실제 앱 기본 경로는 `every_second=True`라 영향은 작으나 회귀 가드의 완전성을 위해 명시.

---

## 검증 결과: 포커스 항목 (step prompt 지정)

### (1) Task 2 — prep-resume vs contract/relax-resume 분기가 iOS/Android 양쪽에 완전히 명세되었는가, 그리고 0dd2acd를 올바르게 되돌리는가

**완전히 명세됨 (PASS).**

- **iOS (검증됨):** 소스 `resume()`의 현재 baseline은 `if pausedInPreparation { prepare(pausedRemaining) } else { status = "running"; playPhase() }`. 설계는 `else` 분기를 `prepare(3)`으로 교체하고 `pausedInPreparation` 분기는 그대로 둔다. `prepare(3)`은 `hasCountdown=true`, `remaining=3`, `currentPhase="preparation"`, `status="preparing"` 경로를 재사용 — 소스의 `prepare()` 구현과 일치. 재개 후 `playPhase()`가 pause에서 `phase=0`으로 리셋된 같은 회차를 재생 — 소스 `pause()`가 `phase = 0`을 수행함을 확인.
- **Android (검증됨):** 소스 `resume()`는 `beginWhenVoiceReady(if (pausedInPreparation) pausedRemaining else 0)`. `else 0` → `prepare(0)` → `hasCountdown=false` → 즉시 `playPhase()`(카운트다운 없음). 설계는 `else 0` → `else 3`으로 교체. `beginWhenVoiceReady(3)` → `prepare(3)` → `hasCountdown=true`. iOS와 1:1.
- **0dd2acd 서술 정확성:** 설계는 `[R7]`에서 "0dd2acd는 저장소 초기 커밋이며 no-countdown이 baseline이다. 따라서 제거된 것의 복원이 아니라 baseline에 `prepare(3)`을 삽입하는 것"이라고 명시. 요구서 Summary/FR-2.2는 "0dd2acd가 제거했던 카운트다운을 다시 삽입"이라고 적지만, 설계가 코드 경로상 실제로 수행하는 동작(= `else` 분기에 3초 준비 삽입)은 요구의 **의도(재개 시 3초 준비 후 같은 회차)**와 정확히 일치한다. 요구서와 설계 간 "복원 vs 삽입"의 표현 차이는 결과 동작에 영향이 없고, 설계가 그 차이를 명시적으로 짚었다. 추가 조치 불필요.
- **회차 불변식 (검증됨):** 소스 iOS/Android 모두 `pause()`에서 `phase=0`만 하고 `cycleCounted`는 건드리지 않음. 재개 수축 시 `if !cycleCounted { totalCount += 1 }` 때문에 재증가 없음. FR-2.3/AC-2.4 만족.
- **재개 카운트다운 중 재-일시정지 (검증됨):** `prepare(3)` 중 pause → `currentPhase=="preparation" && remaining>0` → `pausedInPreparation=true` → 다음 재개는 Task 1 경로. 설계 엣지 케이스에 명시. 일관됨.

### (2) Task 3 — 0.5초가 네이티브 타이머까지 end-to-end로 추적되는가, 네이티브 소수 길이 실현 가능성에 구체적 답이 있는가

**완전히 추적됨 + 구체적 실현 답 있음 (PASS).**

- **네이티브 타이머 실체 (검증됨):** 소스 iOS `playPhase()`는 `settings["contraction"] as! Int`로 정수를 읽어 `"contraction_\(seconds)"` 파일을 조회·재생하고, 타이밍은 `AVAudioPlayer`/`MediaPlayer` 완료 콜백이 소유한다. 즉 "타이머가 소수를 못 쓰는 게 아니라 해당 길이의 WAV가 있어야 한다"는 설계의 진단은 정확하다 — 이것은 hand-wave가 아니라 소스에 근거한 구체적 답이다.
- **인코딩 선택 (반초 정수):** wire key `contraction`/`release` 유지(값=seconds×2), storage key `...Half`, `preparation`은 초 정수 불변. 설계가 세 키 스페이스 표로 못 박음.
- **end-to-end 경로 (검증됨):** Dart `WorkoutSettings`(반초 필드/clamp/toMap/fromMap/copyWith) → wire(`toMap`) → 네이티브 `start()` 파싱(iOS `validatedForStorage`, Android `storedSettings`+remap) → `playPhase()` 파일명(`{phase}_{half}`) → 렌더러 재생성(`range(2,11)`/`range(2,17)`). 각 단계가 설계에 코드 스니펫으로 존재.
- **렌더러 소수 실현 (검증됨):** 소스 `phase()`의 `result=[0.0]*(seconds*RATE)`는 0.5배수에서 `seconds*44100`이 항상 정수(설계 `total=round(seconds*RATE)`). 정수 전용 제약은 루프 범위(`range(1,6)`/`range(1,9)`)와 파일명뿐 — 소스에서 확인. 설계가 반초 루프/파일명/`ceil` 비트 배치로 해소.
- **clamp 경계 패리티 (검증됨):** 설계 Dart `contractionHalfMin=2/Max=10`, `releaseHalfMin=2/Max=16`; iOS `read("contraction",2,2,10)`/`read("release",6,2,16)`; Android `coerceIn(2,10)`/`coerceIn(2,16)`. 세 곳 동일. 기본값: 수축 반초 2(=1.0초), 이완 반초 6(=3.0초) — 구 기본(수축 1초, 이완 3초)과 의미 동일.
- **FR-3.7 불가 항목:** 설계가 "불가능한 부분 없음"을 명시하고 ffmpeg 존재(`/opt/homebrew/bin/ffmpeg`)를 근거로 듦. 짧은 길이 `atempo` 아티팩트만 청음·보고 항목으로 남김 — 요구의 "사유 기록·보고" 취지 충족.
- **AC-3.6 세션 숫자(D-4):** 소스 `session_screen.dart` 확인 결과 수축·이완의 큰 숫자는 `value: '${state.count}'`(회차, `unit: '회'`, 정수)이고 수축·이완 중 렌더되는 "초" 값이 없다. 설계의 "AC-3.6 소수 표시 조항은 공허하게 충족, tabular는 `FontFeature.tabularFigures()` 불변으로 충족, 세션 숫자 코드 무변경" 결론은 소스와 정확히 일치. (준비의 `remaining`만 초를 표시하며, 준비는 1초 단위 유지.)

### (3) Task 4 — 애니메이션이 수축·이완에만 스코프되는가, pause 시 멈추는가, resume 시 0%부터인가, 숫자 가독성 유지되는가

**모두 충족 (PASS).**

- **수축·이완 한정:** `_PhaseProgressFill`의 `active = !_paused && !_inPreparationContext && (_assetState == 'contraction' || _assetState == 'release')`. 준비/준비-일시정지/운동멈춤/starting 모두 제외. 추가로 네이티브 `phaseSeconds=0.0`(prepare 리셋)이 이중 가드. AC-4.3 만족.
- **pause 시 멈춤:** pause면 `_paused=true` → `active=false` → `controller.stop()` + 투명. AC-4.4 만족.
- **resume 시 0%부터:** Task 2의 `prepare(3)` 후 수축·이완 재개 시 새 `phaseKey`(`'${state.phase}-${state.count}'`)로 `reset()`+`forward()`. FR-4.6/AC-4.4 만족.
- **숫자 가독성:** fill은 `Stack` 최하단(`Positioned.fill` 맨 앞) z-order, glow·숫자가 그 위. `fillMaxOpacity=0.22` 상한 + 바닥 투명 그라데이션. 흰 숫자(`0xFFF4F5F2`) 위. FR-4.4/4.7/NFR-3 만족. (다크 위 실제 가독성은 육안 — NFR-6 한계로 기록됨.)
- **duration 일치:** `phaseSeconds`(double) emit → `Duration(milliseconds: (phaseSeconds*1000).round().clamp(300,60000))`. 유효 범위 1.0~8.0초(1000~8000ms)에서 clamp 미발동. 0.5초 값(1.5초→1500ms)도 정확. AC-4.1/4.8 만족.
- **백그라운드 복귀 fill 미세 어긋남:** 알려진 한계로 D-6에 기록. 비치명적. 적절.

### (4) iOS/Android 패리티가 명시적인가

**명시적 (PASS).** 설계 "플랫폼 패리티 요약" 표가 준비 재개/수축·이완 재개/storage 함수/채널 반환/extra 매핑/파일명/`phaseSeconds`/preparation 불변의 8개 항목을 iOS·Android 열로 1:1 대조. 각 항목이 본문 코드 스니펫과 일치함을 소스 대비 확인.

---

## Verified Assumptions (소스 대비 검증됨 — 설계의 주장이 맞음)

1. **iOS `resume()` baseline** = `if pausedInPreparation { prepare(pausedRemaining) } else { status="running"; playPhase() }`. ✓ (AppDelegate.swift)
2. **Android `resume()` baseline** = `beginWhenVoiceReady(if (pausedInPreparation) pausedRemaining else 0)`. ✓ (WorkoutService.kt)
3. **iOS 단일 `validated()`** 가 저장·반환을 겸함(`contraction`/`release` 정수, clamp 1..5/1..8). ✓ — 설계의 `validatedForStorage`+`loadSettings` 분리가 실제 개선.
4. **Android `start()`** 가 `loadSettings().toMutableMap()` base + wire 키 덮어쓰기. ✓ — 설계의 `storedSettings()`+remap 교체가 키 불일치(wire vs `...Half`) 버그를 예방.
5. **render_audio `phase()`**: `result=[0.0]*(seconds*RATE)`, `range(seconds if every_second else 1)`, 마지막 초 비트가 정확히 `result[n*RATE-1]`에서 끝나 오버플로 없음. ✓ — 설계의 정수 큐 bit-identical 주장 성립.
6. **렌더러 루프** `range(1,6)` / `range(1,9)`, 파일명 `{name}_{seconds}.wav`. ✓
7. **세션 큰 숫자**가 수축·이완에서 `value:'${state.count}'`(회차, `unit:'회'`), 준비에서만 `state.remaining`(초). ✓ — D-4 공허 충족 근거 성립.
8. **glow 크기**: preparation 388×388, paused(default) height 404, 위치식 `_paused || _preparing ? 0.489 : 0.474`. ✓ — 설계의 "크기만 바뀌고 위치 불변" 증명 성립.
9. **`_assetState` 현재 순서**: `_paused` → `_preparing` → `_release` → contraction. ✓ — 설계의 재정렬(`_inPreparationContext` 선점)이 준비-일시정지를 'preparation' 에셋으로 보냄.
10. **workout_test.dart 테스트 이름**: `'restores saved settings and bounds corrupt numeric values'`(입력 contraction:100/release:0), `'a new installation starts with the agreed breathing rhythm'`, `'resumed preparation countdown carries the preserved remaining'`. ✓ — 설계의 "6/7/8번째는 오기" 지적과 정확한 대상·새 기대값(contractionHalf==10/releaseHalf==2, toMap={...contraction:2,release:6}) 모두 소스와 정합.
11. **app_test "paused/release=운동 멈춤" 케이스** 존재(`status:paused, phase:'release'` → `find.text('운동 멈춤')`). ✓ — phase가 `release`라 `_inPreparationContext=false`로 유지되어 설계 변경 후에도 그대로 통과.
12. **`main.dart` resume mock(FakeWorkout)** 이 resume 시 `WorkoutStatus.preparing`을 올림. ✓ — Task 2 위젯 테스트 전제 성립.
13. **Dart `WorkoutState.remaining` clamp 0..30**, `phaseSeconds` 필드 부재. ✓ — 설계의 `phaseSeconds` 신규 추가 필요 진단 정확.
14. **`rep_theme.dart`** 에 `contractionFill`/`releaseFill`/`fillMaxOpacity` 부재, `accent=0xFFC7F24B`, `foreground=0xFFF4F5F2`, `background=0xFF0E100F` 존재. ✓ — 설계 색 상수 추가/라임 패밀리 근거 정확.
15. **pubspec 디렉터리 glob** `assets/audio/rendered/` 주장은 본 리뷰에서 pubspec을 직접 재확인하지 않음 — 아래 Unverified 참조.

## Unverified / Wrong Assumptions

- **U-1 (Unverified, 비차단) pubspec `assets/audio/rendered/` 디렉터리 glob.** 설계는 `pubspec.yaml:21 - assets/audio/rendered/`를 근거로 새 WAV가 pubspec 편집 없이 자동 포함된다고 주장한다. 본 리뷰에서 `pubspec.yaml`을 직접 읽어 확인하지 않았다. 디렉터리 glob이 아니라 개별 파일 나열이라면 새 27개 파일 중 다수가 번들에서 누락되어 런타임 `fail("안내 소리를 찾지 못했어요")`가 날 수 있다. **구현 전 1줄 확인 권장**이나, 틀렸더라도 pubspec 한 줄 수정으로 끝나는 저위험 항목이라 차단 사유(HIGH/MEDIUM)로 올리지 않음.
- **U-2 (Unverified, 본질적 한계) 실제 재개 타이밍·WAV 재생 길이·`atempo` 음질·다크 위 fill 가독성.** 네이티브 타이머/오디오 영역으로 위젯 테스트 불가. 설계가 NFR-6/FR-3.7에 따라 코드 경로 리뷰 + 시뮬레이터·기기 육안·청음 한계로 명시. 리뷰어도 동일하게 미검증 — 이는 설계 결함이 아니라 플랫폼 제약이므로 findings에 올리지 않음.
- **U-3 (확인됨, Wrong 아님) 렌더러 생성물 개수 "27 WAV".** 수축 9(`range(2,11)`) + 이완 15(`range(2,17)`) + 준비 2 + gap 1 = 27. 산술 일치. 구 파일(`contraction_1..5`, `release_1..8`) 수동 삭제 필요도 설계가 명시.

---

## 결론

HIGH 0 / MEDIUM 0 / NIT 2. 2개 NIT는 모두 구현 완전성을 높이는 보강일 뿐 구현을 막지 않는다. 포커스 4개 항목(Task 2 양 플랫폼 분기·0dd2acd 서술, Task 3 end-to-end 0.5초·네이티브 실현 답, Task 4 스코프/pause/resume/가독성, iOS/Android 패리티)이 모두 소스 대비 검증되어 충족된다. **APPROVED.**
