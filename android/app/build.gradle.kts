import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release key lives outside the repo (~/.config/one-tracker); android/
// key.properties points at it and is git-ignored. Without it, release builds
// fall back to the debug key so a fresh checkout still builds.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

val playBuild = System.getenv("PLAY_BUILD") == "true"

// The APK on GitHub releases (tool/build_public.sh): normal name and icon, no DEV badge.
val publicBuild = System.getenv("PUBLIC_BUILD") == "true"

android {
    namespace = "com.autosplit.auto_split"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Needed by flutter_local_notifications.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // Google Play build (PLAY_BUILD=true, tool/build_play.sh): our Play apps are zero.one.two.<product>.
        // Sideloaded APKs keep com.autosplit.auto_split so existing installs still update.
        applicationId = if (playBuild) "zero.one.two.tracker" else "com.autosplit.auto_split"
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
        // Dev builds say "(Dev)" so they're easy to tell from the Play install.
        manifestPlaceholders["appLabel"] = if (playBuild || publicBuild) "One Tracker" else "One Tracker (Dev)"
    }

    // The APK is sideloaded, not served from Play, so nothing compresses it
    // on the way. Compressing the native libraries (the Flutter engine and the
    // app's compiled Dart) roughly halves the file; Android unpacks them once
    // at install.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // Builds are 64-bit ARM only (every phone sold in years). Drop the
            // 32-bit and emulator copies plugins ship, so no other phone
            // thinks it can run this APK.
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86_64/**", "lib/x86/**")
        }
    }

    signingConfigs {
        if (keyProps.isNotEmpty()) {
            create("release") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    // Play build drops the adb-only test hook (src/play/AndroidManifest.xml).
    if (playBuild) sourceSets.getByName("release").manifest.srcFile("src/play/AndroidManifest.xml")
    // Dev builds get the launcher icon with a DEV badge (src/dev/res).
    // Build-type resources override main, so the Play build keeps the plain icon.
    else if (!publicBuild) sourceSets.matching { it.name in listOf("debug", "profile", "release") }
        .configureEach { res.srcDir("src/dev/res") }

    buildTypes {
        release {
            if (playBuild && keyProps.isEmpty()) throw GradleException("PLAY_BUILD needs the upload key (android/key.properties)")
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    testImplementation("junit:junit:4.13.2")
}
