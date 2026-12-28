import java.io.FileInputStream
import java.time.LocalDate
import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// OPPO issues these production values during integration. Keep them out of source control;
// Debug uses Example.Progress only if approved identifiers are absent; release never uses the sample.
val oppoFluidCloudIntentName = providers.gradleProperty("oppoFluidCloudIntentName").orNull.orEmpty()
val oppoFluidCloudLauncherServiceId = providers.gradleProperty("oppoFluidCloudLauncherServiceId").orNull.orEmpty()
val oppoFluidCloudServiceId = providers.gradleProperty("oppoFluidCloudServiceId").orNull.orEmpty()
// OS14 needs a real HTTPS image asset in capsule.legacyImg (OPPO Progress template).
val oppoFluidCloudLegacyIconUrl = providers.gradleProperty("oppoFluidCloudLegacyIconUrl").orNull.orEmpty()
fun buildConfigString(value: String): String = groovy.json.JsonOutput.toJson(value)
val buildDate = LocalDate.now().toString()

android {
    namespace = "com.ffmpegpp.ffmpegpp_gui"
    buildFeatures {
        buildConfig = true
        compose = true
    }

    compileSdk = 36
    testOptions.unitTests.isIncludeAndroidResources = true

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ffmpegpp.ffmpegpp_gui"
        // Android 8.0+；ffmpeg/ffprobe 以 arm64 静态可执行文件内置
        minSdk = 26
        targetSdk = 36
        versionCode = 3
        versionName = "6.0.0-beta3"
        buildConfigField("String", "BUILD_DATE", buildConfigString(buildDate))
        buildConfigField("String", "OPPO_FLUID_CLOUD_INTENT_NAME", buildConfigString(oppoFluidCloudIntentName))
        buildConfigField("String", "OPPO_FLUID_CLOUD_LAUNCHER_SERVICE_ID", buildConfigString(oppoFluidCloudLauncherServiceId))
        buildConfigField("String", "OPPO_FLUID_CLOUD_SERVICE_ID", buildConfigString(oppoFluidCloudServiceId))
        buildConfigField("String", "OPPO_FLUID_CLOUD_LEGACY_ICON_URL", buildConfigString(oppoFluidCloudLegacyIconUrl))
        ndk { abiFilters.add("arm64-v8a") }
    }

    signingConfigs {
        // 仅当 key.properties 存在时才填正式签名（字段缺失会报错，
        // 所以放在 if 里，避免无签名配置的环境构建失败）。
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Only ship referenced Compose icons and resources. The optimized
            // Android rules also preserve NativeTransport's JNI entry points.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))

            // 有正式签名用正式签名；没有（CI / 本地出测试包）回退 debug，
            // 并在构建日志里给一句可检索的提醒，防止误把 debug 签名包当 release 发布。
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                signingConfig = signingConfigs.getByName("debug")
                println("WARNING: android/key.properties not found — release build is signed with the DEBUG key. Do not publish this artifact.")
            }
        }
    }

    // PackageManager must extract the CLI executables into nativeLibraryDir.
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("org.nanohttpd:nanohttpd:2.3.1")
    implementation("androidx.core:core-ktx:1.16.0")
    implementation("androidx.activity:activity-compose:1.12.3")
    implementation("androidx.compose.foundation:foundation:1.10.3")
    implementation("androidx.compose.material3:material3:1.4.0")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation("io.github.kyant0:backdrop:1.0.6")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    testImplementation("org.robolectric:robolectric:4.16.1")
    testImplementation("androidx.compose.ui:ui-test-junit4:1.10.3")
    debugImplementation("androidx.compose.ui:ui-test-manifest:1.10.3")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}

tasks.withType<Test>().configureEach {
    maxHeapSize = "1250m"
    providers.gradleProperty("nativeHostDir").orNull?.let { dir ->
        systemProperty("java.library.path", file(dir).absolutePath)
        systemProperty("ffmpegpp.host", "true")
    }
    systemProperty("robolectric.dependency.repo.url", "https://repo.maven.apache.org/maven2")
}
