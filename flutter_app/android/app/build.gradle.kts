import java.io.FileInputStream
import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val releaseStoreFilePath = keystoreProperties.getProperty("storeFile")?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?: System.getenv("KEYSTORE_PATH")?.trim()?.takeIf { it.isNotEmpty() }
val releaseStorePassword = keystoreProperties.getProperty("storePassword")
    ?.takeIf { it.isNotEmpty() }
    ?: System.getenv("KEYSTORE_PASSWORD")?.takeIf { it.isNotEmpty() }
val releaseKeyAlias = keystoreProperties.getProperty("keyAlias")?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?: System.getenv("KEY_ALIAS")?.trim()?.takeIf { it.isNotEmpty() }
val releaseKeyPassword = keystoreProperties.getProperty("keyPassword")
    ?.takeIf { it.isNotEmpty() }
    ?: System.getenv("KEY_PASSWORD")?.takeIf { it.isNotEmpty() }

val resolvedReleaseStoreFile = releaseStoreFilePath?.let { path ->
    val appRelativeOrAbs = file(path)
    if (appRelativeOrAbs.exists()) appRelativeOrAbs else rootProject.file(path)
}
val hasCompleteReleaseSigning = resolvedReleaseStoreFile != null &&
    resolvedReleaseStoreFile.exists() &&
    releaseStorePassword != null &&
    releaseKeyAlias != null &&
    releaseKeyPassword != null

android {
    namespace = "com.campusstay.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.campusstay.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasCompleteReleaseSigning) {
            create("release") {
                storeFile = resolvedReleaseStoreFile
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        debug {
            signingConfig = signingConfigs.getByName("debug")
        }
        release {
            signingConfig = signingConfigs.findByName("release")
        }
    }
}

// Fail closed if any release build task is executed without valid release signing credentials
tasks.matching { it.name.contains("Release") }.configureEach {
    doFirst {
        if (!hasCompleteReleaseSigning) {
            throw GradleException(
                "Release signing configuration is incomplete or keystore file is missing. " +
                    "Provide flutter_app/android/key.properties or KEYSTORE_PATH, KEYSTORE_PASSWORD, KEY_ALIAS, and KEY_PASSWORD."
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
