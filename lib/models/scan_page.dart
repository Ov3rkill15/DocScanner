import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

import '../services/ocr_service.dart';
import '../src/rust/pipeline/recipe.dart';
import 'recipe_extensions.dart';

/// Recognized text the way it is saved. [json] is a whole [OcrResult], with the place of every line.
typedef StoredText = ({String fullText, String json});

/// Represents a single scanned page within a ScanDocument.
/// Never overwrites [imagePath]; all visual edits live inside [recipe].
class ScanPage {
  final String id;
  final String imagePath;
  int orderIndex;
  final DateTime capturedAt;
  PageEditRecipe recipe;
  OcrResult? _ocr;
  StoredText? _storedText;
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
    OcrResult? cachedOcr,
    StoredText? storedText,
    this.thumbnailPath,
    this.issue,
  }) : _ocr = cachedOcr,
       _storedText = cachedOcr == null ? storedText : null,
       capturedAt = capturedAt ?? DateTime.now(),
       recipe = recipe ?? PageEditRecipeExt.defaultsForSource(imagePath);

  /// The recognized text. It is decoded when it is first asked for, because a library has far more of
  /// it than of anything else.
  OcrResult? get cachedOcr {
    final stored = _storedText;
    if (_ocr != null || stored == null) return _ocr;
    try {
      return _ocr = OcrResult.fromJson(
        jsonDecode(stored.json) as Map<String, dynamic>,
      );
    } catch (e) {
      // Saving this page writes the same text again, so nothing is lost.
      debugPrint('ScanPage: text of $id unreadable: $e');
      return null;
    }
  }

  set cachedOcr(OcrResult? ocr) {
    _ocr = ocr;
    _storedText = null;
  }

  /// The recognized text for saving or for another page, without decoding it.
  StoredText? get storedText {
    final ocr = _ocr;
    if (_storedText == null && ocr != null) {
      _storedText = (fullText: ocr.fullText, json: jsonEncode(ocr.toJson()));
    }
    return _storedText;
  }

  /// Only the words, or an empty text when none were recognized.
  String get ocrText => _storedText?.fullText ?? _ocr?.fullText ?? '';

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
      cachedOcr: clearOcr ? null : cachedOcr ?? _ocr,
      storedText: clearOcr ? null : _storedText,
      thumbnailPath: clearThumbnail
          ? null
          : (thumbnailPath ?? this.thumbnailPath),
      issue: clearIssue ? null : issue,
    );
  }

  /// The recognized text can be left out where it is saved on its own.
  Map<String, dynamic> toJson({bool withText = true}) => {
    'id': id,
    'imagePath': imagePath,
    'orderIndex': orderIndex,
    'capturedAt': capturedAt.toIso8601String(),
    'recipe': recipe.toJson(),
    if (withText) 'cachedOcr': cachedOcr?.toJson(),
    'thumbnailPath': thumbnailPath,
    if (issue != null) 'issue': issue,
  };

  /// Deserializes v2 ScanPage schemas and deterministically upgrades legacy v1 ScanPage entries.
  factory ScanPage.fromJson(Map<String, dynamic> json, {StoredText? text}) {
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
      final resolvedSource =
          (legacyProcessed != null &&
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
      storedText: text,
      thumbnailPath: json['thumbnailPath'] as String?,
      issue: json['issue'] as String?,
    );
  }
}
