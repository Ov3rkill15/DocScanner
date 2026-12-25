import 'dart:io';
import '../services/ocr_service.dart';
import '../src/rust/pipeline/recipe.dart';
import 'recipe_extensions.dart';

/// Represents a single scanned page within a ScanDocument.
/// Never overwrites [imagePath]; all visual edits live inside [recipe].
class ScanPage {
  final String id;
  final String imagePath;
  int orderIndex;
  final DateTime capturedAt;
  PageEditRecipe recipe;
  OcrResult? cachedOcr;
  String? thumbnailPath;

  /// Why this page should be looked at, such as "Buram". Null once the
  /// user fixed it or said it is fine.
  String? issue;

  ScanPage({
    required this.id,
    required this.imagePath,
    this.orderIndex = 0,
    DateTime? capturedAt,
    PageEditRecipe? recipe,
    this.cachedOcr,
    this.thumbnailPath,
    this.issue,
  })  : capturedAt = capturedAt ?? DateTime.now(),
        recipe = recipe ?? PageEditRecipeExt.defaultsForSource(imagePath);

  /// Best local preview image on disk for list/grid thumbnails before Rust renders a fresh cache.
  String get displayPath =>
      (thumbnailPath != null && File(thumbnailPath!).existsSync())
          ? thumbnailPath!
          : recipe.sourcePath;

  bool get hasSignatures => recipe.signatures.isNotEmpty;

  ScanPage copyWith({
    String? id,
    String? imagePath,
    int? orderIndex,
    DateTime? capturedAt,
    PageEditRecipe? recipe,
    OcrResult? cachedOcr,
    bool clearOcr = false,
    String? thumbnailPath,
    bool clearThumbnail = false,
    bool clearIssue = false,
  }) {
    return ScanPage(
      id: id ?? this.id,
      imagePath: imagePath ?? this.imagePath,
      orderIndex: orderIndex ?? this.orderIndex,
      capturedAt: capturedAt ?? this.capturedAt,
      recipe: recipe ?? this.recipe,
      cachedOcr: clearOcr ? null : (cachedOcr ?? this.cachedOcr),
      thumbnailPath:
          clearThumbnail ? null : (thumbnailPath ?? this.thumbnailPath),
      issue: clearIssue ? null : issue,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'imagePath': imagePath,
        'orderIndex': orderIndex,
        'capturedAt': capturedAt.toIso8601String(),
        'recipe': recipe.toJson(),
        'cachedOcr': cachedOcr?.toJson(),
        'thumbnailPath': thumbnailPath,
        if (issue != null) 'issue': issue,
      };

  /// Deserializes v2 ScanPage schemas and deterministically upgrades legacy v1 ScanPage entries.
  factory ScanPage.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final imagePath = json['imagePath'] as String;
    final orderIndex = (json['orderIndex'] as num?)?.toInt() ?? 0;
    final capturedAt = json['capturedAt'] != null
        ? DateTime.tryParse(json['capturedAt'] as String) ?? DateTime.now()
        : DateTime.now();

    final OcrResult? cachedOcr = json['cachedOcr'] is Map<String, dynamic>
        ? OcrResult.fromJson(json['cachedOcr'] as Map<String, dynamic>)
        : null;

    final PageEditRecipe migratedRecipe;
    if (json['recipe'] is Map<String, dynamic>) {
      migratedRecipe = PageEditRecipeExt.fromJson(
        json['recipe'] as Map<String, dynamic>,
        fallbackSourcePath: imagePath,
      );
    } else {
      // Deterministic v1 -> v2 migration rule (MIGRATION_AND_API_CONTRACT.md 3.3)
      final legacyProcessed = json['processedImagePath'] as String?;
      final resolvedSource = (legacyProcessed != null &&
              legacyProcessed.isNotEmpty &&
              File(legacyProcessed).existsSync())
          ? legacyProcessed
          : imagePath;
      final legacyRotation = (json['rotation'] as num?)?.toInt() ?? 0;
      final rotationQuarters = ((legacyRotation ~/ 90) % 4 + 4) % 4;
      final filter = parseDocumentFilter(json['filterApplied'] as String?);

      migratedRecipe = PageEditRecipe(
        sourcePath: resolvedSource,
        cropQuad: null,
        rotationQuarters: rotationQuarters,
        fineAngleDeg: 0.0,
        filter: filter,
        brightness: 0.0,
        contrast: 1.0,
        signatures: const [],
      );
    }

    return ScanPage(
      id: id,
      imagePath: imagePath,
      orderIndex: orderIndex,
      capturedAt: capturedAt,
      recipe: migratedRecipe,
      cachedOcr: cachedOcr,
      thumbnailPath: json['thumbnailPath'] as String?,
      issue: json['issue'] as String?,
    );
  }
}
