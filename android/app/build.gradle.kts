plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.spotless)
    alias(libs.plugins.roborazzi)
    alias(libs.plugins.protobuf)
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
                // 截图回归守门：默认 verify（基线不符即红）。重录基线 = 删旧 png 后跑 recordRoborazziDebug。
                // 规则从 roborazzi.output.dir 找基线（roborazzi{} 的 outputDir 只作用于
                // record/verify 两个 task，不注入单测 JVM——漏了这条守门会静默变假绿）
                it.systemProperties["roborazzi.test.verify"] = "true"
                it.systemProperties["roborazzi.output.dir"] =
                    project.layout.projectDirectory
                        .dir("src/test/resources/roborazzi").asFile.absolutePath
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

// grpc-kotlin 桩生成（06 票）：java 消息 + kotlin DSL + gRPC 双桩。
// 依赖由 protobuf 插件从 maven 拉（protoc / grpc 插件 jar），改 proto 后直接 assemble 即重生成。
// proto 单一源：app/src/main/proto 是指向仓库根 HerdrBridgeKit/Protos 的符号链接
// （本仓 Mac-only 开发；Windows checkout 会把 symlink 降级成普通文本文件——届时改用
// sourceSets srcDir 指向仓库根即可，生成逻辑不动）。
protobuf {
    protoc {
        artifact = "com.google.protobuf:protoc:${libs.versions.protobuf.get()}"
    }
    plugins {
        // java 服务端点 stub（unary 挂起扩展由 grpc-kotlin 提供）
        create("grpc") {
            artifact = "io.grpc:protoc-gen-grpc-java:${libs.versions.grpc.get()}"
        }
        create("grpckt") {
            artifact = "io.grpc:protoc-gen-grpc-kotlin:${libs.versions.grpcKotlin.get()}:jdk8@jar"
        }
    }
    generateProtoTasks {
        all().forEach { task ->
            task.builtins {
                create("java")
                create("kotlin")
            }
            task.plugins {
                create("grpc")
                create("grpckt")
            }
        }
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
    // widget 测试：Robolectric 建小部件会走真实生命周期（onEnabled → Worker.enqueue），WorkManager 要能在测试里起
    testImplementation(libs.androidx.work.testing)
    val composeBom = platform(libs.androidx.compose.bom)
    implementation(composeBom)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons)
    // pad 双栏（android-pad 01 票铺路；消费者 02 票）
    implementation(libs.androidx.compose.material3.adaptive)
    implementation(libs.androidx.compose.material3.adaptive.navigation)
    implementation(libs.haze)
    implementation(libs.compose.richtext.commonmark)
    implementation(libs.compose.richtext.material3)
    // 显式引 commonmark（richtext 传递同版）：markdownSafe 预检直接用 Parser（02 票）；
    // 三个 ext 与 richtext 渲染路径同款（同 AST 形状，预检才不偏）
    implementation(libs.commonmark)
    implementation(libs.commonmark.ext.gfm.tables)
    implementation(libs.commonmark.ext.gfm.strikethrough)
    implementation(libs.commonmark.ext.autolink)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.androidx.datastore.preferences)
    implementation(libs.androidx.work.runtime.ktx)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.androidx.camera.camera2)
    implementation(libs.androidx.camera.lifecycle)
    implementation(libs.androidx.camera.view)
    implementation(libs.zxing.core)
    implementation(libs.grpc.kotlin.stub)
    implementation(libs.grpc.okhttp)
    implementation(libs.grpc.protobuf)
    implementation(libs.protobuf.kotlin)
    implementation(libs.javax.annotation)

    debugImplementation(libs.androidx.compose.ui.tooling)
    testImplementation(libs.junit)
}
