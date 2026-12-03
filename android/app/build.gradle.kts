import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Applying google-services without the JSON file hard-fails the build, which
// would leave the project unbuildable until someone visits the Firebase
// console. Apply it only once the file is actually present; `PushService`
// degrades gracefully in the meantime and the app still opens the site.
val googleServicesJson = file("google-services.json")
if (googleServicesJson.exists()) {
    apply(plugin = "com.google.gms.google-services")
} else {
    logger.warn(
        "\n[analysis_hms] android/app/google-services.json not found - push " +
        "notifications and device verification will NOT work. Add the Android " +
        "app (package com.analysishms.analysis_hms) to Firebase project " +
        "myapplication-e8438 and download the file.\n"
    )
}

// Release signing. Credentials live in android/key.properties, which is
// gitignored (see android/.gitignore). Absent that file the release build
// falls back to debug keys, which Google Play rejects - the build warns loudly.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties: Properties? =
    if (keystorePropertiesFile.exists()) {
        Properties().apply {
            keystorePropertiesFile.inputStream().use { load(it) }
        }
    } else {
        null
    }

android {
    namespace = "com.analysishms.analysis_hms"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications uses java.time APIs that need
        // desugaring below API 26.
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.analysishms.analysis_hms"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // flutter_inappwebview and firebase_messaging both require 21+;
        // 23 avoids the multidex/desugaring dance on older toolchains.
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            keystoreProperties?.let { props ->
                // storeFile may be absolute, or relative to android/ or android/app/.
                props.getProperty("storeFile")?.let { path ->
                    val candidates = listOf(
                        File(path),
                        File(rootProject.projectDir, path),
                        File(projectDir, path),
                    )
                    storeFile = candidates.firstOrNull { it.isFile }
                        ?: throw GradleException(
                            "key.properties storeFile not found: $path"
                        )
                }
                storePassword = props.getProperty("storePassword")
                keyAlias = props.getProperty("keyAlias")
                keyPassword = props.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystoreProperties != null) {
                signingConfigs.getByName("release")
            } else {
                logger.warn(
                    "\n[analysis_hms] android/key.properties missing - signing " +
                    "release with DEBUG keys. Google Play will reject this " +
                    "artifact. See https://flutter.dev/to/reference-keystore\n"
                )
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
