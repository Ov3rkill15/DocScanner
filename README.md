# DocScanner

DocScanner is an Android app for scanning, editing, organizing, and sharing documents. The interface is written in Flutter, the camera, image, and PDF work in Rust, and the Android integration in Kotlin.

The app's interface is in Indonesian.

Current version: **2.3.1** ([download](https://github.com/Ov3rkill15/DocScanner/releases/latest), [what changed](https://github.com/Ov3rkill15/DocScanner/releases/tag/v2.3.1))

## Screenshots

<!-- TODO: add screenshots or a GIF here. Use sample documents, never real ones. -->

_Screenshots are not available yet._

## Features

**Scanning**

- Multi-page scanning with the app's own camera, with edge detection and automatic capture. Google's ML Kit document scanner is the fallback and can be chosen in Settings.
- A review screen after the scan, where pages can be checked, cropped, retaken, sorted, or deleted. Pages that look blurred, duplicated, or badly cropped are marked.
- Recovery of a scan that was interrupted before it was saved. Filters and other edits are not restored.
- ID card mode, which places the front and back on one A4 page.
- Import of photos and PDFs, including files shared from other apps.

**Editing**

- Perspective crop, rotation, and image adjustments that never overwrite the original photo.
- Filters: original, black and white, magic color, shadow removal, and grayscale.
- Saved signatures that can be placed on a page or shared as PNG.
- Text recognition (OCR) for Latin script.

**Organizing**

- Groups inside groups, each with an optional list of names.
- Scanning many people in a row without leaving the camera, then exporting one PDF per person.
- Search and tags, and a fingerprint or screen lock for single documents.

**Exporting**

- PDF pages in the shape of the photo, without a white border around it.
- PDF with page numbers, a watermark, searchable text, and a target size. It is only exceeded when the text would become unreadable.
- Export of all pages or a range, as PDF or JPG.
- Merging PDFs and reordering their pages without rasterizing them again.

## Install

Requires Android 7.0 (API 24) or newer.

1. Download the APK from the [latest release](https://github.com/Ov3rkill15/DocScanner/releases/latest).
2. Open it on your phone, and allow the installation if Android asks.

To update from 2.3.0 or newer, install the new APK over the old one. Do not uninstall the app first, because that deletes the documents stored in it.

**Coming from 2.2.0 or older:** since 2.3.0 the app has a new ID and a new signing key, because the old key was lost. It is installed next to the old app, and your documents do not move to it by themselves. Export what you need from the old app before you uninstall it, or keep both.

Both apps are called "DocScanner". Only 2.3.0 was called "DocScanner Baru". To tell them apart, open **App info** in the phone's settings: the one with version 2.2.0 or lower is the old app.

The camera has only been tested on a Samsung Galaxy A56 so far. On Android 9 and older, one PDF per person is saved as a single ZIP file.

You can also build the app yourself, as described below. An APK you build is signed with your own debug key. Android will not install it over an APK from the Releases page.

## Use

1. Tap **Scan**, then point the camera at the page.
2. Check the pages, and fix the crop where needed.
3. Edit the pages and save the document.
4. Export it as PDF or JPG, or share it. Exported files go to `Download/DocScanner`.

## Build from source

You need:

- Flutter 3.44.x (checked with 3.44.9)
- JDK 17 or 21 (checked with 21)
- Android SDK platform 36 and NDK `28.2.13676358`, with `ANDROID_HOME` pointing to the SDK
- Rust stable, with `cargo-ndk`
- CMake and Ninja on your `PATH`, for the JPEG encoder. The Android package `cmake;3.22.1` has both

```bash
git clone https://github.com/Ov3rkill15/DocScanner.git
cd DocScanner
flutter pub get

# Rust libraries for Android
rustup target add aarch64-linux-android armv7-linux-androideabi
cargo install cargo-ndk
export ANDROID_NDK_ROOT="$ANDROID_HOME/ndk/28.2.13676358"
cd rust
cargo ndk -t arm64-v8a -t armeabi-v7a -P 24 -o ../android/app/src/main/jniLibs build --release
cd ..

flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. It has libraries for `arm64-v8a` and `armeabi-v7a`, the processors of phones. An emulator needs [one more library](CONTRIBUTING.md#emulator).

Run the `cargo ndk` step again after every change in `rust/`. Gradle refuses to build with libraries older than the Rust code.

These commands were checked on Linux. Windows notes and the test commands are in [CONTRIBUTING.md](CONTRIBUTING.md).

## How it is built

| Part | Technology | Responsibility |
| --- | --- | --- |
| `lib/` | Flutter / Dart | Screens, navigation, editor state, document list |
| `rust/` | Rust, `flutter_rust_bridge` | Camera (Camera2 NDK), edge detection, crop, filters, thumbnails, PDF |
| `android/` | Kotlin | Google scanner, share intents, saving to Downloads, PDF thumbnails, screen lock |

`lib/src/rust/` and `rust/src/frb_generated.rs` are generated. Do not edit them by hand.

An `ios/` folder exists, but the native features are only implemented for Android. The app is Android only.

## Privacy

Documents are stored in the app's private folder, and DocScanner has no server or cloud sync. The release build has no internet permission, so the app itself cannot send or download anything. Google ML Kit recognizes text inside the app, and cannot send its [usage metrics](https://developers.google.com/ml-kit/terms) from there either.

Two things are outside the app's control:

- Google's document scanner, if you use it instead of the app's own camera, runs in Google Play services, under [Google's terms](https://developers.google.com/ml-kit/terms).
- What you share or save to Downloads can be read by the apps you choose. The app's private folder is left out of the cloud backup of the phone, but can move along when you set up a new phone from the old one.

## Roadmap

These are known gaps, not promises:

- Improve labels for screen readers.
- A formatting check in CI.

Details are in [docs/issue-drafts.md](docs/issue-drafts.md). iOS is not planned for now.

## Contributing

Contributions are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), and please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## License

DocScanner is available under the [MIT License](LICENSE). Dependencies keep their own licenses. Google ML Kit is not open source, and its use falls under [Google's terms](https://developers.google.com/ml-kit/terms).
