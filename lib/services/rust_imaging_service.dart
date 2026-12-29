import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import '../models/recipe_extensions.dart';
import '../models/scan_document.dart';
import '../src/rust/api/imaging_api.dart' as rust_api;
import '../src/rust/pipeline/recipe.dart';
import 'file_service.dart';

/// High-level Dart service delegating 100% of pixel decoding, geometry, filters,
/// signature compositing, and thumbnail generation to the Rust Core Engine over FRB v2.
class RustImagingService {
  final FileService _fileService;

  RustImagingService({FileService? fileService})
    : _fileService = fileService ?? FileService();

  Future<(int, int)> getImageDimensions(String path) {
    return rust_api.getImageDimensions(path: path);
  }

  Future<List<Point2D>> detectDocumentQuad(String sourcePath) {
    return rust_api.detectDocumentQuad(sourcePath: sourcePath);
  }

  Future<Uint8List> renderPagePreview(
    PageEditRecipe recipe, {
    int maxDimension = 1280,
    int jpegQuality = 82,
  }) {
    return rust_api.renderPagePreview(
      recipe: recipe,
      maxDimension: maxDimension,
      jpegQuality: jpegQuality,
    );
  }

  Future<List<rust_api.FilterPreviewThumb>> renderFilterThumbnails(
    PageEditRecipe recipe, {
    int thumbWidth = 160,
  }) {
    return rust_api.renderFilterThumbnails(
      recipe: recipe,
      thumbWidth: thumbWidth,
    );
  }

  Future<String> exportPageImage(
    PageEditRecipe recipe, {
    required String outputPath,
    int quality = 90,
    int? maxDimension,
  }) {
    return rust_api.exportPageImage(
      recipe: recipe,
      outputPath: outputPath,
      quality: quality,
      maxDimension: maxDimension,
    );
  }

  /// Makes the small copies that let photos open fast, for those that have none.
  /// Returns the photos among them that are clearly blurred.
  Future<List<String>> storeMissingViews(List<String> photoPaths) =>
      rust_api.storeMissingViews(paths: photoPaths);

  /// Composes 1 or 2 cropped/filtered ID card sides vertically on one crisp 200 DPI A4 sheet.
  Future<String> composeIdCardA4({
    required PageEditRecipe frontRecipe,
    PageEditRecipe? backRecipe,
    required String outputPath,
  }) {
    return rust_api.composeIdCardA4(
      frontRecipe: frontRecipe,
      backRecipe: backRecipe,
      outputPath: outputPath,
    );
  }

  /// Generates or reuses recipe-hashed thumbnails for all pages of [doc] in parallel via rayon.
  Future<void> refreshDocumentThumbnails(
    ScanDocument doc, {
    int maxSize = 360,
  }) async {
    if (doc.pages.isEmpty) return;
    final thumbsDir = await _fileService.getThumbsDirectory();
    final jobs = <ThumbnailJob>[];
    final targetPaths = <int, String>{};

    for (int i = 0; i < doc.pages.length; i++) {
      final page = doc.pages[i];
      final safeDoc = FileService.sanitizeIdentifier(doc.id);
      final safePage = FileService.sanitizeIdentifier(page.id);
      final hash = page.recipe.shortHash;
      final outPath = p.join(
        thumbsDir.path,
        '${safeDoc}_${safePage}_$hash.jpg',
      );
      targetPaths[i] = outPath;

      if (!File(outPath).existsSync()) {
        jobs.add(
          ThumbnailJob(
            sourcePath: page.recipe.sourcePath,
            recipe: page.recipe,
            outputPath: outPath,
            maxSize: maxSize,
          ),
        );
      }
    }

    if (jobs.isNotEmpty) {
      await rust_api.generateThumbnails(jobs: jobs);
    }

    for (final entry in targetPaths.entries) {
      final page = doc.pages[entry.key];
      final oldThumb = page.thumbnailPath;
      if (oldThumb != null && oldThumb != entry.value) {
        try {
          final stale = File(oldThumb);
          if (stale.existsSync() && p.dirname(stale.path) == thumbsDir.path) {
            stale.deleteSync();
          }
        } catch (_) {}
      }
      page.thumbnailPath = entry.value;
    }
    doc.thumbnailPath = doc.pages.first.thumbnailPath;
  }
}
