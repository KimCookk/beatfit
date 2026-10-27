# Implementation Plan — 설정 화면 스크롤 어포던스 (scroll affordance)

## 배경 / 탐색으로 확인한 사실

`lib/ui/settings_screen.dart`의 `RepSettingsScreen`는 `StatelessWidget`이며 레이아웃은:

```
Center > ConstrainedBox(maxWidth 560) > Column(stretch)
  ├─ Expanded( ListView(padding: fromLTRB(22, 80, 22, 20), children:[...]) )   // 스크롤 영역
  └─ Padding(fromLTRB(22,12,22,6)) > RepActionButton('운동 시작')               // 고정 푸터(이미 sticky)
```

- **"운동 시작" 버튼은 이미 스크롤 영역 밖 고정 푸터**다. 따라서 요청의 방향 (2) "버튼을 sticky로" 중 버튼 위치 자체는 이미 충족. 남은 실제 문제는 두 가지:
  1. 스크롤 콘텐츠가 더 있다는 **시각적 신호가 전혀 없음** (페이드/인디케이터 없음).
  2. 짧은 뷰포트(iPhone 17 Pro ~874pt, 기본 테스트 뷰포트 800×600)에서 `모드` 토글·종목 드롭다운·미리듣기가 **접힌 선 아래(below fold)** 로 내려가 고정 푸터 근처에서 잘려 보이고, 사용자가 드래그하기 전엔 존재를 인지 못함.
- 드롭다운은 항상 렌더되고 준비 모드에서는 `onChanged: null`로 비활성화된다(숨김이 아님). 리마인더 모드 선택 시 `onChange(settings.copyWith(mode: ...))`가 상위(`main.dart` `_change`)로 올라가 `setState`로 리빌드된다. 모드 전환은 `RepSettingsScreen` 밖의 상태라서, **드롭다운으로 자동 스크롤**하려면 화면이 상태를 갖고(didUpdateWidget에서 모드 변화 감지) 스크롤해야 한다.
- 테마 토큰: `RepTheme.background = 0xFF0E100F`, `panel = 0xFF1B1E1D`, `accent = 0xFFC7F24B`. 페이드는 background→투명.
- 기존 동작(스테퍼·시작순서·모드·드롭다운·미리듣기·운동시작)은 그대로 유지. 레이아웃/가시성만 개선.

**선택한 접근 (권장 조합 중 자연스럽고 과하지 않게):**
- (a) 고정 푸터는 유지(이미 있음). 스크롤 콘텐츠 하단 패딩을 페이드가 가리는 만큼 늘려 마지막 항목(미리듣기/에러)이 페이드·푸터에 안 묻히게 한다. — *이유: 구조 재설계 없이 가시성만 확보.*
- (b) 스크롤 영역 하단에 **은은한 그라데이션 페이드 오버레이**(background→투명, 높이 ~40pt)를 깔아 "더 있음"을 암시하고, **끝까지 스크롤하면 사라지게** 한다. `ScrollController` + `NotificationListener<ScrollNotification>`로 "하단 도달 여부"를 추적해 페이드 opacity를 0/1로 `AnimatedOpacity` 전환. 상단에도 선택적으로 동일 페이드를 넣어 스크롤 중 상단이 잘리는 느낌을 완화(과하지 않게, 하단 우선). — *이유: 요청의 핵심 어포던스. 끝 도달 시 소멸 조건까지 명시됨.*
- (c) 리마인더 모드로 전환될 때 드롭다운이 보이도록 `GlobalKey` + `Scrollable.ensureVisible`로 **부드럽게 스크롤**. 준비 모드로 돌아갈 땐 스크롤 강제하지 않음. — *이유: 리마인더 선택 시 드롭다운이 첫 화면에서 안 보이는 구체적 불만을 직접 해소.*

이를 위해 `RepSettingsScreen`을 **`StatefulWidget`으로 전환**한다(ScrollController·GlobalKey·didUpdateWidget 필요). 공개 API(생성자 파라미터)는 그대로 두어 `main.dart` 호출부와 기존 테스트는 변경 불필요.

**런타임 시각 검증 한계:** 이 저장소엔 스크린샷 캡처 도구가 없고 README "검증 상태"상 기기/시뮬레이터 캡처는 아직 수행 불가. 따라서 자동 검증은 **위젯 테스트(특정 뷰포트 크기)** 로 하고, 최종 페이드의 미적 완성도는 "구현 중 시뮬레이터/기기 캡처로 육안 확인 필요"로 남긴다(코더가 가능하면 `fvm flutter run`으로 확인).

---

## 구현 항목 (의존 순서)

- [x] 1. `RepSettingsScreen`을 `StatelessWidget` → `StatefulWidget`으로 전환하고 스크롤 인프라를 추가한다.
      `State`에 `final ScrollController _controller`를 만들고 `initState`에서 생성, `dispose`에서 `_controller.dispose()`. `ListView`에 `controller: _controller`를 연결. 드롭다운(또는 그 섹션 래퍼)에 `final GlobalKey _dropdownKey`를 붙인다. 생성자/필드(`settings, busy, preview, error, onChange, onStart, onPreview, onReload`)는 그대로 유지해 호출부·테스트 호환. 이 단계는 동작·모양 변화 없이 리팩터만.
      Files: `lib/ui/settings_screen.dart`
      Verify: `fvm flutter analyze` 무경고, `fvm flutter test test/reminder_mode_test.dart` 통과(모드 토글·드롭다운 테스트가 그대로 통과해야 리팩터 무해함이 증명됨).

- [x] 2. 스크롤 영역을 `Stack`으로 감싸고 하단(및 상단) 그라데이션 페이드 오버레이를 추가한다.
      `Expanded`의 child를 `Stack`으로: 바닥에 기존 `ListView`, 그 위 `Positioned`(bottom/left/right:0, height ~40)에 `IgnorePointer`로 감싼 페이드 — `DecoratedBox(gradient: LinearGradient(begin: bottomCenter, end: topCenter, colors: [RepTheme.background, RepTheme.background.withValues(alpha: 0)]))`. 페이드를 `AnimatedOpacity`(duration ~150ms)로 감싸 뒤 항목 4에서 토글. 상단 페이드도 동일 패턴으로 선택 추가(begin: topCenter). `IgnorePointer`로 터치 통과 보장(기존 탭 동작 불변). ListView `padding`의 bottom을 20 → 약 48(페이드 높이+여유)로 늘려 마지막 항목이 페이드에 묻히지 않게.
      Files: `lib/ui/settings_screen.dart`
      Verify: `fvm flutter analyze` 무경고, `fvm flutter test test/app_test.dart test/reminder_mode_test.dart` — 기존 통과 테스트는 계속 통과(단, 사전 실패 2건은 항목 6에서 다룸). `IgnorePointer` 덕에 탭 오프셋/히트테스트가 바뀌지 않아야 함.

- [x] 3. 스크롤 위치를 추적해 "콘텐츠가 더 있는지"를 상태로 노출한다.
      `State`에 `bool _atBottom = false`, `bool _atTop = true` 유지. `ListView`를 `NotificationListener<ScrollNotification>`로 감싸(또는 `_controller` 리스너로) `metrics.maxScrollExtent`, `pixels`, `atEdge`로 하단/상단 도달을 계산해 변경 시에만 `setState`. 스크롤 불가(콘텐츠가 뷰포트보다 짧음: `maxScrollExtent == 0`)일 땐 하단 페이드도 숨긴다. 첫 프레임 직후 측정 위해 `WidgetsBinding.instance.addPostFrameCallback`로 초기 상태 1회 계산.
      Files: `lib/ui/settings_screen.dart`
      Verify: `fvm flutter analyze` 무경고. 항목 4·7의 테스트에서 함께 검증.

- [x] 4. 페이드 가시성을 스크롤 상태에 바인딩한다.
      하단 페이드 `AnimatedOpacity.opacity = (!_atBottom && 스크롤가능) ? 1 : 0`, 상단 페이드 `= _atTop ? 0 : 1`. 끝까지 스크롤하면 하단 페이드가 사라지고, 위로 올리면 다시 나타난다.
      Files: `lib/ui/settings_screen.dart`
      Verify: 항목 7의 새 위젯 테스트(`fade hides at bottom`)로 자동 검증 — 짧은 뷰포트에서 초기 하단 페이드 존재 → 끝까지 스크롤 → 페이드 opacity 0 확인.

- [x] 5. 리마인더 모드로 전환 시 드롭다운이 보이도록 부드럽게 스크롤한다.
      `didUpdateWidget`에서 `oldWidget.settings.mode != widget.settings.mode && widget.settings.mode == WorkoutMode.reminder`이면 `addPostFrameCallback` 안에서 `_dropdownKey.currentContext`가 있을 때 `Scrollable.ensureVisible(context, duration: ~300ms, curve: Curves.easeOut, alignment: 1.0)` 호출(하단 정렬로 드롭다운이 푸터 위에 드러나게). 준비 모드로의 전환엔 스크롤하지 않음. `mounted`/`currentContext != null` 가드.
      Files: `lib/ui/settings_screen.dart`
      Verify: 항목 7의 새 위젯 테스트(`switching to reminder reveals the dropdown`)로 자동 검증 — 짧은 뷰포트에서 리마인더 탭 후 `pumpAndSettle`, 드롭다운이 뷰포트 안(보이는 영역)으로 들어왔는지 확인.

- [x] 6. 사전 존재하던 뷰포트 hit-test 실패 2건을 이번 가시성 개선으로 해소하거나, 불가하면 테스트를 올바른 방식으로 정정한다.
      `test/app_test.dart`의 실패 2건: (i) 'preview, start, interruption...' — 기본 800×600 뷰포트에서 `이완 먼저`가 접힌 선 아래라 `tapVisible`의 tap이 오프셋(528,540.5)에서 빗나가 `contractionFirst`가 `false`로 안 바뀜. (ii) 'audio failure returns to setup...' — 같은 레이아웃 원인의 연쇄로 에러 텍스트/탭이 어긋남. 먼저 항목 1~5 적용 후 이 두 테스트를 재실행해 저절로 통과하는지 확인한다. 통과 안 하면, 이 두 테스트의 `tapVisible`/`ensureVisible` 사용을 `reminder_mode_test.dart`의 검증된 패턴(`useTallViewport` + `ensureVisible` 후 `tap`, 또는 `warnIfMissed`가 아닌 실제 스크롤)으로 맞춰 **테스트 자체의 뷰포트/스크롤 처리를 정정**한다. 프로덕션 동작(앱 로직)은 바꾸지 않는다 — 실패는 테스트 하네스의 가시성 가정 문제이지 기능 버그가 아님을 근거로 한다.
      Files: `test/app_test.dart` (필요 시), `lib/ui/settings_screen.dart`(가시성 개선이 해결에 기여하면)
      Verify: `fvm flutter test test/app_test.dart` — 이전 실패 2건을 포함해 전부 통과.

- [x] 7. 새 위젯 테스트를 추가한다(프로젝트 기존 패턴 준수).
      `test/settings_scroll_test.dart` 신설(또는 `reminder_mode_test.dart`에 그룹 추가). `reminder_mode_test.dart`의 `FakeWorkout`·`tapVisible` 패턴을 재사용하되 **짧은 뷰포트**(예: `Size(390, 844)` devicePixelRatio 1, iPhone 17 Pro급)를 세팅. 커버:
      (1) `scrollable short viewport shows bottom fade, scrolled-to-end hides it` — 초기엔 하단 페이드 `AnimatedOpacity.opacity == 1`, `_controller.jumpTo(maxScrollExtent)` + `pumpAndSettle` 후 `== 0`.
      (2) `switching to reminder mode scrolls the exercise dropdown into view` — 리마인더 탭 후 `DropdownButton`의 글로벌 Rect가 뷰포트(및 고정 푸터 위) 안에 들어옴을 `tester.getRect`로 확인.
      (3) `tall viewport (no scroll) hides the bottom fade` — `Size(1200, 2400)`에서 하단 페이드 opacity 0(스크롤 불가라 어포던스 불필요).
      (4) (회귀) 준비·리마인더 양쪽에서 `운동 시작` 버튼이 항상 보이고 탭 가능(`tester.getRect`가 뷰포트 안).
      Files: `test/settings_scroll_test.dart`
      Verify: `fvm flutter test test/settings_scroll_test.dart` — 새 테스트 전부 통과.

- [x] 8. 작은 화면(iPhone SE급) + 큰 글씨 회귀 확인 및 전체 스위트 통과.
      기존 `app_test.dart`의 'small screen with large text can scroll to start without overflow'(320×568, textScale 1.6)가 여전히 통과하는지, 오버플로(노란 줄) 예외가 없는지(`tester.takeException() == null`) 확인. 페이드 Stack 추가로 레이아웃 오버플로가 생기지 않아야 함.
      Files: (수정 없음, 회귀 검증. 실패 시 `lib/ui/settings_screen.dart` 간격/패딩 미세 조정)
      Verify: `fvm flutter analyze` 무경고 + `fvm dart format lib test`(변경 파일 포맷) + `fvm flutter test` 전체 통과(사전 실패 2건 포함 0 실패).

---

## 검증 요약 (프로젝트 실제 명령)

- 포맷: `fvm dart format lib test`
- 정적분석: `fvm flutter analyze` (무경고)
- 테스트: `fvm flutter test` (전체), 개별: `fvm flutter test test/settings_scroll_test.dart`
- 런타임 육안(가능 시): `fvm flutter run` 으로 준비/리마인더 양쪽, iPhone SE급·Pro급에서 하단 페이드 등장·소멸과 드롭다운 자동 노출 확인. **환경상 캡처 불가하면 "기기/시뮬레이터 육안 확인 필요"로 남기고 위젯 테스트 결과로 대체.**

## 검증 결과 (first iteration — 실행 기록)

실행 환경: Flutter 3.44.4 (stable) / Dart 3.12.2, `fvm`.

- `fvm dart format lib test` — 통과 (포맷 변경 반영 후 재실행 시 0 changed).
- `fvm flutter analyze` — **No issues found!** (에러 0, 경고 0).
- `fvm flutter test` — **전체 25개 통과**. 사전에 실패하던 `app_test.dart`의 2건
  (`preview, start, interruption...`, `audio failure returns to setup...`)은
  테스트 하네스의 기본 800×600 뷰포트가 항목을 접힌 선 아래로 밀어 `ensureVisible`+`tap`이
  빗나가던 환경성 문제였고, `reminder_mode_test.dart`와 동일한 `useTallViewport` 패턴을
  두 테스트에 적용해 **해소**(프로덕션 로직은 불변). 오버플로/`takeException` 회귀 없음.
- 신규 `test/settings_scroll_test.dart` 4건 통과:
  1. 짧은 뷰포트(390×844, iPhone 17 Pro급)에서 초기 하단 페이드 opacity 1 / 상단 0,
     끝까지 스크롤하면 하단 0 / 상단 1.
  2. 큰 뷰포트(스크롤 불가)에서 상·하단 페이드 모두 opacity 0.
  3. 리마인더 모드로 전환 시 드롭다운이 뷰포트 안으로 스크롤됨.
  4. 준비·리마인더 양쪽에서 `운동 시작` 버튼이 화면 안에 있고 드롭다운이 버튼 위에 위치(가림 없음).

### iOS 시뮬레이터 (iPhone 17 Pro, 8E39496F-78DB-4BF8-9592-E3A4C56417D2)

- `fvm flutter run`으로 **빌드·설치·실행 성공** (Xcode build done, 앱 구동 확인). `project.pbxproj`에
  `SUPPORTED_PLATFORMS = iphoneos;` 라인 없음(시뮬레이터 빌드 가능).
- 스크린샷:
  - `scroll-affordance-preparation.png` — 첫 화면. 고정 라임 `운동 시작` 푸터, "모드" 토글이
    접힌 선 근처에 위치(그 아래 드롭다운/미리듣기는 페이드로 더 있음 암시).
  - `scroll-affordance-reminder.png` — 리마인더 전환 직후 자동 스크롤 결과. 종목 드롭다운("운동1")이
    푸터 위로 **드러나 보이고**, 상단 페이드가 켜져(상단 콘텐츠가 은은히 사라짐) 위에 더 있음을 암시.
- 참고: 시뮬레이터 좌표 탭 자동화 도구(idb)가 없어 토글 전환 자동화는 위젯 테스트로 보완함
  (계획의 fallback 지침대로). 리마인더 자동 스크롤/페이드/버튼 위치는 위젯 테스트로 고정 검증.

## 완료 게이트

리뷰어는 전체 diff + 각 항목 verify 결과를 검토하고 `verdict`가 `APPROVED`/`CHANGES_REQUESTED`인 JSON을
`/Users/kts/Desktop/TigerCompany/Project/rep_breath/.agents/tasks/scroll-affordance-review.json` 에 기록한다.

## 가정 / 공백

- "더 있음" 신호는 그라데이션 페이드로 충분하다고 판단(스크롤바 인디케이터는 다크테마에서 과해 보일 수 있어 미채택). 리뷰에서 인디케이터를 원하면 추가 가능.
- 상단 페이드는 선택 사항 — 하단 어포던스가 핵심. 과해 보이면 하단만 남긴다.
- 자동 스크롤 정렬은 `alignment: 1.0`(하단 정렬) 가정. 드롭다운+미리듣기가 함께 보이는 게 더 자연스러우면 코더가 미세 조정.
