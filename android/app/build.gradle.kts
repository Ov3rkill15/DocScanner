plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.coba_aplikasi_flutter"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.example.coba_aplikasi_flutter"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
            // Keep ML Kit classes that R8 tries to strip
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.activity:activity-ktx:1.8.2")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("com.google.android.gms:play-services-mlkit-text-recognition:19.0.0")
    implementation("com.google.android.gms:play-services-mlkit-document-scanner:16.0.0")
    testImplementation("junit:junit:4.13.2")
}

// Flutter does not build the Rust library, so an older one can end up in the APK. The app would
// then stop at its logo.
val checkRustLibrary by tasks.registering {
    val abis = mapOf(
        "android-arm" to "armeabi-v7a",
        "android-arm64" to "arm64-v8a",
        "android-x64" to "x86_64",
    )
    val targets = (project.findProperty("target-platform") as String?)?.split(",") ?: abis.keys
    val libraries = targets.mapNotNull { abis[it] }
        .map { file("src/main/jniLibs/$it/libdocscanner_core.so") }
    val rust = rootProject.file("../rust")
    val sources = fileTree(rust) { include("src/**", "Cargo.toml", "Cargo.lock") }
    doLast {
        val changed = sources.files.maxOf { it.lastModified() }
        val old = libraries.filter { !it.exists() || it.lastModified() < changed }
        if (old.isNotEmpty()) {
            throw GradleException(
                "Library Rust belum dirakit ulang: ${old.joinToString { it.parentFile.name }}. " +
                    "Jalankan `cargo ndk` di folder rust, lihat README.md."
            )
        }
    }
}
tasks.named("preBuild") { dependsOn(checkRustLibrary) }
