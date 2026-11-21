plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.spotless)
    alias(libs.plugins.roborazzi)
}

android {
    namespace = "dev.local.herdrchat"
    compileSdk = 36

    defaultConfig {
        applicationId = "dev.local.herdrchat"
        minSdk = 29
        targetSdk = 35
        versionCode = 1
        versionName = "0.1.0"
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.systemProperties["robolectric.pixelCopyRenderMode"] = "hardware"
                // 截图回归守门：默认 verify（基线不符即红）。重录基线 = 删旧 png 后跑 recordRoborazziDebug
                it.systemProperties["roborazzi.test.verify"] = "true"
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }
}

roborazzi {
    // 基线提交进仓（verify/record 共用同一目录；重录=删对应 png 再 recordRoborazziDebug）
    outputDir.set(layout.projectDirectory.dir("src/test/resources/roborazzi"))
    generateComposePreviewRobolectricTests {
        enable = true
        packages = listOf("dev.local.herdrchat.ui")
    }
}

spotless {
    kotlin {
        ktlint().editorConfigOverride(
            mapOf("ktlint_standard_function-naming" to "disabled")  // Compose 组件 PascalCase,
        )
        target("src/**/*.kt")
    }
}

dependencies {
    testImplementation(libs.robolectric)
    testImplementation(libs.compose.ui.test.junit4)
    testImplementation(libs.compose.preview.scanner)
    testImplementation(libs.roborazzi.scanner.support)
    val composeBom = platform(libs.androidx.compose.bom)
    implementation(composeBom)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons)
    implementation(libs.compose.richtext.commonmark)
    implementation(libs.compose.richtext.material3)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.androidx.datastore.preferences)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.okhttp)

    debugImplementation(libs.androidx.compose.ui.tooling)
    testImplementation(libs.junit)
}
