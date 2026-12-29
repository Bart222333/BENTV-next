import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

val signingProps = Properties().apply {
    val externalProps = file("${System.getProperty("user.home")}/.config/codesigning/bentv-signing.properties")
    val localProps = rootProject.file("signing.properties")
    val target = when {
        localProps.exists() -> localProps
        externalProps.exists() -> externalProps
        else -> null
    }
    target?.inputStream()?.use { load(it) }
}

android {
    namespace = "local.bart222.bentv"
    compileSdk = 34

    defaultConfig {
        applicationId = "local.bart222.bentv"
        minSdk = 26
        targetSdk = 34
        versionCode = 2
        versionName = "0.2.0"
    }

    signingConfigs {
        val storePath = System.getenv("ANDROID_KEYSTORE_PATH")
            ?: signingProps.getProperty("storeFile")
        val storePwd = System.getenv("ANDROID_KEYSTORE_PASSWORD")
            ?: signingProps.getProperty("storePassword")
        val aliasName = System.getenv("ANDROID_KEY_ALIAS")
            ?: signingProps.getProperty("keyAlias")
        val keyPwd = System.getenv("ANDROID_KEY_PASSWORD")
            ?: signingProps.getProperty("keyPassword")

        if (!storePath.isNullOrBlank() && file(storePath).exists() && !storePwd.isNullOrBlank()) {
            create("release") {
                storeFile = file(storePath)
                storePassword = storePwd
                keyAlias = aliasName
                keyPassword = keyPwd
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfigs.findByName("release")?.let { signingConfig = it }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildFeatures {
        compose = true
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.6")
    implementation("androidx.activity:activity-compose:1.9.2")

    implementation(platform("androidx.compose:compose-bom:2024.09.00"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")

    implementation("androidx.media3:media3-exoplayer:1.4.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.4.1")
    implementation("androidx.media3:media3-ui:1.4.1")
    implementation("androidx.media3:media3-datasource-okhttp:1.4.1")

    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")

    testImplementation("junit:junit:4.13.2")
}
