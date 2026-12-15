import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
    id("org.jetbrains.kotlin.android") apply false
}

val agpMajor = com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION.substringBefore('.').toInt()
val usesBuiltInKotlin = project.findProperty("android.builtInKotlin") == "true"
if (agpMajor < 9 || !usesBuiltInKotlin) {
    apply(plugin = "org.jetbrains.kotlin.android")
}

android {
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    namespace = "pl.leancode.patrol.e2e_app"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "pl.leancode.patrol.e2e_app"
        minSdk = 24
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["mapsApiKey"] = System.getenv("MAPS_API_KEY") ?: ""
        testInstrumentationRunner = "pl.leancode.patrol.PatrolJUnitRunner"
        testInstrumentationRunnerArguments["clearPackageData"] = "true"

    }

    // POC droidsim: release build fails lintVitalRelease on the MockLocation manifest entry.
    lint {
        checkReleaseBuilds = false
    }

    // POC droidsim: debug (JIT) Flutter cannot run there, so the test APK must target release.
    testBuildType = System.getenv("PATROL_TEST_BUILD_TYPE") ?: "debug"

    testOptions {
        execution = "ANDROIDX_TEST_ORCHESTRATOR"
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

plugins.withId("org.jetbrains.kotlin.android") {
    project.extensions.configure(org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension::class.java) {
        compilerOptions {
            jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.3")
    androidTestUtil("androidx.test:orchestrator:1.5.1")
    if (System.getenv("PATROL_TEST_BUILD_TYPE") == "release") {
        "releaseImplementation"(project(":patrol"))
    }
}
