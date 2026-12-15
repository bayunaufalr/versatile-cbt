import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingProperties = Properties()
val signingPropertiesFile = rootProject.file("key.properties")
if (signingPropertiesFile.exists()) {
    FileInputStream(signingPropertiesFile).use { signingProperties.load(it) }
}
val hasReleaseSigning = signingPropertiesFile.exists() &&
    listOf("storeFile", "storePassword", "keyAlias", "keyPassword").all {
        !signingProperties.getProperty(it).isNullOrBlank()
    }
// Konfigurasi signing release hanya dibuat jika keystore permanen tersedia.
// Build debug tetap dapat dijalankan tanpa keystore release.
android {
    namespace = "com.versatile.cbt"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.versatile.cbt"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                keyAlias = signingProperties.getProperty("keyAlias")
                keyPassword = signingProperties.getProperty("keyPassword")
                storePassword = signingProperties.getProperty("storePassword")
                storeFile = signingProperties.getProperty("storeFile")?.let { rootProject.file(it) }
            }
        }
    }

    buildTypes {
        release {
            // Release hanya memakai kunci permanen, tidak memakai debug signing.
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

// Periksa nama task yang diminta sebelum konfigurasi selesai.
// Cara ini tidak memakai callback TaskGraph atau lambda TaskCollection,
// sehingga kompatibel dengan Kotlin DSL dan Gradle versi baru.
val requestedGradleTasks = gradle.startParameter.taskNames.joinToString(" ")
val releaseBuildRequested = requestedGradleTasks.contains("release", ignoreCase = true)

if (releaseBuildRequested && !hasReleaseSigning) {
    throw GradleException(
        "Release signing belum dikonfigurasi. Jalankan tool/prepare_android_signing.ps1 " +
            "dan gunakan keystore permanen yang sama untuk setiap pembaruan APK."
    )
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
