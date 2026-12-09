# Google Play 출시 사전 조사 보고서 (비트핏 / rep_breath)

조사일: 2026-11-30 (시스템 날짜). 읽기 전용 조사이며 소스·설정은 수정하지 않았고 이 보고서만 생성했습니다.
표기: **[검증]** = 이번 조사에서 공식 문서를 직접 열람했거나 로컬 파일을 직접 확인함. **[미검증]** = 기억·추정이거나 열람하지 못함.

---

## 0. 요약 (먼저 읽기)

1. **Android 엔진은 "스텁 확장"이 아니라 신규 구현입니다.** 현재 Android는 `unsupported` 스냅샷 하나만 내보내고(`WorkoutService.kt`의 `RepAudio.start()`), 타이머·오디오·TTS·포그라운드 서비스가 전혀 없습니다. iOS `AppDelegate.swift`(1586줄)의 동작을 Kotlin으로 옮겨야 합니다. 채널 계약(Dart `lib/workout.dart`, `lib/session_plan.dart`)은 그대로 쓰므로 **Dart UI 변경은 거의 없습니다**.
2. **순수 로직(SessionTimeline, validatePlan, validatedSettings, 한국어 숫자 변환)은 Kotlin으로 줄 단위 이식**하고, **공유 JSON 테스트 벡터**로 Swift·Kotlin·Dart가 같은 기대값을 검증하게 하는 방식을 권장합니다. 현재 Dart 미러(`test/support/session_timeline.dart`, 92줄)는 시작 시퀀스와 비트 데드라인만 덮습니다. `due()`, `validatePlan`, `validatedSettings`, 리마인더 워치독은 Swift 테스트(`ios/RunnerTests/RunnerTests.swift`, 테스트 63개)에만 있습니다.
3. **가장 큰 위험은 실기기에서만 확인되는 것들**입니다. 화면 잠금 상태의 타이머 정확도, 제조사 배터리 정책(삼성·샤오미), 한국어 TTS 음성 유무, 블루투스 지연. 에뮬레이터로는 검증할 수 없습니다. **Android 실기기 보유 여부가 일정의 1순위 변수**입니다.
4. **Play 출시 관문**: (a) 개인 계정(2023-11-13 이후 생성)이면 **테스터 12명 이상이 14일 연속** 옵트인한 비공개 테스트 후에만 프로덕션 신청 가능 [검증]. (b) **targetSdk 36 이상 필수**(2026-08-31부터) — Flutter 3.44.4 기본값이 36이라 충족 [검증]. (c) **AAB 필수**, Play App Signing 사용 [검증]. (d) mediaPlayback 포그라운드 서비스 **선언 + 시연 영상** 필요 [검증]. (e) 개인정보 처리방침 URL, Data safety, 건강 앱 선언, 콘텐츠 등급 필요.
5. **발견한 레포 문제**: ① Android `applicationId`는 현재 `com.kts.beatfitapp`입니다(`android/app/build.gradle.kts`, 커밋 6029a4f). 이전 Crashlytics 보고서의 `io.github.kimcookk.repbreath`는 **더 이상 맞지 않습니다**. 첫 업로드 이후 변경 불가이므로 확정이 필요합니다. ② Android 스텁의 `loadSettings`/`saveSettings`에 **`runningCadence`가 없습니다**(러닝 케이던스가 Android에서 저장되지 않음). ③ `store/listing-ko.md`가 "개인정보를 수집하지 않아요"라고 써 있어 Crashlytics 추가 시 거짓이 됩니다. ④ 레포에 `.aab` 빌드·Play 업로드 경로가 없습니다(CI는 서명 APK → Firebase App Distribution).
6. **Crashlytics 재확인 결과**: 이전 보고서가 걱정한 AGP 9.3.1 "mapping_file_id 누락" 이슈(#8564)는 **2026-09-02에 종료**됐고 원인은 AGP 버그가 아니라 보고자가 구 KTX SDK(18.1.0)를 쓴 것이었습니다(최신 20.1.0으로 해결) [검증]. 관련 이슈 #8545(AGP 9.3 `optimization.enable` 사용 시 매핑 업로드 태스크 미등록)도 2026-09-17에 `completed`로 종료됐으나 수정 내용은 열람하지 못했습니다 [미검증]. 이 레포는 AGP 9.0.1 + 레거시 DSL이므로 해당 조합이 아닙니다. 그래도 빌드 후 실제 확인은 필요합니다.
7. **권장 순서**: 순수 코어 이식(+공유 벡터) → 엔진 상태머신 → 오디오/TTS → 서비스·알림·잠금화면 → Crashlytics(양 플랫폼) → 릴리스 빌드(AAB·서명·버전) → **실기기 검증** → Play 콘솔 설정 → 내부 테스트 → 비공개 테스트 14일 → 프로덕션. 최단 달력 기간은 개인 계정 기준 **구현·검증 약 3~4주 + 비공개 테스트 최소 14일 + 심사**입니다(§E).

---

## 1. 근거: 현재 코드 상태

### 1.1 Android 스텁 (직접 읽음)
| 파일 | 내용 |
|---|---|
| `android/app/src/main/kotlin/io/github/kimcookk/rep_breath/MainActivity.kt` (41줄) | `FlutterActivity`. `EventChannel("rep_breath/events")`, `MethodChannel("rep_breath/control")`에서 `loadSettings/saveSettings/start/pause/resume/stop/requestSnapshot`을 `RepAudio`로 전달. 포그라운드 서비스·권한 없음. |
| 같은 폴더 `WorkoutService.kt` (126줄) | 파일명과 달리 서비스가 아니라 `object RepAudio`. 설정을 SharedPreferences(`settings`)에 저장(키 `beatIntervalTenths`, `phaseBeatCounts` JSON 등). `start()`는 `state="unsupported"`, 메시지 "iOS 전용 기능이에요…"를 1회 emit. `pause/resume/stop`은 `stopped` emit. |
| `AndroidManifest.xml` | 권한 0개, 서비스 선언 0개, `<queries>`는 PROCESS_TEXT뿐, 라벨 `비트핏`, `launchMode=singleTop`. |
| `android/app/build.gradle.kts` | `namespace=io.github.kimcookk.rep_breath`, **`applicationId=com.kts.beatfitapp`**, `minSdk=26`, `targetSdk/compileSdk=flutter.*`(Flutter 3.44.4에서 모두 **36** [검증: `FlutterExtension.kt`]), 서명은 환경변수(`ANDROID_KEYSTORE_PATH` 등), release 빌드는 키스토어 없으면 실패. |
| `android/settings.gradle.kts`, `gradle-wrapper.properties` | AGP 9.0.1, Kotlin 2.3.20, Gradle 9.1.0. `gradle.properties`: `android.newDsl=false`, `android.builtInKotlin=false`. |

스텁의 설정 코드는 iOS와 어긋납니다: `runningCadence` 없음, 기본 `exerciseId`가 `"chestPress"`(iOS는 `""`), 간격 저장 방식이 tenths 정수. **엔진 이식 시 `validatedSettings` 이식본으로 통째로 교체**해야 합니다.

### 1.2 채널 계약 (Dart 쪽이 요구하는 것)
출처: `lib/workout.dart`, `lib/session_plan.dart`.

| 항목 | 요구 |
|---|---|
| 채널 | `MethodChannel('rep_breath/control')`, `EventChannel('rep_breath/events')` |
| 메서드 | `loadSettings`(→ Map), `saveSettings`(Map), `start({'plan': Map})`, `pause`, `resume`, `stop`, `requestSnapshot` |
| 이벤트 | `SessionSnapshot.fromMap`이 읽는 Map. 키: `state`, `repCount`, `currentPhaseId`, `currentPhaseLabel`, `currentPhaseType`, `transitionType`, `countdownRemaining`, `currentBeat`, `beatTotal`, `beatIntervalMs`, `phaseDurationMs`, `phaseRemainingMs`, `phaseStartedAtMs`, `phaseEndsAtMs`(epoch ms), `isPreview`, `message`, `reminderCueIndex`, `reminderCueCount`, `reminderCueText`. 모든 선택 키는 누락 시 0/null로 디코드됨. |
| 상태 이름 | `idle, reminder, transition, countdown, breathingPreparation, firstPhase, secondPhase, repCompleted, paused, stopped, completed, error, unsupported` |
| 오류 | EventChannel `onError` → Dart가 고정 한국어 메시지의 `error` 스냅샷으로 변환(`lib/workout.dart`) |
| 플랜 | `beatIntervalSeconds, countdownSeconds, transitionIntervalSeconds, breathingCueEnabled, reminderEnabled, reminderMessages[], isPreview, phases[{id,type,displayName,beatCount,breathingCue,metronomeTickSource,completesRep}]` |
| 설정 | `exerciseId, beatIntervalSeconds, phaseBeatCounts{id:[2~3개]}, countdownSeconds, reminderEnabled, breathingCueEnabled, runningCadence` |

---

## (A) Android 엔진 범위

### A.1 기능 동등성 매트릭스

iOS 근거는 `ios/Runner/AppDelegate.swift`의 심볼입니다.

| # | iOS 동작 (심볼) | Android 대응 API/설계 | 난이도 | 실기기 검증 필요 |
|---|---|---|---|---|
| 1 | **시작 흐름**: 리마인더 → 1초 전환 → 카운트다운 → 1초 전환 → 운동. 리마인더 OFF면 리마인더·첫 전환 없음. 카운트다운 0이면 카운트다운과 그 앞 전환 없음. 미리듣기는 단계 없음 (`SessionTimeline.startSequence`) | 순수 함수 그대로 Kotlin 이식. 같은 입력/출력 표를 공유 벡터로 고정 (TC3/TC4/TC5/TC7/preview) | S | 아니오 |
| 2 | **세그먼트 위상 시계**: 위상 길이 = beatIntervalMs × beatCount, 0.5초 등 서브초 값 포함, 정수 ms (`phaseDurationMs`, `validatePlan`의 0.2~5.0초 clamp) | 동일 산술. 시계는 `System.nanoTime()`(단조 시계, DispatchTime uptime과 같은 의미: 절전 구간 불포함). 이식 대상: `Segment`, `ClockCursor`, `due()`, `nextDeadline()`, `nextAnchor()`(250ms 재앵커), `beatIndex()` | M | 예 (정확도) |
| 3 | **비트당 메트로놈 틱 1회**, 위상 진입 시 beat 0 틱 + 이후 `.beat(k)`마다 (`MetronomePlayer.tick`, `enterPhase`, `handleBeat`) | `SoundPool`에 `tick_active`, `tick_return` 사전 로드, `play(id, 1,1,1,0,1f)`. 틱 음원 길이 0.2초(17,684B ÷ 88,200B/s)라 0.5초 간격에서도 겹치지 않음 | M | 예 (지연·지터) |
| 4 | **호흡 큐 1회 재생**, hold/none은 무음, 시간 계산에 불참 (`BreathingCuePlayer`, `breathingCueShouldFire`) | `SoundPool`에 `inhale`, `exhale`(각 0.9초) 로드. 큐는 틱과 겹쳐 재생되므로 `maxStreams ≥ 4` | S | 예 |
| 5 | **스쿼트 breathingPreparation 위상은 틱 소스가 빈 문자열** → 무음 no-op (`metronomeTickSource == ""`, `AssetLoader.url` guard) | 빈 키/미등록 키는 조용히 건너뜀(비치명). 호흡 큐만 재생 | S | 아니오 |
| 6 | **횟수·카운트다운 음성(한국어)**: 카운트다운은 한자어 수("오 사 삼 이 일"), 횟수는 순우리말 1~20("하나…스물") 후 한자어 폴백 (`VoiceGuide.sinoKorean/ordinal`) | 변환 함수는 순수 로직이라 줄 단위 이식 + 벡터. 발화는 `TextToSpeech.speak(text, QUEUE_FLUSH, …)`(iOS도 `stopSpeaking(.immediate)` 후 speak) | S(변환) / M(TTS) | 예 |
| 7 | **리마인더 큐 순서 발화, 큐 사이 0.8초 간격, 마지막 큐만 간격 없음** (`reminderCueGapSeconds`, `ReminderSpeaker.play`) | 큐마다 `speak(..., QUEUE_ADD, utteranceId)`, 큐 사이에 `playSilentUtterance(800ms, QUEUE_ADD, id)` 삽입(또는 엔진 스레드 지연). 마지막 큐 뒤엔 없음 | M | 예 |
| 8 | **리마인더 단계 완료 = 마지막 발화의 실제 완료 콜백**, 시간 추정 금지 (`ReminderSpeaker.didFinish`) | `UtteranceProgressListener.onDone(마지막 id)`. 콜백은 바인더 스레드이므로 엔진 스레드로 post. `StageTicket(generation, segment)`로 오래된 콜백 무시 (`acceptsReminderCallback` 이식) | M | 예 |
| 9 | **워치독**: 진행 없음 30초(stall) / 절대 상한 300초(ceiling), 1초 하트비트에서 점검 (`reminderStalled`, `reminderCeilingMs`) | 동일 상수·함수 이식. 진행 신호는 `onStart`, `onRangeStart`(API 26+, minSdk 26과 일치), `onDone`(마지막 아닌 큐) | S | 예 |
| 10 | **일시정지**: 현재 위치 동결, 오디오 전부 정리, `paused` emit (`pause()`, `PhaseClock.freeze`) | `freeze()` 이식(beatIndex, remainingMs). 틱·큐·TTS 정지, 위상 시계 취소. 서비스는 포그라운드로 유지(잠금화면에서 재개 가능하도록) | M | 예 |
| 11 | **재개**: 위상은 같은 비트부터 재시작, **beat 0 재개 시 호흡 큐 재생**, 카운트다운은 남은 초부터, 리마인더는 처음 큐부터, 전환은 전체 1초 다시 (`resume()`, `rewound`) | 동일 로직 이식 | M | 예 |
| 12 | **정지: 어느 상태에서든 즉시 총정리** (`stopEverything`) | generation/segmentToken 증가, 시계 취소, TTS `stop()`, SoundPool `autoPause/stop`, 서비스 `stopForeground`, 웨이크락 해제, 오디오 포커스 해제 | S | 예 |
| 13 | **requestSnapshot / onListen 재전송**: 포그라운드 복귀 시 재동기화 (`emitCurrentSnapshot`) | 엔진을 프로세스 싱글턴으로 두고 `onListen`/`requestSnapshot`에서 현재 스냅샷 재전송(현 스텁의 패턴과 동일). 액티비티가 재생성돼도 상태 유지 | S | 예 |
| 14 | **스냅샷 필드**: 위상 상태에서만 `phaseStartedAtMs/EndsAtMs`는 epoch ms, 일시정지 중엔 동결된 남은 시간과 epoch 0, 그 외 0 (`emit()`) | `System.currentTimeMillis()` + (단조 시계 델타). `emit()` 로직 그대로. 단 EventChannel `success`는 **메인 스레드에서만** 호출 | M | 아니오 |
| 15 | **설정 검증·마이그레이션** `validatedSettings`: 간격 tenths 5..20, 카운트다운 0..15, 케이던스 100..220(기본 170), `phaseBeatCounts` 키≤64자/≤32개/값 2~3개 각 1..5, NaN/거대값 안전 | 줄 단위 이식. 저장은 SharedPreferences에 `workoutConfig` JSON 1개로 통째 저장(iOS의 `UserDefaults["workoutConfig"]`와 동일). 이전 스텁 키는 읽지 않음(Android는 스토어에 나간 적 없음) | S | 아니오 |
| 16 | **플랜 검증** `validatePlan`: 간격 0.2~5.0초 clamp, beatCount ≥1 → 상한 16, 카운트다운 상한 60, 전환 0.2~3.0초, 리마인더 ≤8개/각 ≤120자(거부, 자르지 않음), Bool≠숫자 | 줄 단위 이식. 유의: Swift는 `NSNumber`로 Bool/숫자를 구분하지만 Kotlin은 `Boolean`/`Number` 타입 검사로 구분(StandardMessageCodec이 둘을 구분해 전달) | M | 아니오 |
| 17 | **인터럽션**: 시작(began) → pause, **종료 시 자동 재개 없음**. 경로 변경 oldDeviceUnavailable → pause. mediaServicesWereReset → error (`init` 옵저버) | `AudioFocusRequest` 리스너: `LOSS`/`LOSS_TRANSIENT` → pause, `GAIN` 시 재개 안 함. `AudioManager.ACTION_AUDIO_BECOMING_NOISY` 브로드캐스트 → pause. TTS 엔진 서비스 종료·`onError` → 워치독 또는 error | M | 예 |
| 18 | **ko-KR 음성 가드**: 시작 전에 확인, 없으면 error "기기 설정에서 한국어 음성 데이터를 확인해주세요." (`hasKoreanVoice`) | `TextToSpeech` 초기화는 비동기(`OnInitListener`) → 서비스/엔진 생성 시 미리 초기화. `isLanguageAvailable(Locale.KOREA) >= LANG_AVAILABLE`(MISSING_DATA/NOT_SUPPORTED면 실패). **Android 11+는 매니페스트 `<queries>`에 `android.intent.action.TTS_SERVICE` 선언 필요** [검증: developer.android.com TextToSpeech 문서]. 선택: `ACTION_INSTALL_TTS_DATA` 안내 | M | 예 (기기별) |
| 19 | **unsupported / error**: `unsupported`는 Android 스텁 전용 상태. `error`는 고정 한국어 메시지 | Android에서 `unsupported`는 더 이상 emit하지 않음. Dart의 `unsupported` UI 카드(`lib/ui/session_screen.dart`)는 남겨도 무해. error 문구는 iOS와 동일 문자열 재사용 | S | 아니오 |
| 20 | **백그라운드/화면 잠금 유지**: 무음 반복 재생 keep-alive + `UIBackgroundModes: audio` (`PhaseClock.startKeepAlive`) | **keep-alive 불필요.** 대신 `mediaPlayback` 타입 포그라운드 서비스 + `PARTIAL_WAKE_LOCK` | M | 예 (핵심 위험) |
| 21 | **원격 명령/잠금화면 컨트롤**: play/pause/stop, NowPlaying 제목 "비트핏" (`MPRemoteCommandCenter`, `updateNowPlaying`) | `android.media.session.MediaSession` + `Notification.MediaStyle`, 알림 액션 3개(일시정지/재개/정지)는 서비스로 가는 `PendingIntent`. AndroidX/Media3를 추가하지 않고 플랫폼 API만 사용(의존성 0 유지) | M | 예 |
| 22 | **다른 앱 소리와 함께 재생** (`mixWithOthers`) | 아래 A.4 오디오 포커스 결정 참고 | — | 예 |

### A.2 Android 전용 구성요소

| 영역 | 사용할 API | 필수 설정 |
|---|---|---|
| 포그라운드 서비스 | `Service` + `startForeground(id, notification, FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)` | 매니페스트 `<service android:foregroundServiceType="mediaPlayback" android:exported="false">`, 권한 `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK` [검증: developer.android.com FGS types]. 런타임 선행 조건 없음 [검증]. |
| 알림 | `NotificationChannel`(낮은 중요도, 소리 없음) | **`POST_NOTIFICATIONS`(Android 13+)**: 포그라운드 서비스 시작에 권한이 필요하진 않지만 알림이 드로어에 보이려면 필요. 거부해도 작업 관리자에서 FGS는 보임 [검증]. 미디어 세션 알림은 이 권한 예외 항목에 들어감 [검증]. 권한 요청은 첫 `start` 직전 또는 첫 실행 시 한 번, **거부해도 세션은 진행**(새 규칙·오류 추가 안 함). |
| 오디오 포커스 | `AudioFocusRequest` (`USAGE_MEDIA`) | 아래 A.4 |
| TTS | `TextToSpeech`, `UtteranceProgressListener`, `setAudioAttributes(USAGE_MEDIA)` | `<queries>` TTS_SERVICE. TTS 엔진이 없는 기기(구글 TTS 미설치 중국향 등)는 가드에서 error. |
| 효과음 | `SoundPool` (`AudioAttributes.USAGE_MEDIA`) | 에셋 로드: `FlutterLoader.getLookupKeyForAsset("assets/audio/rendered/x.wav")` → `AssetManager.openFd`. WAV는 AAPT2 기본 비압축 확장자라 `openFd`가 동작할 것으로 예상 [미검증, 빌드로 확인]. 대안: 시작 시 PCM을 `AudioTrack(MODE_STATIC)`로 로드. |
| 타이머 | 전용 `HandlerThread("rep_breath.engine")` + `Handler.postAtTime(uptimeMillis)` | `System.nanoTime()` 기준 `due()` 호출, 오버슈트는 `nextAnchor`로 흡수(iOS와 동일 250ms 임계). ms 해상도라 iOS의 2ms leeway와 동급. 서브ms 필요 시 `LockSupport.parkNanos` 루프로 교체 가능. |
| 웨이크락 | `PowerManager.PARTIAL_WAKE_LOCK`(세션 시작~정지) | `WAKE_LOCK` 권한. Play Android vitals에 "과도한 부분 웨이크락" 지표가 있음(기준값은 기억상 24시간 중 2시간, [미검증]). 러닝 세션이 2시간을 넘길 가능성은 낮지만 정지/일시정지 시 반드시 해제. |
| 메인 스레드 | `Handler(Looper.getMainLooper())` | `EventChannel.EventSink.success`는 메인 스레드에서만 호출. 엔진 스레드 → 메인 post. |
| 태스크 제거 | `Service.onTaskRemoved` | 기본안: 최근 앱에서 스와이프 시 세션 정지(iOS의 강제 종료와 동일하게 소리가 남지 않게). §D 결정사항 |

### A.3 오디오 에셋 사용 가능 여부 [검증: `file` 명령, 파일 크기]

`assets/audio/rendered/`에 4개: `tick_active.wav`, `tick_return.wav`(각 17,684B), `inhale.wav`, `exhale.wav`(각 79,424B). 모두 **RIFF PCM 16-bit mono 44,100Hz WAV**.
- Android `SoundPool`/`AudioTrack`/`MediaPlayer`가 그대로 디코드합니다. **변환 불필요.** iOS와 같은 파일을 공유하고 `pubspec.yaml`의 `assets/audio/rendered/` 선언을 그대로 씁니다.
- 길이: 틱 ≈ 0.2초, 호흡 ≈ 0.9초. 최소 간격 0.5초(러닝 케이던스 180spm → 0.667초)에서 틱끼리 겹치지 않음. 호흡 큐는 다음 틱과 겹치므로 다중 스트림 필요.
- 지연: `SoundPool`은 짧은 클립에 일반적으로 쓰이지만 기기별 출력 지연은 편차가 있고(수십 ms) 블루투스 A2DP는 약 100~250ms가 **일정하게** 추가됩니다 [일반 지식, 미검증]. 타이머가 데드라인에 호출하므로 문제는 지터(변동)이며, 일정한 오프셋은 사용자가 체감하기 어렵습니다. **먼저 `SoundPool`로 구현하고 실기기에서 틱 간격 지터를 측정**한 뒤, 불충분하면 `AudioTrack(MODE_STATIC, PERFORMANCE_MODE_LOW_LATENCY)`로 바꿉니다. **Oboe/NDK는 쓰지 않는 것을 권장**합니다(네이티브 라이브러리를 추가하면 16KB 페이지 정렬 책임이 생김).
- 틱·큐를 `SoundPool`에 올린 뒤 발화(TTS)와 겹치는 구간의 믹싱은 시스템이 처리합니다.

### A.4 오디오 포커스 설계 결정 (iOS `mixWithOthers`와의 차이)

iOS는 `.playback + .mixWithOthers`로 음악을 끊지 않습니다. Android에는 정확히 같은 개념이 없습니다.

| 선택지 | 장점 | 단점 |
|---|---|---|
| (a) 세션 내내 `AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK` 보유 (**권장**) | 전화·알람 등 인터럽션을 `onAudioFocusChange`로 받아 "pause, 자동 재개 없음"을 구현 가능. README도 "다른 음악의 음량을 낮출 수 있습니다"라고 이미 안내 | 30분 내내 음악이 작아질 수 있음(앱에 따라 일시정지) |
| (b) 포커스 요청 안 함 (iOS 믹스와 가장 가깝다) | 음악 영향 없음 | 전화·다른 앱 포커스 변화를 알 수 없어 인터럽션 정책 구현 불가(전화 수신 감지는 `READ_PHONE_STATE` 같은 권한이 필요) |

`LOSS_TRANSIENT_CAN_DUCK`(다른 앱이 우리에게 "작게" 요청)은 무시하고 계속 재생합니다(명세가 없으므로 오류·정지를 새로 만들지 않는 해석).

### A.5 Doze·배터리 최적화·OEM

- 포그라운드 서비스 + 웨이크락이 있으면 CPU가 유지되어 타이머가 돕니다. Doze는 기기가 정지·화면 꺼짐·미충전일 때 진입하는데 운동 중에는 기기가 움직여 진입하기 어렵습니다. [일반 지식, 미검증]
- 삼성: One UI 6.0(Android 14)부터 FGS가 정상 동작하도록 보장하겠다고 공식 입장을 밝혔고, 과거(Android 11)에는 FGS 웨이크락을 막는 기본 설정이 있었음 [검증: dontkillmyapp.com/samsung, 2024-07 업데이트 문구]. 따라서 **Android 11~13 삼성 기기가 최악 케이스**입니다. 샤오미(MIUI/HyperOS)는 이번에 열람하지 못했습니다 [미검증].
- `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 권한 직접 요청은 Play 정책 위반 소지가 있다고 알려져 있으므로 쓰지 않고 [미검증, 정책 문구 이번에 열람 안 함], 필요하면 설정 화면으로 보내는 인텐트(`ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS`)와 안내 문구만 제공합니다. 첫 출시에는 생략하고 실기기 테스트 결과에 따라 결정.

### A.6 순수 로직 이식과 테스트 동등성

**권장: 줄 단위 이식 + 공유 테스트 벡터.**

| 대상 | iOS 위치 | Kotlin 위치(제안) | 비고 |
|---|---|---|---|
| `SessionTimeline` 전부 (`startSequence`, `phaseDurationMs`, `beatDeadlines`, `deltaNs`, `nextDeadline`, `due`, `nextAnchor`, `beatIndex`, `validatePlan`, `validatedSettings`, `breathingCueShouldFire`, `acceptsReminderCallback`, `reminderStalled`, 상수) | `AppDelegate.swift` 140–460행 | `android/.../engine/SessionTimeline.kt` (Android import 0, `Map<String, Any?>` 입력) | Swift `UInt64` ns → Kotlin `Long`(음수 불가 영역은 `ULong` 쓰지 말고 `Long` + 포화 연산). 오버플로 방어(`plus`, `deltaNs`) 동작을 벡터로 고정. |
| `ReminderSpeaker` 상태 추적 | 463–545행 | `ReminderSpeaker.kt` + `ReminderSpeechOutput` 인터페이스 | iOS도 이 부분을 가짜 출력으로 테스트함(`testPlaysAllMessagesInOrderWithOneFlush` 등). 같은 구조로 JVM 테스트 가능. |
| `VoiceGuide.sinoKorean/ordinal` | 1526행 근처 | `KoreanNumbers.kt` | 입력 1..200 등 벡터. |
| 엔진 상태머신 | `WorkoutEngine` (private, XCTest 없음) | `WorkoutEngine.kt` + 주입 인터페이스(`Clock`, `TickPlayer`, `CuePlayer`, `Voice`, `Emitter`) | iOS는 엔진이 `private`라 단위 테스트가 없음. Android는 **인터페이스 주입으로 JVM 테스트를 새로 확보**하는 것이 이득. |

**공유 벡터 제안**: `test/vectors/engine_vectors.json`(경로 제안) 한 파일에 `{name, fn, input, expected}`를 두고 (1) Dart `flutter test`, (2) Swift XCTest, (3) Kotlin JUnit(`android/app/src/test`)이 같은 파일을 읽습니다. 현재 Dart 미러가 다루지 않는 `due`, `validatePlan`, `validatedSettings`는 **Dart 미러를 새로 만들지 말고** Swift·Kotlin만 같은 JSON을 읽게 하는 편이 비용이 낮습니다(Dart는 스냅샷 렌더링만 하므로 Dart에 로직을 복제할 이유가 없음). 시작 시퀀스·비트 데드라인은 기존 Dart 미러가 이미 있으니 벡터에 포함해 3자 동치를 확보합니다.
- 현재 CI(`check.yml`)는 `flutter build apk --debug`만 합니다. JUnit을 돌리려면 `android/app/build.gradle.kts`에 `testImplementation("junit:junit:4.13.2")`와 CI 스텝 `cd android && ./gradlew :app:testDebugUnitTest`가 필요합니다. 순수 코어는 `org.json`을 쓰지 않으므로 JVM 테스트에서 안드로이드 스텁 문제가 없습니다(설정 JSON 직렬화는 SharedPreferences 래퍼에만 둠).
- `validatePlan`의 Swift `Character` 개수(≤120)와 Dart UTF-16 길이 비교 주석(`messages()` 설명)에 주의: Kotlin은 `String.length`(UTF-16)와 코드포인트 수가 다르므로 **Swift와 같은 "문자 수" 의미**를 맞추려면 `codePointCount`(또는 grapheme 단위) 선택을 벡터로 못 박아야 합니다. 한글만 쓰는 현 카탈로그에서는 차이가 없습니다.

### A.7 권장 아키텍처

```
MainActivity (FlutterActivity)
  └─ ControlChannel / EventChannel 등록, 엔진 싱글턴에 위임      (메인 스레드)
WorkoutEngineHost  (object, 프로세스 싱글턴)                      ← 액티비티 재생성에도 상태 유지
  ├─ HandlerThread "engine"  : 모든 상태·타이머·검증을 이 스레드가 소유
  ├─ WorkoutEngine           : 상태머신 (iOS WorkoutEngine 대응), 순수 Kotlin + 주입 인터페이스
  ├─ PhaseClock              : 세그먼트 1개 + 원샷 Handler 타이머 (iOS PhaseClock 대응, keep-alive 없음)
  ├─ SessionTimeline.kt      : 순수 함수 (검증·due·시퀀스)
  ├─ ReminderSpeaker.kt      : 순수 추적 (+ ReminderSpeechOutput)
  ├─ VoiceGuide              : TextToSpeech + UtteranceProgressListener → 엔진 스레드 post
  ├─ SoundBank               : SoundPool (틱 2 + 큐 2), 로드 실패는 조용히 건너뜀
  ├─ FocusController         : AudioFocusRequest, BECOMING_NOISY 수신기
  └─ SettingsStore           : SharedPreferences("workoutConfig" JSON) + validatedSettings
WorkoutService (Service, foregroundServiceType=mediaPlayback)
  ├─ 알림 + MediaSession + 웨이크락 수명 관리 (엔진 상태 변화 리스너로 갱신)
  └─ 알림 액션 PendingIntent → 엔진.pause/resume/stop
```

스레딩 규칙(iOS §4.2.1과 동일한 원칙):
1. 엔진 상태는 **엔진 HandlerThread 하나에서만** 읽고 씁니다. iOS처럼 메인에서 돌리지 않는 이유: Flutter의 플랫폼 스레드가 Android 메인 스레드라서 UI 작업이 타이머를 늦출 수 있음.
2. MethodChannel 핸들러는 즉시 `result.success(null)`을 반환하고 작업을 엔진 스레드에 post(채널 호출이 블록되지 않게).
3. TTS·오디오 포커스 콜백은 다른 스레드에서 오므로 **엔진 스레드로 재전달**하고, `generation/segmentToken` 티켓으로 오래된 콜백을 버립니다.
4. 스냅샷 emit은 엔진 스레드에서 만들고 메인 Handler로 `EventSink.success`.
5. 세션 시작은 `startForegroundService` → 서비스 `onStartCommand`에서 5초 이내 `startForeground`. 시작은 사용자의 탭에서 오므로 백그라운드 FGS 시작 제한에 걸리지 않음 [Android 12+ 규칙, 일반 지식].

### A.8 작업 분해 (커밋 단위, 상대 크기)

S ≈ 반나절, M ≈ 1~2일, L ≈ 3일 이상(에이전트 보조 개발 기준 대략치).

| # | 커밋 단위 | 크기 | 선행 | 실기기 필요 |
|---|---|---|---|---|
| E0 | **준비**: `applicationId` 확정, 매니페스트 권한·`queries` 추가, `testImplementation junit`, CI에 `:app:testDebugUnitTest` 추가, 공유 벡터 JSON 초안 | S | — | 아니오 |
| E1 | **순수 코어 이식**: `SessionTimeline.kt`(전부), `KoreanNumbers.kt`, 공유 벡터 + JUnit, Swift XCTest가 같은 JSON 소비하도록 추가 | M | E0 | 아니오 |
| E2 | **설정 저장**: `SettingsStore` + `validatedSettings`, `runningCadence` 포함, 스텁의 기존 설정 코드 삭제 | S | E1 | 아니오 |
| E3 | **엔진 상태머신 + PhaseClock**(오디오 없이 가짜 출력으로): start/pause/resume/stop/requestSnapshot, 스냅샷 emit, 미리듣기·리마인더 OFF·카운트다운 0 규칙, JVM 테스트 | L | E1 | 아니오(논리), 타이밍은 예 |
| E4 | **SoundBank**(틱·큐 재생) + 에셋 로딩 + 정지 정리 | M | E3 | 예 |
| E5 | **VoiceGuide + ReminderSpeaker**: TTS 초기화, ko-KR 가드, 카운트다운/횟수 발화, 리마인더 큐·간격·마지막 큐 완료 콜백·워치독 연결 | M | E3 | 예 |
| E6 | **서비스·알림·MediaSession·웨이크락**: 포그라운드 서비스, 알림 채널, 잠금화면/알림 액션, 알림 권한 요청, `onTaskRemoved` | M | E3, E4, E5 | 예 |
| E7 | **인터럽션**: 오디오 포커스 리스너, BECOMING_NOISY, TTS 엔진 오류 매핑, error 문구 | S | E6 | 예 |
| E8 | **Dart/문서 정리**: README의 구식 문구(영어 음성·"기기의 영어 음성 합성"·"Android 최소 API 26" 등 현재 한국어 음성 앱과 불일치) 정리, Android 안내 문구, `unsupported` 카드 처리 | S | E7 | 아니오 |
| R1 | **릴리스 빌드**: AAB, 업로드 키 서명, 버전 코드 정책, R8 확인, 16KB·64비트 점검 (B 참조) | M | E0 | 아니오 |
| R2 | **Crashlytics**(Android+iOS+Dart, C 참조) | M | E3 이후 | 부분 |
| R3 | **Play 업로드 자동화**(선택, 첫 출시 후) | S~M | R1 | 아니오 |

### A.9 가장 위험한 가정

| 위험 | 이유 | 확인 방법 |
|---|---|---|
| 화면 잠금 중 타이머 정확도 | 웨이크락·FGS로 CPU는 유지되지만 제조사별로 스로틀될 수 있음 | 실기기에서 30분 세션, 화면 꺼짐, 틱 간격 지터를 `adb logcat`의 엔진 로그 타임스탬프로 측정 |
| OEM 배터리 킬러(삼성 Android 11~13, 샤오미) | 앱 슬립·FGS 웨이크락 제한 사례 [검증: dontkillmyapp] | 소유 기기 + (가능하면) 다른 제조사 기기 1대 |
| **한국어 TTS 음성** 없는 기기 | 구글 TTS가 없거나 한국어 데이터 미설치면 시작 불가(iOS 가드와 동일 정책이지만 Android는 기기 편차가 훨씬 큼) | 에뮬레이터 + 한국어 데이터 삭제 상태 재현, 삼성 TTS vs 구글 TTS 전환 |
| 블루투스 지연 | 이어폰 연결 시 틱이 100~250ms 늦게 들림. 호흡 큐·음성과의 상대 지연도 달라질 수 있음 | 블루투스 이어폰 실측 |
| TTS `onDone` 누락 | 일부 엔진에서 콜백이 안 오는 사례가 있음(iOS와 같은 워치독이 보호) | 워치독 로그, 일부러 TTS 앱을 강제 종료해 재현 |
| 알림 권한 거부 | 알림이 안 보이면 사용자가 서비스를 인지 못 함. 동작은 유지 | Android 13+ 실기기에서 거부 시나리오 |
| 에셋 `openFd` 가능 여부 | 압축 저장되면 실패 | 첫 빌드에서 확인 |
| `SoundPool` 지터 | 기기별 편차 | 실측 후 `AudioTrack` 전환 |

---

## (B) Google Play 출시 요건 (공식 문서 기준, 조사일 2026-11-30)

| 항목 | 내용 | 출처 / 검증 |
|---|---|---|
| **개발자 계정** | 가입비 **US$25 일회성**, 18세 이상, 신분 확인 필요(정부 ID·카드가 법적 이름과 일치해야 함). 유형은 **개인/조직** | https://support.google.com/googleplay/android-developer/answer/6112435 [검증] |
| **신규 개인 계정 테스트 요건** | 2023-11-13 이후 생성된 개인 계정은 **비공개(closed) 테스트에서 테스터 12명 이상이 14일 연속 옵트인**해야 프로덕션 신청 가능. 신청 시 테스트·앱·준비도 질문에 답함. 같은 문서 목차에 개인 계정 전용 "기기 인증 요건" 단계가 있으나 세부 내용은 추출하지 못함 | https://support.google.com/googleplay/android-developer/answer/14151465 [검증, 기기 인증 세부는 미검증] |
| 내부 테스트 | 요건 없음, 앱 설정 완료 전에도 가능, 빌드가 수 초 내 제공 | 위와 동일 [검증] |
| **targetSdk** | 2026-08-31부터 신규 앱·업데이트 모두 **Android 16(API 36) 이상** 필요. 연장 신청 시 2026-11-01까지 | https://support.google.com/googleplay/android-developer/answer/11926878 [검증]. 이 앱은 Flutter 3.44.4의 `targetSdkVersion = 36` 사용 [검증: `~/fvm/versions/3.44.4/.../FlutterExtension.kt`] → **충족** |
| **64비트·16KB** | API 35 이상을 타깃하는 앱은 64비트 기기에서 **16KB 페이지 지원 필수**. 지원하지 않는 업데이트는 **2027-02-01부터 릴리스 불가**(페이지 기재) | https://developer.android.com/guide/practices/page-sizes [검증] |
| 이 앱의 네이티브 라이브러리 | 직접 만든 NDK 코드 없음(이전 보고서에서 확인). Flutter 엔진 `libflutter.so`(엔진 해시 a10d8ac…, 3.44.4와 일치)의 ELF LOAD 세그먼트 정렬을 직접 파싱: **arm64-v8a, x86_64 모두 0x10000(64KB)** → 16KB 요건 충족. armeabi-v7a는 32비트라 요건 대상 아님. 다만 **최종 AAB를 `zipalign -P 16`/APK Analyzer로 한 번 더 검사** 필요(플러그인이 늘면 달라짐) | Gradle 캐시의 `libflutter.so` 직접 파싱 [검증] |
| **AAB** | 2021-08부터 신규 앱은 **Android App Bundle로 게시** 필수 | https://developer.android.com/guide/app-bundle [검증] |
| **Play App Signing** | AAB 업로드에는 업로드 키로 서명하고 Google이 앱 서명 키를 관리. 업로드 키 분실 시 콘솔에서 재설정 요청 가능. 앱 서명 키는 앱 수명 동안 불변 | https://developer.android.com/studio/publish/app-signing [검증] |
| 스토어 에셋 | 앱 아이콘 **512×512 32비트 PNG(알파), ≤1024KB**. 피처 그래픽 **1024×500 JPEG/24비트 PNG(알파 없음)**. 스크린샷: 휴대폰 **2~8장**, PNG/JPEG, 각 변 320~3,840px, 장당 ≤8MB. 짧은 설명 **≤80자**. "최고", "지금 다운로드" 같은 문구·이모지 금지 | https://support.google.com/googleplay/android-developer/answer/9866151 [검증] |
| Data safety 양식 | **비공개·공개·프로덕션 트랙에 올리는 모든 앱 필수**(내부 테스트 전용은 면제). 수집 데이터가 없어도 양식 제출 + **개인정보 처리방침 링크 필수**. SDK가 기기 밖으로 보내는 데이터도 포함 | https://support.google.com/googleplay/android-developer/answer/10787469 [검증] |
| 건강 앱 선언 | 비공개 테스트 이상에 올리는 모든 앱이 App content에서 Health apps declaration 제출(건강 기능이 없어도 "건강 기능 없음"으로 제출). 이 앱은 "Activity and Fitness" 범주와 겹칠 수 있으나 기록·모니터링은 하지 않음 → §D 결정 | https://support.google.com/googleplay/android-developer/answer/14738291 [검증] |
| 포그라운드 서비스 선언 | targetSdk 34+ 앱은 매니페스트에 **FGS 타입 선언** + Play Console **App content의 FGS 선언 양식**에서 타입별로 **기능 설명, 중단 시 사용자 영향, 시연 영상 링크, 사용 사례** 제출. `TYPE_MEDIA_PLAYBACK` → 사용 사례 "Media Playback", 영상은 **사용자가 재생을 시작하는 장면**을 보여야 하며 **사용자 시작이어야 함**(앱 열 때 자동 재생되는 배경음은 불인정) | https://support.google.com/googleplay/android-developer/answer/13392821 [검증] |
| POST_NOTIFICATIONS | Android 13+ 런타임 권한. FGS 시작에 권한 불필요, 단 FGS 알림은 반드시 필요. 거부 시 알림은 드로어에 안 보이고 작업 관리자에만 표시. 미디어 세션 알림은 예외 | https://developer.android.com/develop/ui/views/notifications/notification-permission [검증] |
| 콘텐츠 등급 | IARC 설문(앱 콘텐츠 질문). 이번에 공식 페이지는 열람하지 않음 | [미검증] |
| 대상 연령·광고·기타 App content 양식 | 대상 연령(성인 대상 권장), 광고 포함 여부(없음), 정부 앱 여부 등. 이번에 열람하지 않음 | [미검증] |
| 백그라운드 오디오/TTS 정책 | 별도의 "TTS 앱" 정책은 찾지 못함. 적용되는 규칙은 위 FGS 정책(사용자 시작 미디어 재생만 인정), 메타데이터 정책(앱 설명이 실제 기능과 일치, 순위·가격 문구 금지), 사용자 데이터 정책. 전체 정책 센터는 이번에 훑지 않음 | [부분 검증] |

### B.1 서명·AAB·버전: 현재 레포에서 바꿔야 할 것

현재 상태 [검증: `build.gradle.kts`, `android-distribute.yml`, `tool/prepare_signing.py`]:
- 서명은 환경변수 `ANDROID_KEYSTORE_PATH/_STORE_PASSWORD/_KEY_ALIAS/_KEY_PASSWORD`. release 태스크 이름이 포함되면 키스토어 필수(`require(...)`).
- CI는 `flutter build apk --release --build-number "$GITHUB_RUN_NUMBER"` → Firebase App Distribution. `prepare_signing.py`가 base64 키스토어를 `$RUNNER_TEMP/rep-breath-upload.jks`로 복원.

Play용 변경:
1. **새 업로드 키를 만들거나 기존 키를 "업로드 키"로 지정.** 기존 `ANDROID_KEYSTORE_*` 키를 Play에 업로드 키로 등록하는 방식이 가장 단순합니다(Google이 별도의 앱 서명 키를 관리). 두 방식 모두 가능하며(Google 생성 / 직접 제공) 앱 서명 키를 다른 스토어와 공유할 계획이 없으면 Google 생성이 단순합니다 [검증: app-signing 문서]. 키스토어 파일과 비밀번호는 출력·커밋하지 않고, 분실 대비 오프라인 백업 필수.
2. **빌드 명령**: `fvm flutter build appbundle --release` → `build/app/outputs/bundle/release/app-release.aab`. 기존 서명 설정은 AAB에도 그대로 적용되므로 `build.gradle.kts` 서명 블록 변경은 불필요할 가능성이 높음(첫 빌드로 확인) [미검증].
3. **버전**: `pubspec.yaml`의 `version: 1.0.0+1`이 `flutter.versionName=1.0.0`, `versionCode=1`을 만듭니다(`build.gradle.kts`가 `flutter.versionCode/versionName` 사용). Play는 **versionCode가 업로드마다 증가**해야 합니다. 현재 CI는 `--build-number $GITHUB_RUN_NUMBER`로 덮어쓰므로, **수동 첫 업로드를 pubspec 기준(+1)으로 하고 CI가 이후 이를 덮어쓰면 번호 충돌 위험**이 있습니다. 규칙을 하나로 통일: (권장) Play 업로드 빌드는 항상 `--build-number`를 명시하고 이미 올린 값보다 크게 유지. `android/local.properties`의 `flutter.versionName=0.1.0`은 로컬 도구가 쓰는 파일이라 빌드 때 덮어써집니다(이 값에 의존하지 않기).
4. **R8/ProGuard**: `build.gradle.kts`에 minify 설정이 없습니다. Flutter 플러그인의 release 기본 동작은 이번에 확정하지 못했습니다 [미검증]. 엔진 이식 후 release AAB에서 `mapping.txt` 생성 여부와 서비스·TTS·SoundPool 클래스가 리플렉션 없이 안전한지 확인.
5. **applicationId**: `com.kts.beatfitapp`로 이미 iOS 번들 ID와 동일(`ios/Runner.xcodeproj` [검증], README도 동일). **Play에 첫 업로드하면 영구 확정**. 값에 문제가 없는지 업로드 전에 마지막으로 확인. `namespace`(`io.github.kimcookk.rep_breath`)는 별개이며 바꾸지 않아도 됨.
6. **아이콘**: `res/mipmap-*`에 `ic_launcher.png`만 있고 어댑티브 아이콘(`mipmap-anydpi-v26`)이 없습니다. 작동은 하지만 Android 13+ 테마 아이콘 미지원, 일부 런처에서 흰 테두리 가능. Play 업로드에는 512×512 스토어 아이콘이 별도로 필요. 필수는 아님, 품질 개선 항목.

### B.2 `android-distribute.yml`을 Play 내부 트랙 배포로 바꾸려면

| 항목 | 첫 출시 (수동 권장) | 이후 자동화 |
|---|---|---|
| 앱 생성 | Play Console에서 앱 만들기, 스토어 등록정보, App content 양식 | — |
| **첫 AAB 업로드** | **수동 업로드가 사실상 필수.** r0adkll 액션 문서에 "패키지 이름은 콘솔에 이미 존재해야 하며 먼저 apk/aab를 수동으로 올리라"고 명시 [검증] | — |
| 서비스 계정 | 불필요 | Google Cloud에서 Android Publisher API 활성화, 서비스 계정 키(JSON) 생성, Play Console 사용자 및 권한에서 해당 계정 초대 후 앱 권한 부여 [검증: r0adkll README]. 가능하면 Workload Identity 사용(키 JSON을 시크릿에 두지 않음) |
| 워크플로 변경 | — | `flutter build apk` → `flutter build appbundle --release --build-number …`; `apksigner verify` 단계는 AAB에 맞지 않으므로 `jarsigner -verify` 등으로 대체하거나 삭제; Firebase 배포 스텝은 유지 또는 병행; 새 스텝 `r0adkll/upload-google-play@v1`(`releaseFiles: build/app/outputs/bundle/release/app-release.aab`, `tracks: internal`, `status: completed` 또는 `draft`, `mappingFile`, `debugSymbols`); 시크릿 `PLAY_SERVICE_ACCOUNT_JSON`(또는 WIF) 추가; 변수 `PLAY_DISTRIBUTION_ENABLED` 같은 스위치 |
| 대안 | — | fastlane `supply` 또는 Gradle Play Publisher. 이 레포는 Flutter + GitHub Actions 한 파일이 전부라 **r0adkll 액션이 가장 적은 변경**. fastlane은 Ruby 도입, GPP는 Gradle 플러그인 추가가 필요해 이 규모에서는 과함 [판단] |
| "Precondition check failed" | 프로덕션 첫 푸시 전에 내부/비공개 트랙을 한 번 거쳐야 함 [검증: r0adkll FAQ] | — |

권고: **첫 출시는 수동**(Play Console 업로드), CI 자동화는 첫 비공개 테스트가 시작된 뒤 여유가 있을 때 별도 커밋으로.

### B.3 Data safety / 개인정보 처리방침 관련 레포 사실

- 현재 앱은 네트워크 권한(`INTERNET`) 선언도 없고 SDK 0개 → 데이터 수집 없음으로 신고 가능.
- `store/listing-ko.md`는 "개인정보 처리방침 URL: 아직 없어요"라고 기록. **Play도 필수**이므로 App Store 때 만들 URL이 있으면 재사용.
- Crashlytics를 넣으면 크래시 로그·진단 정보가 기기 밖으로 나가므로 Data safety에 신고해야 하고, 위 listing 문구("개인정보를 수집하지 않아요")를 수정해야 하며, **이미 게시된 iOS의 App Privacy 라벨도 다음 iOS 제출에서 맞춰야** 합니다. Crashlytics의 정확한 Data safety 분류는 이번에 열람하지 않았습니다 [미검증].

---

## (C) Firebase Crashlytics 연계

**결론: Android 엔진과 같은 릴리스 사이클에 넣되, 엔진 첫 커밋들(E0~E3) 뒤에 별도 커밋 묶음(R2)으로 넣습니다. 엔진과 같은 커밋에 섞지 않습니다.**

이유:
- Android 엔진은 이제 크래시·ANR 가능성이 있는 네이티브 코드(서비스, TTS, 오디오)입니다. 이전 보고서가 말한 "Android에서 수집될 것은 Dart 오류뿐"이라는 전제가 깨졌습니다.
- 비공개 테스트(12명, 14일) 동안 수집된 크래시가 가장 값어치가 큽니다. 그 빌드에 Crashlytics가 이미 들어 있어야 합니다.
- 반대로 E0~E3은 순수 로직·JVM 테스트라 Crashlytics가 필요 없고, Gradle 플러그인 변경(`google-services`, `crashlytics`)과 섞으면 엔진 빌드 실패 원인이 겹칩니다.
- Play Console의 Android vitals(크래시·ANR)는 Firebase와 **별개 경로로 동작**하므로 [검증: issue #8564 본문] Crashlytics를 못 넣어도 Play 출시가 막히지는 않습니다. 단, 새 SDK는 Data safety·개인정보 문구·iOS 라벨을 바꾸므로 **결정 사항**(§D-9)입니다.

**AGP 9 위험 재확인 (2026-11-30)**:
| 항목 | 상태 | 출처 |
|---|---|---|
| firebase-android-sdk #8564 "AGP 9.3.1에서 `mapping_file_id` 누락" | **종료(2026-09-02)**. 원인은 AGP가 아니라 보고자가 구 `firebase-crashlytics-ktx 18.1.0`(2025-07 이후 KTX 모듈 중단)을 쓴 것. BoM 34.17.0 / 메인 모듈 20.1.0으로 올리니 리소스가 정상 포함됨 | https://api.github.com/repos/firebase/firebase-android-sdk/issues/8564 [검증] |
| #8545 "AGP 9.3 `optimization.enable` 사용 시 `uploadCrashlyticsMappingFile` 미등록" | **종료(2026-09-17, completed)**, 수정 세부는 열람 못함 | https://api.github.com/repos/firebase/firebase-android-sdk/issues/8545 [상태만 검증] |
| 이 레포 | AGP **9.0.1**, 레거시 R8 DSL(`optimization.enable` 미사용), Firebase 플러그인 아직 없음 | `android/settings.gradle.kts` [검증] |

따라서 "AGP 9.3.1 회귀" 위험은 사실상 해소로 보지만, **이 레포에서 적용 후 확인**은 여전히 필요합니다: `fvm flutter build appbundle --release` 후 `aapt2 dump resources`(APK) 또는 `bundletool`로 `com.google.firebase.crashlytics.mapping_file_id` 존재 확인, 테스트 크래시 후 콘솔에서 디오브퍼스케이션 확인. 이전 보고서의 그 외 항목(iOS 15 상향, SwiftPM, `flutterfire configure` diff 검토 등)은 이번에 재검증하지 않았습니다. 이전 보고서의 Android 식별자(`io.github.kimcookk.repbreath`)는 **현재 `com.kts.beatfitapp`로 바뀌었으므로 Firebase에 Android 앱을 등록할 때 새 값을 써야 합니다**.

---

## (D) 사용자 결정 목록 (권장 기본값 포함)

| # | 질문 | 왜 중요한가 | 권장 기본값 |
|---|---|---|---|
| 1 | **보유한 Android 실기기는?** (제조사, 모델, Android 버전, 한국어 TTS 엔진: 삼성/구글) | 오디오·백그라운드·TTS는 에뮬레이터로 검증 불가. 일정의 최대 변수 | 최소 1대(가능하면 삼성 갤럭시, Android 14+). 없으면 구입·대여 또는 테스터 지인 확보를 엔진 착수 전에 결정 |
| 2 | **Play 개발자 계정 상태**: 있는가? 개인/조직? 생성일? | 개인 + 2023-11-13 이후면 12명·14일 필요 | 이미 있다면 유형·생성일 확인. 없으면 개인 계정으로 가입하되 **엔진 개발과 병행해 지금 가입**(신원 확인에 시간 소요) |
| 3 | **12명 테스터를 모을 수 있는가?** (14일 연속 옵트인) | 가장 긴 달력 시간 항목 | 주변·운동 커뮤니티에서 15명 이상 모집(이탈 대비). 모집 시작은 비공개 테스트 개시 전 |
| 4 | **Android UI를 iOS와 완전히 같게 유지?** (Dart UI 공유) | 현재 Dart UI는 공유이므로 같게 나옴. Android 전용 UI(뒤로가기 동작, 알림 권한 안내 등)만 최소 추가 | **동일 UI 유지**. 플랫폼 차이는 알림 권한 안내 한 줄 정도로 제한 |
| 5 | **지원 최소 Android 버전** | 현재 `minSdk=26`(Android 8.0). `onRangeStart`가 API 26 이상이라 현 값과 정합 | **26 유지**. 더 낮추면 TTS 진행 콜백·알림 채널 분기가 생김 |
| 6 | **비공개 테스트부터 출시?** | 개인 계정이면 선택이 아니라 필수 | **예**: 내부 테스트(본인·가족) → 비공개 테스트(12명+) → 프로덕션 |
| 7 | **`applicationId = com.kts.beatfitapp` 확정?** | Play 첫 업로드 후 영구 | iOS와 같아 **유지** |
| 8 | **다른 음악과의 공존**(A.4): 세션 내내 음악 볼륨 낮춤 허용? | iOS는 믹스, Android는 근사 | **(a) MAY_DUCK 유지** |
| 9 | **Crashlytics를 Play 첫 릴리스에 포함?** (Data safety·listing·iOS 라벨 수정 동반) | 이전 대화에서 사용자가 데이터 수집을 원한다고 답함(메시지 8, 9) | **포함**(R2), listing 문구 수정 + iOS 라벨은 다음 iOS 업데이트에서 |
| 10 | **앱 스와이프 종료 시 세션 정지?** | 음악 앱처럼 계속 재생할지 | **정지**(`onTaskRemoved`), iOS 강제 종료와 동일하고 소리가 남는 사고 방지 |
| 11 | **TTS 오류 시 동작**: iOS에는 없는 `onError`가 Android에는 있음. 리마인더 큐 오류를 "그 큐 완료"로 보고 진행 vs 워치독 30초 대기 | 명세에 없는 Android 전용 케이스. 새 오류 규칙을 만들지 않는 해석 | **오류 큐는 건너뛰고 진행**하며 비치명 로그만 남김(워치독은 그대로 보조). 구현 시 확인 |
| 12 | **건강 앱 선언**: "Activity and Fitness" vs "건강 기능 없음" | 기록·측정은 하지 않지만 운동 카테고리 앱 | 사용자가 콘솔에서 정확한 의미를 읽고 선택. 기본: **건강 기능 없음**(데이터 수집·기록이 없으므로). 심사 피드백에 따라 수정 |
| 13 | **개인정보 처리방침 URL** | Data safety 제출 필수 | App Store 때 만든 페이지 재사용, Crashlytics 사용 시 문구 갱신 |
| 14 | **배터리 최적화 안내 UI를 첫 출시에 넣을지** | OEM에 따라 필요 | **실기기 테스트 결과를 보고 결정**, 기본은 생략 |

---

## (E) 권장 전체 순서와 노력 추정

### E.1 순서

| 단계 | 내용 | 기간 추정 | 실기기 필요 |
|---|---|---|---|
| 0 | **결정 §D-1, 2, 7 확인**, Play 계정 가입(신원 확인 시작), 실기기 확보 | 병행·즉시 | — |
| 1 | **엔진 코어**: E0 → E1 → E2 → E3 (순수 로직 + 상태머신 + JVM 테스트) | 약 4~6 작업일 | 아니오 |
| 2 | **오디오·음성·서비스**: E4 → E5 → E6 → E7 | 약 4~6 작업일 | **예 (개발 중 반복 필요)** |
| 3 | **Crashlytics**(R2) + **릴리스 빌드**(R1): AAB, 서명, 버전, 16KB·R8 점검 | 약 2~3 작업일 | 부분 |
| 4 | **실기기 검증**: 30분 세션 × (화면 잠금, 블루투스, 전화 인터럽션, TTS 엔진 전환, 배터리 최적화, 알림 권한 거부) | 약 3~5 작업일 | **예 (전부)** |
| 5 | **Play 콘솔 설정**: 앱 생성, 등록정보(한/영?), 스크린샷(Android 캡처 필요), 아이콘 512, 피처 그래픽 1024×500, Data safety, 건강 앱 선언, 콘텐츠 등급, FGS 선언 + **시연 영상**, 개인정보 처리방침 | 약 2~3 작업일 | 영상·스크린샷은 실기기 |
| 6 | **내부 테스트**(수 분~수 시간 내 배포 [검증]) | 1일 | 예 |
| 7 | **비공개 테스트**: 12명 이상, **14일 연속 옵트인**, 피드백 수집, 생존 버그 수정 | **최소 14일** (모집 시간 별도) | 예 |
| 8 | **프로덕션 신청**(질문지 3부: 테스트 경험, 앱 설명, 준비도) → 심사 → 출시 | 심사 기간은 문서에 없음 [미검증] | — |
| 9 | (선택) CI Play 자동화 R3 | 1일 | 아니오 |

**정직한 합계**: 개발·검증 약 **3~4주**(에이전트 보조, 실기기 접근이 원활하다는 가정) + 비공개 테스트 **최소 14일** + 심사. 따라서 **개인 계정이면 프로덕션까지 대략 6~8주**가 현실적이며 테스터 모집이 지연되면 더 길어집니다. 조직 계정은 12명·14일 요건 대상이 아니라고 문서가 설명하지만(요건은 "개인 계정"에 한정 [검증]), 조직 계정 가입 요건(D-U-N-S 등)은 이번에 열람하지 않았습니다 [미검증].

### E.2 실기기에서만 확인 가능한 항목 (요약)
타이머 지터(화면 잠금), 틱·큐·음성의 실제 청감 동기, 블루투스 지연, 한국어 TTS 설치 유무와 `onDone` 신뢰성, 전화·알람 인터럽션 후 pause·재개, `BECOMING_NOISY`(이어폰 분리), 삼성/샤오미 배터리 정책, 알림·MediaSession 잠금화면 표시, 알림 권한 거부 시 동작, Android 16 동작 변경(targetSdk 36)의 영향, 스크린샷·FGS 시연 영상 촬영.

### E.3 다음 즉시 행동 (사용자 확인 후 시작 가능)
1. §D-1(실기기), D-2(Play 계정), D-7(applicationId)에 답해 주세요.
2. 답을 받으면 E0 → E1부터 시작합니다(실기기 없이 진행 가능한 구간).

---

## 부록: 이번 조사에서 직접 읽은 파일·열람한 URL

로컬: `android/app/src/main/kotlin/.../MainActivity.kt`, `WorkoutService.kt`, `AndroidManifest.xml`, `android/app/build.gradle.kts`, `android/settings.gradle.kts`, `android/gradle.properties`, `android/gradle/wrapper/gradle-wrapper.properties`, `ios/Runner/AppDelegate.swift`(전체), `lib/workout.dart`, `lib/session_plan.dart`, `test/support/session_timeline.dart`, `ios/RunnerTests/RunnerTests.swift`(테스트 이름), `.github/workflows/android-distribute.yml`, `check.yml`, `tool/prepare_signing.py`, `pubspec.yaml`, `README.md`, `store/listing-ko.md`, `.agents/tasks/firebase-crashlytics/report.md`, `assets/audio/rendered/*.wav`(`file`), `~/fvm/versions/3.44.4/.../FlutterExtension.kt`, Gradle 캐시의 `libflutter.so`(ELF 정렬 파싱). 설계 문서 `native-engine-refactor/design.md`, `beat-rhythm/design.md`, `exercise-reminders/design.md`는 목차 수준으로만 확인했고 구현의 단일 진실은 `AppDelegate.swift`로 삼았습니다.

URL(2026-11-30 열람): support.google.com/googleplay/android-developer/answer/{14151465, 11926878, 13392821, 9866151, 10787469, 14738291, 6112435}, developer.android.com/guide/practices/page-sizes, /guide/app-bundle, /studio/publish/app-signing, /develop/ui/views/notifications/notification-permission, /develop/background-work/services/fgs/service-types, /reference/android/speech/tts/TextToSpeech, github.com/r0adkll/upload-google-play, api.github.com/repos/firebase/firebase-android-sdk/issues/{8564, 8545}, dontkillmyapp.com/samsung.
열람했으나 내용을 추출하지 못한 항목: 계정 유형 선택 페이지(answer/13634885), 패키지 가시성 페이지, Flutter breaking-changes 페이지, wakelock 가이드(404).
