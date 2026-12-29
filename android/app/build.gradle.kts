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

val abiOf = mapOf(
    "android-arm" to "armeabi-v7a",
    "android-arm64" to "arm64-v8a",
    "android-x64" to "x86_64",
)
val requestedAbis = (project.findProperty("target-platform") as String?)
    ?.split(",")?.mapNotNull { abiOf[it] }
    ?: abiOf.values.toList()
val releaseAbis = requestedAbis.filter { it != "x86_64" }.ifEmpty { requestedAbis }

// Phones have an ARM processor. Only the emulator uses x86, and the release APK would carry 18 MB of
// ML Kit for it. Flutter sets defaultConfig.ndk.abiFilters itself, and a build type can only add to
// that, so the release variant leaves the libraries out while packaging. The same goes for libraries
// of an ARM processor that --target-platform does not ask for. A release build for nothing but x86_64
// (`flutter run --release` on an emulator) keeps those.
androidComponents {
    onVariants { variant ->
        val isRelease = variant.buildType == "release"
        if (isRelease) {
            val unused = abiOf.values + "x86" - releaseAbis.toSet()
            variant.packaging.jniLibs.excludes.addAll(unused.map { "lib/$it/**" })
            // With --split-per-abi there would be an APK without any library.
            variant.outputs
                .filter { output -> output.filters.any { it.identifier in unused } }
                .forEach { it.enabled.set(false) }
        }

        // Flutter does not build the Rust library, so an older one can end up in the APK. The app
        // would then stop at its logo.
        val name = variant.name.replaceFirstChar { it.uppercase() }
        val libraries = (if (isRelease) releaseAbis else requestedAbis)
            .map { file("src/main/jniLibs/$it/libdocscanner_core.so") }
        val sources = fileTree(rootProject.file("../rust")) {
            include("src/**", "Cargo.toml", "Cargo.lock")
        }
        val check = tasks.register("checkRustLibrary$name") {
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
        tasks.matching { it.name == "pre${name}Build" }.configureEach { dependsOn(check) }
    }
}
