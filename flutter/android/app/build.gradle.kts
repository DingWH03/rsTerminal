import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("signing.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

fun signingValue(propertyName: String, envName: String): String? =
    keystoreProperties.getProperty(propertyName)?.takeIf { it.isNotBlank() }
        ?: System.getenv(envName)?.takeIf { it.isNotBlank() }

val releaseStoreFile = signingValue("storeFile", "RSTERM_ANDROID_KEYSTORE")
val releaseStorePassword = signingValue("storePassword", "RSTERM_ANDROID_STORE_PASSWORD")
val releaseKeyAlias = signingValue("keyAlias", "RSTERM_ANDROID_KEY_ALIAS")
val releaseKeyPassword = signingValue("keyPassword", "RSTERM_ANDROID_KEY_PASSWORD")
val hasReleaseSigning = listOf(
    releaseStoreFile,
    releaseStorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
).all { !it.isNullOrBlank() }
val releaseSigningError =
    "Android release signing is not configured. Set RSTERM_ANDROID_KEYSTORE, " +
        "RSTERM_ANDROID_STORE_PASSWORD, RSTERM_ANDROID_KEY_ALIAS and " +
        "RSTERM_ANDROID_KEY_PASSWORD, or create an untracked " +
        "flutter/android/signing.properties. See docs/release-process.md."
val wantsReleaseBuild = gradle.startParameter.taskNames.any {
    it.contains("release", ignoreCase = true)
}
if (wantsReleaseBuild && !hasReleaseSigning) {
    throw GradleException(releaseSigningError)
}
// Also fail closed for aggregate tasks such as `assemble` / `build` whose
// task graph pulls in a release variant even though the requested task name
// itself does not contain "release".
val appProject = project
gradle.taskGraph.whenReady {
    val releaseTask = allTasks.firstOrNull { task ->
        task.project == appProject &&
            Regex(
                "^(assemble|bundle|package|install|connected).*Release",
                RegexOption.IGNORE_CASE,
            ).matches(task.name)
    }
    if (releaseTask != null && !hasReleaseSigning) {
        throw GradleException("$releaseSigningError (task ${releaseTask.path})")
    }
}

android {
    namespace = "com.dingvero.rsterminal"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    sourceSets {
        getByName("main") {
            java.srcDirs(
                "src/main/java",
                "../../../third_party/btleplug-android/src/main/java",
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = rootProject.file(releaseStoreFile!!)
                storePassword = releaseStorePassword!!
                keyAlias = releaseKeyAlias!!
                keyPassword = releaseKeyPassword!!
            }
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.dingvero.rsterminal"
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

    buildTypes {
        release {
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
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
