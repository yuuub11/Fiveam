import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) FileInputStream(f).use { load(it) }
}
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

    androidResources {
        localeFilters += listOf("en", "uk")
    }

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
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}

flutter {
    source = "../.."
}
