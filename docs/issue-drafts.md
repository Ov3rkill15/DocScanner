# Issue drafts

Drafts for "good first issue" tickets. None of them has been created on GitHub yet. Every problem was found in the code at commit `90fcad5`, and line numbers refer to that commit.

Difficulty: **Easy** needs little knowledge of the project. **Medium** needs some reading or a try on a phone. Problems that were fixed since then are removed, so some numbers are missing.

## 1. Tell the user when no app can open an image

**Problem.** `OpenFilex.open` reports a missing viewer app in its result and does not throw. The PDF gallery checks that result, but the image gallery ignores it. When a photo cannot be opened, nothing happens and no message appears.

**Files.** `lib/features/image_gallery/image_gallery_screen.dart` (`_openImage`, line 327). Compare `_openPdf` in `lib/features/pdf_gallery/pdf_gallery_screen.dart` (line 347).

**Expected result.** The image gallery shows a message when the result is not `ResultType.done`, as the PDF gallery does.

**Difficulty.** Easy

## 4. Give the delete button in the page grid a label

**Problem.** The delete button on each page in the editor's grid has no tooltip, so a screen reader cannot say what it does. It also uses a compact size. `PRODUCT.md` asks for a tooltip on every action icon and a touch target of at least 48 dp.

**Files.** `lib/features/editor/editor_screen.dart` (line 885)

**Expected result.** The button has an Indonesian tooltip that names the page, and a touch target of at least 48 dp. A widget test finds the button by its tooltip.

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
