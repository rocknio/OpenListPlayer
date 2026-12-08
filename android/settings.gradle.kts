pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}

include(":app")

dependencyResolutionManagement {
    repositories {
        // OpenP2P 官方 AAR 的本地 Maven 仓库，与 build.gradle.kts 里 allprojects 声明的是同一个。
        // 有些开发机的 ~/.gradle/init.gradle 为了走镜像把仓库模式设成 PREFER_SETTINGS，
        // 这时各 project 自己声明的仓库会被整体忽略（Windows / Git Bash 机器即如此），
        // :openp2p_android 解析 cn.openp2p:openp2p 时只剩远程镜像可查，构建直接失败。
        // settings 级的声明在两种模式下都生效；默认的 PREFER_PROJECT 模式下 project 仓库
        // 优先，这条不参与解析，行为不变。
        maven {
            name = "openp2pLocal"
            url = uri(File(settingsDir, "../packages/openp2p_android/android/repo").canonicalFile.toURI())
        }
    }
}
