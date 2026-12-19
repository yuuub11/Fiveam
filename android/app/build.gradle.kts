import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: android/key.properties + upload keystore (both stay off
// GitHub). Without them a release build stops with an error. A test build
// (for example CI without the keystore) may use the debug key only when
// the environment variable FIVEAM_ALLOW_DEBUG_SIGNING=true is set.
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) FileInputStream(f).use { load(it) }
}
// All four values must be there: a partial key.properties fails with a
// clear message instead of a null cast in the signing block.
val releaseKeyNames = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val missingReleaseKeys = releaseKeyNames.filter {
    keystoreProperties.getProperty(it).isNullOrBlank()
}
if (keystoreProperties.containsKey("storeFile") && missingReleaseKeys.isNotEmpty()) {
    throw GradleException(
        "android/key.properties is missing: " + missingReleaseKeys.joinToString(", ")
    )
}
val hasReleaseKey = missingReleaseKeys.isEmpty()
val allowDebugSigning = System.getenv("FIVEAM_ALLOW_DEBUG_SIGNING") == "true"
val releaseTaskRequested = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true)
}
if (releaseTaskRequested && !hasReleaseKey && !allowDebugSigning) {
    throw GradleException(
        "Release signing: android/key.properties is missing. " +
        "Add it, or set FIVEAM_ALLOW_DEBUG_SIGNING=true for a test build."
    )
}

android {
    namespace = "app.fiveam"
    // flutter_local_notifications 23 and permission_handler 13 need 37.
    // targetSdk stays at the Flutter default (36, the Play requirement).
    compileSdk = 37
    ndkVersion = "30.0.16248370"

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.fiveam"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // The UI has two languages: library translations for others only add size.
    androidResources {
        localeFilters += listOf("en", "uk")
    }

    // window_manager (Windows only) builds its native core for every target.
    // Android never calls it: every windowManager call checks the platform.
    packaging {
        jniLibs {
            excludes += "**/libcnativeapi.so"
        }
    }

    signingConfigs {
        create("release") {
            if (hasReleaseKey) {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Never sign a release with the debug key unless asked for a test
            // build. Without the key the output is unsigned, not debug-signed.
            signingConfig = if (hasReleaseKey)
                signingConfigs.getByName("release")
            else if (allowDebugSigning)
                signingConfigs.getByName("debug")
            else
                null
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    // Off on this Windows PC: the plugins are on drive C: (pub cache) and
    // the project on D:, and Android lint fails before it starts ("this and
    // base files have different roots"). On CI (one drive, CI=true) release
    // builds run the fatal-issue check and print what it finds in the log;
    // it does not stop the build, so a lint-only issue cannot block staging.
    lint {
        checkReleaseBuilds = System.getenv("CI") == "true"
        abortOnError = false
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // JVM unit tests of NativeLogic (src/test). The Android org.json is
    // only a stub on the JVM, so the tests get the real one.
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}

flutter {
    source = "../.."
}
