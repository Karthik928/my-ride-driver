// Must precede the plugins block. Imported rather than written as
// `java.util.Properties` inline: inside a build script `java` resolves to
// Gradle's own Java extension, not the JDK package.
import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services") apply false
    // END: FlutterFire Configuration
    id("dev.flutter.flutter-gradle-plugin")
}

// Map-rendering key for the GoogleMap widget, injected into the manifest's
// com.google.android.geo.API_KEY placeholder.
//
// Read from local.properties (gitignored) the same way settings.gradle.kts
// already reads flutter.sdk, with a -P property and an environment variable as
// alternatives for CI. It is deliberately NOT defaulted to a literal: a key
// committed to source is extractable from any APK built from it.
//
// Set it in android/local.properties as:
//     GOOGLE_MAPS_API_KEY=your-key-here
// Same shape settings.gradle.kts already uses to read flutter.sdk.
val localProperties = Properties()
val localPropertiesFile = rootProject.file("local.properties")
if (localPropertiesFile.exists()) {
    localPropertiesFile.inputStream().use { stream -> localProperties.load(stream) }
}

val googleMapsApiKey: String =
    (project.findProperty("GOOGLE_MAPS_API_KEY") as String?)
        ?: localProperties.getProperty("GOOGLE_MAPS_API_KEY")
        ?: System.getenv("GOOGLE_MAPS_API_KEY")
        ?: ""

if (googleMapsApiKey.isEmpty()) {
    // Loud, because the failure it causes otherwise is a silently blank grey
    // map at runtime with nothing in the build log to explain it.
    logger.warn(
        "\n**************************************************************\n" +
        "WARNING: GOOGLE_MAPS_API_KEY is not set.\n" +
        "The map will render blank in this build.\n" +
        "Add it to android/local.properties:\n" +
        "    GOOGLE_MAPS_API_KEY=your-key-here\n" +
        "**************************************************************\n"
    )
}

android {
    namespace = "com.karthik.myride.driver"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // ✅ Required by flutter_local_notifications
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.karthik.myride.driver"
        manifestPlaceholders["GOOGLE_MAPS_API_KEY"] = googleMapsApiKey
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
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

dependencies {
    // ✅ Required for core library desugaring (flutter_local_notifications needs this)
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")

    // NotificationCompat / ContextCompat. Pinned rather than left to transitive
    // resolution because the ride offer notification uses
    // setForegroundServiceBehavior, which only exists from core 1.6.0.
    implementation("androidx.core:core-ktx:1.13.1")

    // FusedLocationProvider
    implementation("com.google.android.gms:play-services-location:21.3.0")

    // OkHttp
    implementation("com.squareup.okhttp3:okhttp:4.12.0")

    // WorkManager
    implementation("androidx.work:work-runtime-ktx:2.9.1")

    // Lifecycle Service
    implementation("androidx.lifecycle:lifecycle-service:2.8.7")

    // Coroutines
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.8.1")

    // FCM
    implementation("com.google.firebase:firebase-messaging:24.0.0")
}

// Firebase Dart options are configured separately. Apply Google Services only
// when a developer has supplied the matching, untracked Android config file.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}