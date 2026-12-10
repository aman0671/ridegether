import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Reads the Google Maps/Navigation API key from the git-ignored secrets.properties (falls back to
// local.defaults.properties). Read directly rather than via the Secrets Gradle Plugin, which does not
// inject manifestPlaceholders correctly against this project's AGP/Gradle version.
val secretsProperties = Properties().apply {
    val secretsFile = file("secrets.properties")
    val defaultsFile = file("local.defaults.properties")
    val source = if (secretsFile.exists()) secretsFile else defaultsFile
    source.inputStream().use { load(it) }
}
val mapsKeyFromProperties = secretsProperties.getProperty("MAPS_API_KEY")
val mapsKeyFromEnvironment = System.getenv("MAPS_API_KEY")
val mapsApiKey = listOf(mapsKeyFromProperties, mapsKeyFromEnvironment)
    .firstOrNull { key ->
        !key.isNullOrBlank() &&
            !key.contains("YOUR_", ignoreCase = true) &&
            !key.contains("PLACEHOLDER", ignoreCase = true) &&
            !key.contains("CHANGE_ME", ignoreCase = true)
    }
    .orEmpty()

// Release/upload signing credentials live in the git-ignored android/key.properties (see
// key.properties.example). Left empty when absent so debug/profile builds are unaffected;
// Gradle will fail the release signing task itself if a release build is attempted without it.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        keystorePropertiesFile.inputStream().use { load(it) }
    }
}

android {
    namespace = "app.ridegether.ridegether_v2"
    // flutter.compileSdkVersion resolves to 35 here, but flutter_plugin_android_lifecycle (pulled in
    // by google_navigation_flutter) requires compiling against API 36+.
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Required by google_navigation_flutter because minSdk (24) is below API 34.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "app.ridegether.mobile"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["MAPS_API_KEY"] = mapsApiKey
        manifestPlaceholders["PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER"] =
            secretsProperties.getProperty("PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER", "0")
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    lint {
        // local.properties is git-ignored, machine-generated, and never shipped; its Windows
        // path escaping is not something the project can or should "fix".
        disable += "PropertyEscape"
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
    implementation("androidx.car.app:app:1.7.0")
    implementation("com.google.android.libraries.navigation:navigation:7.9.0")
    implementation("com.google.android.play:integrity:1.6.0")
    testImplementation("junit:junit:4.13.2")
    constraints {
        implementation("com.google.guava:guava:33.7.2-android")
        implementation("com.google.protobuf:protobuf-javalite:3.25.8")
    }
}


flutter {
    source = "../.."
}
