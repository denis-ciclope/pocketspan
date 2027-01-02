import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// The release key lives outside the project. Without it the release APK is left unsigned.
val signing = Properties().apply {
    providers.environmentVariable("POCKETSPAN_SIGNING").orNull?.let { file(it).inputStream().use(::load) }
}

android {
    namespace = "dev.pocketspan"
    compileSdk { version = release(37) { minorApiLevel = 1 } }
    defaultConfig {
        applicationId = "dev.pocketspan"
        minSdk = 34
        // 37 will need the ACCESS_LOCAL_NETWORK permission.
        targetSdk = 36
        versionCode = 2
        versionName = "0.1.1"
    }
    if (!signing.isEmpty) {
        signingConfigs.create("release") {
            storeFile = file(signing.getProperty("storeFile"))
            storePassword = signing.getProperty("storePassword")
            keyAlias = signing.getProperty("keyAlias")
            keyPassword = signing.getProperty("keyPassword")
        }
        buildTypes.getByName("release").signingConfig = signingConfigs.getByName("release")
    }
    buildFeatures { compose = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation(project(":core"))
    implementation(platform("androidx.compose:compose-bom:2026.12.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.1")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    // The scanner brings an old Fragment that breaks permission requests.
    constraints { implementation("androidx.fragment:fragment:1.8.9") }
}
