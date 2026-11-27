# Firebase Crashlytics 도입 사전 조사 보고서 (Rep Breath)

조사 범위: 읽기 전용. 코드·설정·설치 변경 없음. 아래에서 **[미검증]** 표시는 직접 확인하지 못한 항목입니다.

## 요약

- 이 앱은 이미 Firebase **App Distribution(Android 테스터 배포)** 용 Firebase 프로젝트를 만들 계획이 README에 있습니다. 앱 내부에는 Firebase SDK가 전혀 없습니다. 기존 프로젝트를 재사용할지 새로 만들지가 첫 번째 결정입니다.
- **Android 식별자 불일치 확인됨**: `applicationId = io.github.kimcookk.repbreath`, `namespace`/Kotlin 패키지 = `io.github.kimcookk.rep_breath`. Firebase에는 **applicationId**를 등록합니다. 네임스페이스 불일치는 Crashlytics 동작에 영향이 없으나, 정리 여부를 결정해야 합니다.
- **Android 앱은 실제로 테스터에게 배포됩니다**(`android-distribute.yml`). 다만 네이티브 엔진은 `unsupported` 상태만 내보내는 스텁이라, Android에서 수집될 오류는 Flutter/Dart 쪽 오류와 `unsupported` 상태 정도입니다. 사실상 iOS가 주 대상입니다.
- **iOS 최소 배포 타깃을 13.0 → 15.0 이상으로 올려야 합니다.** 현재 `firebase_crashlytics` 6.1.0의 Package.swift가 iOS 15를 요구합니다. 사용자 기기가 iOS 17이면 실사용에는 영향이 없습니다.
- 프로젝트는 **Swift Package Manager(SwiftPM)** 로 Flutter 플러그인을 쓰며 Podfile이 없습니다. Crashlytics 6.1.0은 SwiftPM을 지원하므로 CocoaPods를 새로 도입할 필요는 없어 보입니다. 단 dSYM 업로드 빌드 단계는 SwiftPM 환경에서 수동 추가가 필요한지 **[미검증]** 입니다(빌드로 확인 필요).
- **가장 큰 위험은 Android 쪽 AGP 9 호환성**입니다. 현재 AGP 9.0.1에 `android.builtInKotlin=false`, `android.newDsl=false` 상태입니다. AGP 9.3.1에서 Crashlytics 매핑 파일 ID가 APK에 누락되는 회귀가 보고되어 있습니다(9.0.1에서도 발생하는지는 **[미검증]**). 실제 빌드로 확인해야 합니다.

---

## (A) 사용자가 준비/확인해야 할 것

| # | 질문/요청 | 현재 레포 값 | 권장 기본값 |
|---|---|---|---|
| 1 | Firebase 프로젝트: 기존(App Distribution용)을 재사용? 새로 생성? | README는 "새 프로젝트" 생성을 안내. 레포에는 프로젝트 ID 없음 | 이미 App Distribution용으로 만들었다면 **같은 프로젝트에 앱을 추가**. 아직이면 이번에 한 번에 생성 |
| 2 | 해당 Google 계정이 프로젝트 **소유자(Owner)** 또는 편집 권한을 가졌는지 | 확인 불가 | 본인 계정을 Owner로 |
| 3 | Google Analytics 활성화 여부(Crashlytics 브레드크럼 로그에 필요, 권장 사항) | 현재 README: "Analytics 불필요" | 브레드크럼이 필요 없다면 **끔**(수집 항목 최소화). 필요하면 켜고 `firebase_analytics` 추가(결정 필요) |
| 4 | 등록할 앱: **iOS와 Android 둘 다?** | 둘 다 존재 | iOS 필수, Android는 아래 6번 답에 따라 결정 |
| 5 | iOS Bundle ID 확인 | `io.github.kimcookk.repbreath` (Runner Debug/Release/Profile 모두 동일). RunnerTests는 `…repbreath.RunnerTests` (등록 불필요) | 그대로 등록 |
| 6 | Android는 실제 사용자에게 배포하는가? | `android-distribute.yml`로 Firebase 테스터 그룹에 서명 APK 배포. 네이티브는 스텁(`unsupported`). Play 스토어 배포 여부는 레포에서 확인 불가 | 테스터 배포뿐이라면 **Android도 등록**(Dart 오류 수집). Play 스토어 정식 배포 계획이 없으면 Android 등록은 후순위로 미룰 수도 있음 |
| 7 | Android 패키지명 확인 | `applicationId = io.github.kimcookk.repbreath`, `namespace = io.github.kimcookk.rep_breath`, Kotlin 패키지도 `rep_breath`. **불일치** | Firebase에는 `io.github.kimcookk.repbreath`(README와 동일) 등록. 네임스페이스는 **수정하지 않음**(불필요한 파일 이동 위험). 원하면 별도 작업 |
| 8 | Apple Developer 팀 / 배포 상태 | `DEVELOPMENT_TEAM = RM7YATZJKT` (개발 서명 인증서: Apple Development). App Store/TestFlight 사용 여부는 레포에서 확인 불가 | 현재는 케이블 설치 Release 방식(README). TestFlight/App Store 배포 여부 답해 주세요 |
| 9 | Play Console 상태 | 확인 불가 | 사용 중이면 Data safety 양식 갱신 필요 (5번 항목) |
| 10 | Firebase 설정 파일(`GoogleService-Info.plist`, `google-services.json`) 다운로드/전달 담당자 | 레포에 없음 | **`flutterfire configure`로 자동 생성**(아래 B-3). 본인 Google 계정으로 로그인 필요 |
| 11 | 설정 파일을 Git에 커밋할지 | `.gitignore`는 `.local/`, `*.jks`, `*.keystore`만 제외. Firebase 설정 파일은 제외 안 됨 | 이 파일들은 비밀이 아닌 앱 식별자. **커밋 권장**(CI가 빌드할 수 있음). 비공개 저장소 계획이므로 문제 적음. 팀 정책에 따라 결정 |
| 12 | **수집 동의 정책**: 기본 수집 / 동의 후 수집 / 설정에서 끄기 토글 | 앱에 동의·설정 화면 없음. 한국어 전용 | 결정 필요. 보수적 권장: **개인 사용·테스터 단계는 기본 수집, 스토어 정식 배포 전에는 설정 토글 + 개인정보 처리방침 고지**(PIPA 관련, 법률 검토는 별도) |
| 13 | Debug 빌드에서는 수집을 끌지 | 해당 없음 | **끔 권장**(`kDebugMode` 기준) |
| 14 | 비치명(non-fatal) 오류도 수집할지: 네이티브 엔진의 `error` 상태, 한국어 TTS 음성 가드 실패, 오디오 중단 실패 등 | `SessionState.error`와 `message`는 화면 배너로만 표시, 수집 없음 | **수집 권장**(사용자 오류 자동 수집 목적에 부합). 개인정보 없이 상태·ID만 |
| 15 | 사용자 정의 키로 붙일 값 | — | 운동 종류 ID, 비율 설정 값, 세션 상태, 앱 버전 등 **비식별 값만**. 사용자 ID/이메일 설정 안 함 |
| 16 | iOS 배포 타깃 상향 동의 | `IPHONEOS_DEPLOYMENT_TARGET = 13.0` (프로젝트 전체 3개 구성) | **15.0**으로 상향. iOS 13·14 기기는 지원 중단(사용자 기기는 iOS 17이므로 문제 없음) |

---

## (B) 프로젝트 분석 결과

### B-1. 현재 상태

| 항목 | 값 | 근거 |
|---|---|---|
| Flutter | 3.44.4 (fvm) | `.fvmrc` |
| Dart SDK 제약 | `^3.12.2` | `pubspec.yaml` |
| 의존성 | `flutter`만. dev: `flutter_test`, `flutter_lints ^6.0.0` | `pubspec.yaml` |
| Firebase/Sentry/Analytics 사용 | **없음** (App Distribution용 CI 변수만 존재) | 레포 grep, `README.md`, `.github/workflows/android-distribute.yml` |
| 시작 코드 | `main()`: `WidgetsFlutterBinding.ensureInitialized(); runApp(RepBreathApp(platform: NativeWorkoutPlatform()))` | `lib/main.dart:14-17` |
| 전역 오류 핸들러 | **없음** (`FlutterError.onError`, `PlatformDispatcher.onError`, `runZonedGuarded` 모두 없음) | `lib/`, `test/` grep |

### B-2. 현재 오류 처리 경로 (수집 대상 후보)

| 위치 | 동작 |
|---|---|
| `lib/workout.dart:36` | EventChannel `onError` → `SessionState.error` + 고정 한국어 메시지 스냅샷으로 변환. 원본 오류는 버려짐 |
| `lib/session_plan.dart:26-27, 184` | `SessionState.error`, `unsupported` 상태. `message`는 네이티브가 보낸 한국어 문자열 |
| `lib/main.dart:93-113` (`_onSnapshot`) | `error` 상태 진입 시에만 `_error` 배너 설정(진입 시점 1회). `unsupported`는 세션 화면의 재시도 없는 카드 |
| `lib/main.dart:~120-190` | `_load`, `_perform`, 저장 실패 `catch (_)`가 오류를 버리고 한국어 배너만 표시 |

**의미**: 지금은 이 `catch (_)` 지점이 오류를 삼키기 때문에, 전역 핸들러만 달면 이 "사용자 오류"는 Crashlytics로 가지 않습니다. 비치명 보고를 하려면 이 지점들에 `recordError` 호출을 추가해야 합니다(C 참조).

### B-3. 식별자·빌드 구성

| 항목 | 값 |
|---|---|
| iOS Bundle ID | `io.github.kimcookk.repbreath` (Runner Debug/Release/Profile). RunnerTests: `io.github.kimcookk.repbreath.RunnerTests` (`project.pbxproj`) |
| Apple Team ID | `RM7YATZJKT` (`DEVELOPMENT_TEAM`) |
| iOS 구성 | Debug / Release / Profile. 스킴: `Runner`, `Runner-Release`. 플레이버 없음 |
| iOS dSYM | Release/Profile `DEBUG_INFORMATION_FORMAT = dwarf-with-dsym`, Debug `dwarf` (이미 요구 사항 충족) |
| iOS 배포 타깃 | 13.0 → **상향 필요** |
| `ENABLE_USER_SCRIPT_SANDBOXING` | `NO` (빌드 스크립트 단계 추가에 유리) |
| iOS 플러그인 관리 | Podfile 없음, `ios/Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage` 존재 → **SwiftPM 사용 중** |
| Xcode | 26.4.1 (Build 17E202) |
| CocoaPods | 1.16.2 설치됨 (현재 미사용) |
| `Info.plist` | `UIBackgroundModes: audio`. 엔타이틀먼트 파일 없음, `PrivacyInfo.xcprivacy` 없음 |
| Android applicationId | `io.github.kimcookk.repbreath` |
| Android namespace / Kotlin 패키지 | `io.github.kimcookk.rep_breath` |
| AGP / Kotlin | AGP **9.0.1**, `org.jetbrains.kotlin.android` **2.3.20** (`settings.gradle.kts` plugins 블록, `apply false`) |
| Gradle wrapper | **9.1.0** |
| Gradle 플래그 | `android.newDsl=false`, `android.builtInKotlin=false` (`gradle.properties`) |
| SDK | `minSdk = 26`, `compileSdk`/`targetSdk` = Flutter 기본값(`flutter.compileSdkVersion` 등, 값은 Flutter 3.44.4 기준 **[미검증]**) |
| 플러그인 선언 | 최신 방식: `settings.gradle.kts` `plugins {}` + `app/build.gradle.kts` `plugins {}` (레거시 `apply` 아님) |
| Android 서명 | 환경 변수(`ANDROID_KEYSTORE_PATH` 등)로만 구성. Release 빌드 시 미설정이면 실패. 키스토어 파일/`key.properties`는 레포에 없음. **SHA-1 정보는 레포에서 확인 불가**. Firebase에서 필요한 기능(Google 로그인, 동적 링크 등)이 없어 SHA-1 등록은 Crashlytics에는 불필요 |
| 네이티브 C/C++ | 없음 (`.c`, `.cpp`, `CMakeLists.txt` 검색 결과 없음) → **NDK 설정 불필요** |
| Android 코드 난독화 | `app/build.gradle.kts`에 `isMinifyEnabled`/ProGuard 설정 없음. Flutter 기본 동작에 따른 R8 적용 여부는 **[미검증]** |
| Android 네이티브 엔진 | `MainActivity.kt`, `WorkoutService.kt`: `start`가 항상 종료 상태 `unsupported` 스냅샷만 방출(주석: NFR-11, 컴파일 전용 스텁) |
| Firebase CLI | **미설치** (`which firebase` 없음) |
| flutterfire CLI | **설치됨** v1.4.1 (`~/.pub-cache/bin/flutterfire`) |

### B-4. 호환 버전과 판단

pub.dev API 조회 결과(2025년 이후 최신): `firebase_crashlytics` **6.1.0**, `firebase_core` **5.2.0**. 두 패키지 모두 `sdk: ^3.12.0`, `flutter: >=3.44.0` 요구 → **Flutter 3.44.4 / Dart ^3.12.2와 호환**.
출처: https://pub.dev/api/packages/firebase_crashlytics , https://pub.dev/api/packages/firebase_core , 변경 로그 https://pub.dev/packages/firebase_crashlytics/changelog

| 항목 | 요구 | 현재 | 판정 |
|---|---|---|---|
| Dart / Flutter | ^3.12.0 / >=3.44.0 | 3.12.2 / 3.44.4 | 충족 |
| iOS 최소 | 15.0 (`firebase_crashlytics-v6.1.0`의 `Package.swift`: `.iOS("15.0")`, firebase-ios-sdk 13.2.0) | 13.0 | **상향 필요** |
| Android minSdk | 24 (변경 로그: "require minSdk 24") | 26 | 충족 |
| SwiftPM | 지원 (변경 로그: Swift Package Manager support) | 사용 중 | 충족 |
| Android 내장 Kotlin | 변경 로그에 "built-in Kotlin 감지" 및 "Flutter 3.44에서 내장 Kotlin으로 이전" 항목 존재 | `builtInKotlin=false` | 동작 여부 **[미검증]**, 빌드로 확인 |
| AGP 9 | Crashlytics Gradle 플러그인 3.0.x는 AGP 8.1+ 대응. AGP 9.3.1에서 매핑 파일 ID 누락 회귀 보고(firebase-android-sdk #8564) | 9.0.1 | **[미검증]**. 실제 release 빌드 후 확인 필요 |

출처: https://raw.githubusercontent.com/firebase/flutterfire/firebase_crashlytics-v6.1.0/packages/firebase_crashlytics/firebase_crashlytics/ios/firebase_crashlytics/Package.swift , https://github.com/firebase/firebase-android-sdk/issues/8564

**설정 방식 판단: `flutterfire configure` 사용 권장.** 이유: Firebase 공식 Flutter 가이드가 이 방식을 안내합니다(https://firebase.google.com/docs/crashlytics/flutter/get-started). `firebase_options.dart` 생성, iOS plist 배치, Android는 Gradle 플러그인(google-services, Crashlytics) 추가 및 iOS dSYM 업로드 스크립트까지 처리합니다. 이미 CLI 1.4.1이 설치되어 있습니다. 다만 AGP 9 / SwiftPM 구성에서 CLI가 파일을 올바르게 수정하는지는 **[미검증]** 이므로, 실행 후 변경 diff를 검토해야 합니다. 이 CLI는 Firebase CLI 로그인(`firebase login`)이 필요할 수 있어 `firebase-tools` 설치도 필요합니다(현재 미설치).

---

## (C) 반영 계획 (코드 변경 목록, 아직 적용하지 않음)

| 파일 | 변경 |
|---|---|
| `pubspec.yaml` | `firebase_core`, `firebase_crashlytics` 추가(예: `^5.2.0`, `^6.1.0`, 적용 시점에 재확인). 브레드크럼이 필요하면 `firebase_analytics`(결정 3) |
| `pubspec.lock` | 갱신. CI의 `flutter pub get --enforce-lockfile`이 실패하지 않도록 반드시 같이 커밋 |
| `lib/firebase_options.dart` | `flutterfire configure`가 생성 |
| `lib/main.dart` | `main()`을 `async`로 변경. `Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform)`; `FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError`; `PlatformDispatcher.instance.onError = (e, s) { recordError(e, s, fatal: true); return true; }`; `setCrashlyticsCollectionEnabled(!kDebugMode && 동의값)`. `RepBreathApp` 위젯 자체에는 Firebase를 넣지 않음 |
| 새 파일 (예: `lib/crash_reporter.dart`) | `CrashReporter` 인터페이스(`recordError`, `setKey`, `log`)와 Firebase 구현/No-op 구현. 위젯은 이 인터페이스만 사용 → 테스트에서 Firebase 불필요 |
| `lib/workout.dart`, `lib/main.dart` | 오류를 삼키는 지점에서 비치명 보고: EventChannel `onError`(원본 오류 전달), `SessionState.error`/`unsupported` 진입 시, `_load`/`_perform`/저장 실패 `catch`. 키: 상태명, 운동 ID, 비율 값. 개인 데이터 없음 |
| `android/settings.gradle.kts` | plugins 블록에 `com.google.gms.google-services`와 `com.google.firebase.crashlytics` 추가(`apply false`). 버전은 적용 시점 확인(참고: Crashlytics 플러그인 3.x는 google-services 4.4.1+ 필요, 출처 expo 이슈 #29140) |
| `android/app/build.gradle.kts` | app plugins 블록에 두 플러그인 적용 |
| `android/app/google-services.json` | `flutterfire configure`가 생성(Android 등록 시) |
| `ios/Runner/GoogleService-Info.plist` + `ios/Runner.xcodeproj/project.pbxproj` | plist를 Runner 타깃 리소스에 추가. 배포 타깃 13.0 → 15.0 (3개 구성). dSYM 업로드 Run Script 단계 추가(FirebaseCrashlytics `run` 스크립트). SwiftPM 구성에서의 정확한 경로/절차는 공식 문서 확인 후 확정 **[미검증]** |
| `.github/workflows/check.yml` | 변경 불필요(Android debug 빌드는 google-services.json이 레포에 있으면 통과). 파일을 커밋하지 않기로 결정하면 CI에서 주입 단계 필요 |
| `.github/workflows/android-distribute.yml` | 변경 불필요. 단 release 빌드에서 Crashlytics 매핑 업로드가 동작하는지 확인 필요(AGP 9 위험) |
| `README.md` | "Analytics나 앱 내부 Firebase SDK는 필요하지 않습니다" 문구 수정 |
| `.gitignore` | 결정 11에 따라 변경 없음 또는 설정 파일 제외 |

**테스트 영향**: `test/app_test.dart` 등 위젯 테스트는 `RepBreathApp(platform: fake)`를 직접 만들며 `main()`을 거치지 않습니다(`test/` 전체에 `runApp`/`main()` 호출 없음 확인). Firebase 초기화를 `main()`에만 두고 위젯은 `CrashReporter` 인터페이스(기본 No-op)를 받게 하면 기존 테스트는 수정 없이 통과할 것으로 예상합니다. **[미검증: 변경 후 `fvm flutter test` 실행 필요]**. 새 단위 테스트: 오류 상태 진입 시 가짜 `CrashReporter`에 1회 기록되는지.

**빌드/CI 시간**: Android는 Gradle 플러그인 2개와 Firebase 의존성으로 의존성 해석·빌드가 소폭 늘어남(측정값 없음). iOS는 첫 빌드 때 firebase-ios-sdk(SwiftPM)를 내려받아 컴파일하므로 **첫 빌드가 눈에 띄게 느릴 수 있음**(측정 **[미검증]**). 이후엔 캐시됨.

---

## (D) 리스크와 주의점

| 리스크 | 내용 | 대응 |
|---|---|---|
| Android 스텁 | 네이티브 오디오가 없으므로 Android 네이티브 크래시는 거의 없음. 수집되는 것은 Dart 오류와 `unsupported` 상태 | 목적이 "iOS 사용자 오류 수집"이라면 Android 등록을 미뤄도 됨 |
| AGP 9 호환성 | AGP 9.0.1, `builtInKotlin=false`, `newDsl=false` 조합에서 Firebase Gradle 플러그인이 정상 동작하는지 미확인. AGP 9.3.1 회귀 이슈 존재 | 적용 직후 `fvm flutter build apk --release`로 확인. 문제 시 Android는 Crashlytics 플러그인 없이 Dart 쪽만 먼저 도입하는 대안 검토 |
| iOS SwiftPM vs CocoaPods | 현재 SwiftPM. Podfile이 없는 상태에서 `flutterfire`가 Podfile 기반 가정으로 수정할 수 있음 | `flutterfire configure` 후 diff 확인. CocoaPods를 새로 도입하지 않는 것을 권장 |
| iOS 타깃 상향 | 13.0 → 15.0 | 사용자 iOS 17이므로 영향 없음. 결정 16 확인 |
| dSYM | Release는 이미 dwarf-with-dsym. 업로드 스크립트가 없으면 스택이 해석되지 않음 | 실제 크래시 후 콘솔에서 심볼화 확인(E) |
| 네이티브 Swift 크래시 | Crashlytics iOS SDK가 링크되면 네이티브 Swift 크래시는 별도 코드 없이 수집됨. Dart 오류는 Flutter 핸들러가 필요 | (C) 반영 |
| 개인정보 | 아래 표 | 사용자 결정 필요 |
| 오류 삼킴 | 현재 `catch (_)` 때문에 전역 핸들러만으로는 사용자 오류 대부분이 수집되지 않음 | (C)의 비치명 보고 추가 |
| 디버거 | Xcode 디버거 연결 상태의 크래시는 보고되지 않음 | 검증은 연결 해제 후 Release로 |
| 기존 README의 검증 한계 | README는 로컬에서 Android Gradle 전체 빌드와 iOS 전체 빌드가 아직 완료되지 않았다고 기록 | 이번 작업 전 현재 빌드가 통과하는지 먼저 확인(이번 조사에서는 빌드 실행 안 함) |

**개인정보/규정 결정 목록 (결정은 사용자 몫)**

1. Apple App Privacy 라벨: Crashlytics는 크래시 데이터, 진단 정보, 설치 UUID 등을 수집. 라벨 항목 갱신 필요 여부(정확한 항목은 Apple/Firebase 최신 문서로 확인 **[미검증]**). 프라이버시 매니페스트는 SDK가 번들하는 경우가 있으나 확인 **[미검증]**.
2. Google Play Data safety 양식: Android를 Play 스토어로 배포할 때만 해당.
3. 동의/옵트아웃: 기본 수집 vs 동의 후 수집. `setCrashlyticsCollectionEnabled`로 제어 가능하며, 동의 후 수집을 택하면 iOS는 `Info.plist`의 `FirebaseCrashlyticsCollectionEnabled=false`, Android는 매니페스트 `firebase_crashlytics_collection_enabled=false`로 기본 비활성화 가능(출처: 공식 Customize 문서, 이번 조사에서 직접 열람하지 않음 **[미검증]**).
4. 한국 개인정보보호법(PIPA): 개인정보 처리방침 고지 여부(법률 검토는 별도).
5. Debug 빌드 수집 여부.
6. 사용자 정의 키/브레드크럼 범위. 개인 데이터 없이 상태·ID만.
7. 비치명 오류 보고 대상 범위(네이티브 오류 스냅샷, TTS 음성 가드 실패, 오디오 중단 실패).

---

## (E) 검증 방법 (코드 반영 후)

1. 정적/단위: `fvm flutter analyze`, `fvm flutter test`, `dart format --output=none --set-exit-if-changed lib test` (CI와 동일).
2. 빌드: `fvm flutter build apk --release`(서명 환경 변수 필요), iOS는 `Runner-Release` 스킴 또는 `fvm flutter build ios --release`. 둘 다 이번 조사에서는 실행하지 않았습니다.
3. 콘솔 활성화: Firebase 콘솔 → Crashlytics는 **첫 크래시/오류가 도착해야** 온보딩이 끝납니다. 물리 기기에 **Release 빌드**를 설치합니다. 디버거를 붙이지 않습니다.
4. 테스트 크래시: 임시 코드로 `FirebaseCrashlytics.instance.crash()` 한 번 호출(또는 `recordError(..., fatal: true)`), 앱을 종료하고 **다시 실행**하면 보고서가 업로드됩니다. 확인 후 임시 코드는 제거합니다. 5분 내 안 보이면 공식 문서의 디버그 로깅 절차 사용.
5. 비치명 보고: 네이티브 `error` 상태를 유발하는 시나리오(예: 오디오 연결 끊김)에서 이벤트가 `recordError`로 기록되는지 확인. 비치명 건은 다음 실행 때 업로드될 수 있습니다.
6. iOS 심볼화: 콘솔 스택트레이스에 Swift 함수명/라인이 보이는지. 안 보이면 dSYM 업로드 단계 로그와 `DEBUG_INFORMATION_FORMAT`을 확인.
7. Android 심볼화/매핑: release 스택트레이스에서 Dart·네이티브 이름이 해석되는지, APK에 `com.google.firebase.crashlytics.mapping_file_id` 리소스가 포함됐는지(AGP 9 이슈 확인 목적). `--split-debug-info`/`--obfuscate`를 사용하면 `firebase crashlytics:symbols:upload` 필요(현재 CI는 사용 안 함).
8. Debug 수집 차단: Debug 빌드에서 이벤트가 전송되지 않는지 확인.

---

## 확인에 사용한 출처

- https://pub.dev/api/packages/firebase_crashlytics, https://pub.dev/api/packages/firebase_core (버전, Dart/Flutter 요구)
- https://pub.dev/packages/firebase_crashlytics/changelog (minSdk 24, SwiftPM, 내장 Kotlin 변경)
- https://raw.githubusercontent.com/firebase/flutterfire/firebase_crashlytics-v6.1.0/packages/firebase_crashlytics/firebase_crashlytics/ios/firebase_crashlytics/Package.swift (iOS 15.0, firebase-ios-sdk 13.2.0)
- https://firebase.google.com/docs/crashlytics/flutter/get-started (설정 절차, 핸들러 코드, 테스트 크래시)
- https://github.com/firebase/firebase-android-sdk/issues/8564 (AGP 9.3.1 매핑 ID 누락 보고)
- 내용은 라이선스 준수를 위해 요약했습니다.
