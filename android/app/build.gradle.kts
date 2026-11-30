import java.io.File

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.kimcookk.rep_breath"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kts.beatfitapp"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val signingPath = System.getenv("ANDROID_KEYSTORE_PATH")
    signingConfigs {
        if (!signingPath.isNullOrBlank()) {
            create("distribution") {
                storeFile = File(signingPath)
                storePassword = System.getenv("ANDROID_STORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
            }
        }
    }
    buildFeatures {
        buildConfig = true
    }
    buildTypes {
        // Engine logging (tag RepEngine) is on for debug and profile builds (profile is used for
        // timing runs) and off for release.
        configureEach {
            buildConfigField("boolean", "ENGINE_LOG", if (name == "release") "false" else "true")
        }
        release {
            if (!signingPath.isNullOrBlank()) {
                signingConfig = signingConfigs.getByName("distribution")
            }
        }
    }
    // Never fall back to a debug certificate for a release distribution.
    if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }) {
        require(!signingPath.isNullOrBlank()) { "Set ANDROID_KEYSTORE_PATH and signing passwords before release builds." }
    }

}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    // Real org.json for the JVM tests (android.jar only ships stubs).
    testImplementation("org.json:json:20240303")
}
flutter {
    source = "../.."
}
