# Rep Breath

Flutter로 만든 로컬 운동 템포 안내 앱. 준비 카운트다운 후 수축·이완 호흡음과 영어 1~10 안내를 반복합니다. 실제 동작 횟수를 측정하거나 운동 기록을 저장하지 않습니다.

## 첫 버전

- 준비 5초, 수축 1초, 이완 3초가 기본값입니다. 각각 조절할 수 있습니다.
- 수축 먼저 / 이완 먼저를 선택하며, 마지막 설정만 기기에 저장합니다.
- 수축 시작에 숫자와 작은 날숨 소리를 함께 재생합니다. 이완에는 들숨 소리를 재생합니다.
- 준비 카운트다운 중 일시정지하면 재개 시 남은 초부터 이어서 카운트다운합니다. 수축·이완 중 일시정지하면 재개 시 준비 카운트다운 없이 같은 회차의 첫 동작부터 다시 안내합니다.
- 운동 중에는 안내 횟수를 크게, 수축·이완 상태를 작게 표시합니다. 수축 시작마다 누적되며 10을 넘어도 계속 표시합니다. 재개 시 같은 회차는 중복으로 올리지 않습니다.
- 정지하면 결과 화면 없이 설정으로 돌아갑니다. 미리 듣기는 준비시간 없이 한 주기만 재생합니다.
- Android foreground media service / iOS background audio를 사용합니다. 전화·이어폰 분리 후 자동 재개하지 않습니다.
- 배경 음악과 함께 재생합니다. Android는 다른 음악의 음량을 낮출 수 있습니다.
- 기기의 영어 음성 합성 기능이 필요합니다. 초기 음성 데이터 설치 상태에 따라 안내가 달라질 수 있습니다.
- 템포는 사용자가 정하는 안내 속도이며 특정 운동 효과가 가장 좋은 비율을 뜻하지 않습니다.

## 러닝

운동 목록의 "러닝"은 횟수를 세지 않고 케이던스(분당 걸음 수)에 맞춰 박자만 재생합니다. 호흡음, 숫자 안내, 동작 안내 음성은 없습니다.

- 케이던스는 160 / 165 / 170 / 175 / 180 중에서 고르며 기본값은 170입니다.
- 박자는 한 발 기준이라 두 걸음에 한 번 울립니다. 간격은 `120 ÷ 케이던스`초이며(170 → 0.706초) 0.1초 단위로 반올림하지 않습니다. 같은 발이 닿을 때 박자에 맞춥니다.
- 세션 화면에는 횟수 대신 경과 시간이 `mm:ss`(1시간 이상은 `h:mm:ss`)로 올라갑니다. 시작 카운트다운과 일시정지 구간은 포함하지 않습니다.
- 케이던스는 마지막 값을 기기에 저장합니다. 미리 듣기는 제공하지 않습니다.
- 케이던스별 효과를 보장하지 않습니다. 170~180은 많은 러너에게 무난한 범위로 알려진 값이며, 평소보다 5~10% 높게 점진적으로 올리는 방식이 흔히 권장됩니다.

## 안내 오디오

사용자가 제공한 원본은 `assets/audio/source/`에서 영문 이름으로 관리합니다.

| 파일 | 내용 |
|---|---|
| `exhale.mp3` | 날숨 |
| `inhale.mp3` | 들숨 |
| `contraction_beat.mp3` | 수축 박자 |
| `release_beat.mp3` | 이완 박자 |

`python3 tool/render_audio.py`로 재생용 WAV를 생성합니다(ffmpeg 필요). 앱에는 `assets/audio/rendered/`의 결과물을 포함하므로 실행·빌드 때 ffmpeg가 필요하지 않습니다. 호흡음은 음높이를 유지하면서 설정 시간에 맞추고, 각 구간의 매초 시작에 해당 박자를 넣습니다. 리듬이 호흡음보다 또렷하게 들리도록 합성합니다.

준비시간은 마지막 1초의 신호를 시작 알림으로 사용합니다. 2초는 준비 박자 → 시작 박자, 1초는 시작 박자만, 0초는 바로 운동을 시작합니다. 마지막 1초에 두 신호를 중복 재생하지 않습니다. 준비 카운트다운이 끝나면 무음 1초 후 실제 운동을 시작합니다. 준비 중 일시정지 후 재개하면 남은 초부터 같은 방식으로 카운트다운하며, 준비시간 0초·수축·이완 중 재개·미리 듣기는 바로 시작합니다. 이 무음 구간에는 횟수를 올리지 않습니다. 영어 음성 안내는 별도 교체 범위 확인 전까지 유지합니다.

## 개발

Flutter **3.44.4 stable**, Dart **3.12.2**. `.fvmrc`와 CI 버전을 함께 유지합니다.

```sh
fvm flutter pub get
fvm dart format lib test
fvm flutter analyze
fvm flutter test
fvm flutter run
```

Android 최소 API는 26입니다. 앱 ID / iOS bundle ID는 `io.github.kimcookk.repbreath`입니다.

## iPhone에서 독립 실행하기

Flutter iOS Debug 빌드는 개발 도구 연결 없이 홈 화면에서 다시 실행하는 데 제한이 있습니다. 실제 운동에서는 Release 빌드를 설치합니다.

1. Xcode에서 `ios/Runner.xcworkspace`를 엽니다.
2. 상단 실행 Scheme에서 `Runner-Release`, 실행 기기에서 본인 iPhone을 선택합니다.
3. Run으로 설치합니다. `Runner-Release`는 Release로 빌드하며 디버거를 붙이지 않습니다.
4. 설치 후 케이블을 분리하고 앱을 완전히 종료한 뒤 홈 화면 아이콘으로 실행합니다.

Flutter CLI를 사용할 경우 `fvm flutter run --release -d <iPhone 기기 ID>`로 설치할 수 있습니다. 개발용 기기 설치에도 유효한 서명과 프로비저닝 프로파일이 필요하며, TestFlight 업로드 없이 직접 설치할 수 있습니다.

## GitHub Actions

- `Check`: main push / PR에서 포맷·분석·Flutter 테스트·Android debug 빌드를 Linux에서 실행합니다.
- `Android test distribution`: main의 push에 대한 Check 성공 후 동일 커밋을 서명·빌드하고 Firebase 테스터 그룹에 배포합니다. 수동 실행도 분석·테스트를 통과해야 합니다.
- 초기에는 배포가 비활성화되어 있습니다. 아래 설정을 마친 뒤 repository variable `FIREBASE_DISTRIBUTION_ENABLED=true`로 활성화합니다.
- 서명 키가 없으면 release 빌드는 실패합니다. debug 키로 release 배포하지 않습니다.
- CI는 APK를 GitHub artifact에 장기 보관하지 않고 Firebase로 바로 업로드합니다. 실행 동시성과 타임아웃을 제한합니다.
- 무료 한도는 GitHub 소유 계정 전체에서 공유됩니다. Billing에서 Actions 초과 사용 차단 및 저장소 캐시 한도를 확인하세요. 이 프로젝트 설정만으로 계정의 과금을 차단하지는 못합니다.

### 최초 연결

1. 개인 GitHub 계정에 `rep_breath` **비공개** 빈 저장소를 만듭니다.
2. Firebase Console에서 새 프로젝트와 Android 앱을 등록합니다. 패키지명은 `io.github.kimcookk.repbreath`입니다. Analytics나 앱 내부 Firebase SDK는 필요하지 않습니다.
3. App Distribution에서 `testers` 그룹을 만들고 본인의 테스트용 Google 계정을 추가합니다.
4. 배포용 Google 서비스 계정에 **Firebase App Distribution Admin** 역할을 부여합니다. JSON 키는 GitHub Secrets에 직접 등록하며 코드나 대화에 붙여넣지 않습니다. 이후 키 없는 Workload Identity Federation으로 전환할 수 있습니다.
5. Android 배포 서명 키를 생성합니다. 키와 비밀번호를 안전하게 보관하고 업데이트 때 같은 키를 사용합니다. `.local/`은 Git에서 제외합니다.
6. GitHub repository의 Settings → Secrets and variables → Actions에 다음을 등록합니다.

| 종류 | 이름 | 값 |
|---|---|---|
| Repository secret | `ANDROID_KEYSTORE_BASE64` | 배포용 JKS 파일의 한 줄 base64 |
| Repository secret | `ANDROID_STORE_PASSWORD` | keystore 비밀번호 |
| Repository secret | `ANDROID_KEY_PASSWORD` | key 비밀번호 |
| Repository secret | `ANDROID_KEY_ALIAS` | key alias |
| Repository secret | `FIREBASE_SERVICE_ACCOUNT_JSON` | 서비스 계정 JSON 원문 |
| Repository variable | `FIREBASE_APP_ID` | Firebase Android app ID (`1:…:android:…`) |
| Repository variable | `FIREBASE_TESTER_GROUPS` | `testers` |
| Repository variable | `FIREBASE_DISTRIBUTION_ENABLED` | 준비 후 `true` |

7. 저장소 push 후 Check 성공과 Firebase 배포 성공을 확인합니다. 초대 메일의 설치 흐름으로 설치합니다.
8. 설정을 바꾼 뒤 새 버전을 배포·업데이트하여 설정 유지와 서명 호환성을 확인합니다.

GitHub Free 비공개 저장소에서 사용할 수 있는 repository secrets/variables를 사용합니다. 유료 플랜이 필요한 Environments 기능에는 의존하지 않습니다.

### 로컬 release 빌드

아래 환경 변수를 설정한 뒤 `fvm flutter build apk --release`를 실행합니다.

- `ANDROID_KEYSTORE_PATH`: JKS 절대 경로
- `ANDROID_STORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`

## 검증 상태

현재 환경의 제한과 실제 수행 결과를 구분합니다.

- Dart 정적 분석, Android Kotlin 소스 컴파일, iOS Swift 소스 typecheck를 통과했습니다. Android 소스 컴파일은 SDK·Flutter embedding classpath와 임시 리소스 상수를 사용했으며 APK 패키징을 검증한 것은 아닙니다.
- CI 서명 준비 스크립트의 입력 누락 거부, base64 복원과 파일 접근 권한을 확인했습니다.
- Flutter 테스트를 작성했지만 로컬 loopback socket 생성이 차단되어 실행 완료하지 못했습니다. 통과한 것으로 간주하지 않습니다.
- Android Gradle 빌드는 프로세스 내부 소켓 생성 제한으로, iOS 전체 빌드는 Xcode 캐시 경로 접근 제한으로 완료하지 못했습니다.
- Android/iOS 기기에서의 실제 오디오·화면 검증과 GitHub/Firebase 배포 실행은 아직 수행하지 않았습니다.
- 순서와 회차 제어는 native에 구현되어 있으므로 Flutter의 fake-platform 테스트만으로 오디오 동작을 검증할 수 없습니다.
- 오디오의 각 구간은 native 재생 완료 콜백으로 연결합니다. 실제 음성 지연, 구간 사이 간격, 잠금 상태 장시간 재생은 기기에서 측정해야 합니다.

### 기기에서 확인할 흐름

- 기본값으로 준비 카운트 → 시작음 → 날숨+숫자 → 3초 들숨, 10 다음 1 반복
- 이완 먼저 설정에서 들숨 이후 첫 수축에 1 안내
- 준비 중 일시정지 후 재개하면 남은 초부터 이어서 카운트다운. 수축·이완 중 일시정지 후 재개하면 카운트다운 없이 같은 회차 재안내
- 미리 듣기 후 시작, 빠른 정지·재시작, 뒤로 가기 후 소리 종료
- 화면 잠금 10분, 다른 앱 이동, 음악과 동시 재생
- 전화 / 유선·Bluetooth 이어폰 해제 시 정지 및 직접 재개
- 작은 화면·큰 글씨·가로 화면의 설정 스크롤과 두 운동 버튼 접근
- 앱 재실행 및 업데이트 후 마지막 설정 유지
- 러닝: 케이던스 5개 모두에서 박자 간격이 일정한지, 화면 잠금 10분 재생, 일시정지 후 재개 시 스톱워치가 이어지는지

## iOS 배포

iOS 네이티브 오디오 구현과 background audio 설정을 포함합니다. Android 배포를 먼저 검증한 뒤 Apple Developer / App Store Connect 연결과 TestFlight 자동화를 추가합니다. 현재 TestFlight 워크플로는 포함하지 않습니다.
