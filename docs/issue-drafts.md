# Issue drafts

Drafts for "good first issue" tickets. None of them has been created on GitHub yet. Every problem was found in the code at commit `90fcad5`, and line numbers refer to that commit.

Difficulty: **Easy** needs little knowledge of the project. **Medium** needs some reading or a try on a phone. Problems that were fixed since then are removed, so some numbers are missing.

## 1. Tell the user when no app can open an image

**Problem.** `OpenFilex.open` reports a missing viewer app in its result and does not throw. The PDF gallery checks that result, but the image gallery ignores it. When a photo cannot be opened, nothing happens and no message appears.

**Files.** `lib/features/image_gallery/image_gallery_screen.dart` (`_openImage`, line 327). Compare `_openPdf` in `lib/features/pdf_gallery/pdf_gallery_screen.dart` (line 347).

**Expected result.** The image gallery shows a message when the result is not `ResultType.done`, as the PDF gallery does.

**Difficulty.** Easy

## 6. Update the design notes

**Problem.** `DESIGN.md` gives other values than the code. For example, the light background is `#F7F5F2` in the document and `#F6F4EF` in the code, and the splash lasts about 1.4 s in the document and 450 ms in the code.

**Files.** `DESIGN.md`, `lib/config/app_theme.dart`, `lib/config/app_routes.dart`, `lib/features/splash/splash_screen.dart`

**Expected result.** `DESIGN.md` matches the code.

**Difficulty.** Easy

## 7. Fix the Clippy warnings and make CI reject new ones

**Problem.** `cargo clippy --all-targets` prints 9 warnings (Rust 1.100). CI therefore cannot treat warnings as errors yet.

**Files.** `rust/src/camera/page_change.rs`, `rust/src/camera/sizes.rs`, `rust/src/imaging/filters.rs`, `rust/src/imaging/geometry.rs`, `rust/tests/pdf_tests.rs`, `.github/workflows/ci.yml`

**Expected result.** Clippy prints no warnings, `cargo test` passes, and CI runs Clippy with `-- -D warnings`.

**Difficulty.** Easy

## 8. Check the formatting in CI

**Problem.** The code is formatted with `dart format` and `cargo fmt`, but CI does not check that.

**Files.** `.github/workflows/ci.yml`

**Expected result.** CI fails when `dart format --set-exit-if-changed lib test` or `cargo fmt --check` finds a difference.

**Difficulty.** Easy
