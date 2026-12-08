plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.songyaning.openlistplayer"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.songyaning.openlistplayer"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // 最低 Android 8.0（设计共识）
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    packaging {
        jniLibs {
            // OpenP2P 的 AAR 四种 ABI 都带；只保留手机和电视盒子会用到的两种 ARM 架构
            // （ndk.abiFilters 在 AGP 9 下对 AAR 传递的 jni 库不生效，靠打包期剔除）
            excludes += listOf("lib/x86/**", "lib/x86_64/**")
            // Flutter 引擎只编 target-platform 指定的 ABI：没编 android-arm 时 libflutter.so / libapp.so 没有
            // 32 位版本，AAR 带进来的 armeabi-v7a 库在哪都加载不到（64 位机走 arm64，32 位机缺引擎起不来），
            // 一并剔除（2026-12-08 实测省约 23MB）。带上 android-arm 的构建照常保留，32 位盒子不受影响；
            // 属性缺省值与 Flutter 插件的默认平台（三平台全编）一致。只编 android-arm 时反过来会带着用不到的
            // arm64 库，项目不出这种包，未做对称处理。
            val flutterTargets =
                (findProperty("target-platform") as String?) ?: "android-arm,android-arm64,android-x64"
            if ("android-arm" !in flutterTargets.split(',')) {
                excludes += "lib/armeabi-v7a/**"
            }
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
