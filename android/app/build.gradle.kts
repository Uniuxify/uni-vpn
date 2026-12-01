import java.security.MessageDigest

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val libXray = rootProject.file("../runtime/libxray/v26.10.31/libXray.aar")
val verifyLibXray by tasks.registering {
    inputs.file(libXray).optional()
    doLast {
        check(libXray.isFile) { "Run scripts/install-android-xray.ps1 before building Android." }
        val digest = MessageDigest.getInstance("SHA-256")
        libXray.inputStream().buffered().use { input ->
            val chunk = ByteArray(65536)
            while (true) {
                val count = input.read(chunk)
                if (count < 0) break
                digest.update(chunk, 0, count)
            }
        }
        val hash = digest.digest().joinToString("") { "%02x".format(it) }
        check(hash == "4c90532f61ff8363e7fcf52e064ff1aa66d065e06afbadc0ea4c6acf384c452f") {
            "Android libXray AAR checksum mismatch."
        }
    }
}
tasks.named("preBuild") { dependsOn(verifyLibXray) }

dependencies {
    implementation(files(libXray))
}

android {
    namespace = "io.github.uniuxify.uni_vpn_client"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.uniuxify.uni_vpn_client"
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

}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
