# Contributing to DocScanner

Thank you for helping. Bug reports, fixes, documentation, and tests are all welcome. For a larger change, open an issue first so we can agree on the approach before you spend time on it.

Issues and pull requests can be in English or Indonesian.

## Set up from scratch

1. Install [Flutter](https://docs.flutter.dev/get-started/install) 3.44.x, JDK 17 or 21, and [Rust](https://rustup.rs) stable.
2. Install the Android packages, and accept the licenses when asked:

   ```bash
   sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.0.0" "ndk;28.2.13676358" "cmake;3.22.1"
   ```

   The JPEG encoder (libjpeg-turbo) is C code that `cargo` builds with CMake and Ninja. Both are in `$ANDROID_HOME/cmake/3.22.1/bin`. Add that folder to your `PATH`, or install them another way. You also need a C compiler, such as `gcc` or `clang`.

   [NASM](https://www.nasm.us) is optional: it makes the encoder faster on your own computer and in the emulator. Phones do not need it.

3. Fork the repository, clone your fork, and get the Dart packages:

   ```bash
   flutter pub get
   ```

4. Build the Rust library for your own computer. Some Flutter tests load it:

   ```bash
   cargo build --release --manifest-path rust/Cargo.toml
   ```

To build an APK, follow [Build from source](README.md#build-from-source).

Run the app on a connected phone after the `cargo ndk` step (_not checked while writing this guide_):

```bash
flutter run
```

### Emulator

Most emulators have an x86_64 processor. The release APK leaves that out, so the build steps in the README do not make its library. For `flutter run` on such an emulator, and for `flutter build apk --debug`, build it as well, inside the `rust` folder:

```bash
rustup target add x86_64-linux-android
cargo ndk -t x86_64 -P 24 -o ../android/app/src/main/jniLibs build --release
```

### Windows

_These notes were not checked while writing this guide._ You also need the Visual Studio C++ Build Tools. In PowerShell, set the NDK path, and add CMake and Ninja to the `PATH`, with:

```powershell
$env:ANDROID_NDK_ROOT = "$env:ANDROID_HOME\ndk\28.2.13676358"
$env:Path = "$env:ANDROID_HOME\cmake\3.22.1\bin;$env:Path"
```

Run `cargo ndk` inside the `rust` folder. `rust/.cargo/config.toml` then selects Ninja instead of Visual Studio for the Android build. If CMake says that it does not know your version of Visual Studio, install a newer CMake with `winget install Kitware.CMake`.

If Gradle picks the wrong JDK, set `org.gradle.java.home` in `gradle.properties` inside your user's `.gradle` folder. Do not add it to the project's `android/gradle.properties`, because the path only exists on your computer.

## Test your change

Run these from the repository root. CI runs the same checks.

```bash
flutter analyze
flutter test
cargo test --manifest-path rust/Cargo.toml
cargo clippy --manifest-path rust/Cargo.toml --all-targets
```

If you change the Kotlin code, build an APK first, and then run its tests in the `android` folder:

```bash
./gradlew :app:testReleaseUnitTest
```

- If `flutter test` says it cannot load `docscanner_core`, run step 4 above.
- `cargo clippy` currently prints a few known warnings. Please do not add new ones.
- The code is not fully formatted with `dart format` and `cargo fmt` yet. Do not reformat whole files in an unrelated pull request.
- Add a test for a bug fix or new behavior where it is practical. Changes to the camera, sharing, or saving also need a try on a real phone.

If you change the functions in `rust/src/api/`, regenerate the bridge and commit the result:

```bash
cargo install flutter_rust_bridge_codegen --version 2.13.0
flutter_rust_bridge_codegen generate
```

## Personal data

Never commit or attach real documents, ID cards, or signatures. Use made-up data in tests, screenshots, and bug reports.

## Branches and commits

- Branch from `main`, and name the branch by type: `feature/export-range`, `fix/signature-crop`, or `docs/setup-guide`.
- Start the commit subject with a verb in the imperative and a capital letter, with no period at the end: `Keep the person in the group when their scan is deleted`.
- Keep one topic per commit, and explain the reason in the body when it is not obvious.

## Pull requests

1. Push the branch to your fork and open a pull request against `main`.
2. Fill in the template. Link the issue, say how you tested, and add screenshots for visible changes.
3. Wait for CI to pass, and answer the review comments with new commits.
4. The maintainer merges the pull request.

Text shown in the app is in Indonesian. Say so in the pull request if you need help with the wording.

## Releases

For the maintainer: every release updates the version in `pubspec.yaml`, `rust/Cargo.toml`, and `README.md` together, and the README describes what that release does. CI fails when the versions differ.

## Using AI tools

You may use AI tools, under three conditions:

- **Disclose it.** Name the tool in the pull request and say what it was used for.
- **Understand it.** You must be able to explain every line you submit.
- **Test it.** Run the checks above yourself, and try the change in the app when it affects behavior.

Pull requests that do not meet these conditions may be closed. The same goes for AI-written issues about problems that nobody has reproduced.

## License

By contributing, you agree that your contribution is available under the [MIT License](LICENSE).
