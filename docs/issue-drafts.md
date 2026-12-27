# Issue drafts

Drafts for "good first issue" tickets. None of them has been created on GitHub yet. Every problem was found in the code at commit `90fcad5`, and line numbers refer to that commit.

Difficulty: **Easy** needs little knowledge of the project. **Medium** needs some reading or a try on a phone.

## 1. Tell the user when no app can open an image

**Problem.** `OpenFilex.open` reports a missing viewer app in its result and does not throw. The PDF gallery checks that result, but the image gallery ignores it. When a photo cannot be opened, nothing happens and no message appears.

**Files.** `lib/features/image_gallery/image_gallery_screen.dart` (`_openImage`, line 327). Compare `_openPdf` in `lib/features/pdf_gallery/pdf_gallery_screen.dart` (line 347).

**Expected result.** The image gallery shows a message when the result is not `ResultType.done`, as the PDF gallery does.

**Difficulty.** Easy

## 2. Show the real app version in Settings

**Problem.** The Settings screen says "DocScanner v2.0 (Rust Core)", but the app version is 2.2.0. The text is written by hand, so it goes out of date with every release.

**Files.** `lib/features/settings/settings_screen.dart` (line 498), `pubspec.yaml`

**Expected result.** Settings shows the version of the installed app. Either read it at runtime, or keep one constant and add a test that compares it with `pubspec.yaml`.

**Difficulty.** Easy

## 3. Tell users about ML Kit metrics

**Problem.** Settings says "100% pemrosesan offline di perangkat tanpa unggah cloud" (100% offline processing on the device, without cloud uploads). Recognition does run on the device, but [Google's ML Kit terms](https://developers.google.com/ml-kit/terms) say that ML Kit sends usage metrics to Google, and that the app must tell its users.

**Files.** `lib/features/settings/settings_screen.dart` (line 506)

**Expected result.** The text says that documents are processed on the device, and that ML Kit sends usage metrics to Google. The wording is in Indonesian.

**Difficulty.** Easy

## 4. Give the delete button in the page grid a label

**Problem.** The delete button on each page in the editor's grid has no tooltip, so a screen reader cannot say what it does. It also uses a compact size. `PRODUCT.md` asks for a tooltip on every action icon and a touch target of at least 48 dp.

**Files.** `lib/features/editor/editor_screen.dart` (line 885)

**Expected result.** The button has an Indonesian tooltip that names the page, and a touch target of at least 48 dp. A widget test finds the button by its tooltip.

**Difficulty.** Easy

## 5. Remove the unused icon package

**Problem.** `cupertino_icons` is listed as a dependency, but nothing in `lib/` or `test/` uses it. Its font still adds 257,628 bytes (uncompressed) to the release APK. `FileService.deletePdf` is also unused.

**Files.** `pubspec.yaml`, `pubspec.lock`, `lib/services/file_service.dart` (line 795)

**Expected result.** The package and the unused method are gone. `flutter analyze`, `flutter test`, and the APK build pass.

**Difficulty.** Easy

## 6. Update the design and project notes

**Problem.** Some notes no longer match the code.

- `CATATAN_PROYEK.md` describes files that were deleted, such as `drive_service.dart` and `preview_screen.dart`, and bugs in code that no longer exists.
- `DESIGN.md` gives other values than the code. For example, the light background is `#F7F5F2` in the document and `#F6F4EF` in the code, and the splash lasts about 1.4 s in the document and 450 ms in the code.

**Files.** `CATATAN_PROYEK.md`, `DESIGN.md`, `lib/config/app_theme.dart`, `lib/config/app_routes.dart`, `lib/features/splash/splash_screen.dart`

**Expected result.** `DESIGN.md` matches the code. `CATATAN_PROYEK.md` is updated or removed, as agreed with the maintainer in the issue.

**Difficulty.** Easy

## 7. Fix the Clippy warnings and make CI reject new ones

**Problem.** `cargo clippy --all-targets` prints 9 warnings (Rust 1.100). CI therefore cannot treat warnings as errors yet.

**Files.** `rust/src/camera/page_change.rs`, `rust/src/camera/sizes.rs`, `rust/src/imaging/filters.rs`, `rust/src/imaging/geometry.rs`, `rust/tests/pdf_tests.rs`, `.github/workflows/ci.yml`

**Expected result.** Clippy prints no warnings, `cargo test` passes, and CI runs Clippy with `-- -D warnings`.

**Difficulty.** Easy

## 8. Format the code and check it in CI

**Problem.** `dart format` would change 68 of the 84 files in `lib/` and `test/`, and `cargo fmt --check` reports differences in 22 files. Contributors whose editor formats on save get large, unrelated changes.

**Files.** `lib/`, `test/`, `rust/`, `.github/workflows/ci.yml`

**Expected result.** One pull request contains only the output of `dart format` and `cargo fmt`, followed by CI steps that check both. Agree on the timing with the maintainer first, because it conflicts with other open work.

**Difficulty.** Easy

## 9. Bundle the interface font

**Problem.** The interface uses Plus Jakarta Sans through `google_fonts`, but the font files are not in the APK. The app downloads them at runtime, so a phone that is offline at first shows another font.

**Files.** `lib/config/app_theme.dart` (line 255), `pubspec.yaml`, a new `assets/fonts/` folder

**Expected result.** The needed weights and the font's license are included in the app, and `GoogleFonts.config.allowRuntimeFetching` is off. The font looks right after a fresh install in airplane mode.

**Difficulty.** Medium

## 10. Stop requesting access to photos, videos, and audio

**Problem.** The release APK requests `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO`, and `READ_MEDIA_AUDIO`. The app's own manifest does not list them. They come from the `open_filex` package.

**Files.** `android/app/src/main/AndroidManifest.xml`, `lib/features/pdf_gallery/pdf_gallery_screen.dart`, `lib/features/image_gallery/image_gallery_screen.dart`

**Expected result.** Find out whether the app needs these permissions to open its own files. If not, remove them with `tools:node="remove"`. Opening a PDF and a photo from the galleries still works on Android 13 or newer.

**Difficulty.** Medium
