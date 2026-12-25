plugins {
    id("com.android.application") version "8.9.1"
    id("org.jetbrains.kotlin.android") version "2.1.20"
    id("org.jetbrains.kotlin.plugin.compose") version "2.1.20"
}

// The developer's local 511 key can be shared with the iOS build.
val key = providers.environmentVariable("TRANSIT_511_KEY").orNull
    ?: rootProject.file("../Config/Secrets.xcconfig").takeIf { it.isFile }
        ?.useLines { lines ->
            lines.mapNotNull { line ->
                line.substringBefore("//").split("=", limit = 2).takeIf {
                    it.size == 2 && it[0].trim() == "TRANSIT_511_KEY"
                }?.get(1)?.trim()
            }.firstOrNull()
        }
    ?: ""

android {
    namespace = "com.local.transitsf"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.local.transitsf"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "1.0"
        buildConfigField("String", "TRANSIT_511_KEY", "\"${key.replace("\\", "\\\\").replace("\"", "\\\"")}\"")
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    sourceSets.getByName("main").assets.srcDir(rootProject.file("../Transit/Resources"))

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    jvmToolchain(17)
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.04.01"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.customview:customview:1.2.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.1")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250107")
}
