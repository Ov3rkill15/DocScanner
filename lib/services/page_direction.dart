import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/recipe_extensions.dart';
import '../src/rust/pipeline/recipe.dart';
import 'ocr_service.dart';
import 'rust_imaging_service.dart';
import 'scan_session.dart';

/// Turns scanned pages the way their text reads.
///
/// A phone lying flat above a table cannot tell which way it is held, so the direction the camera
/// reports is only a first guess. Pages are read one at a time, after their photo is saved, so
/// the camera never waits for this.
class PageDirection {
  PageDirection._();

  /// Quarter turns that make a page read upright, or null with too little text to tell.
  @visibleForTesting
  static Future<int?> Function(PageEditRecipe page) readTurns =
      OcrService().turnsToUpright;

  static final RustImagingService _imaging = RustImagingService();
  static final StreamController<String> _turned = StreamController.broadcast();
  static final List<(String, ScanCrop)> _waiting = [];
  static Future<void>? _reading;

  /// Paths of pages that were just turned; [ScanSession] has their new direction and picture.
  static Stream<String> get turned => _turned.stream;

  /// Done once every page checked so far has its direction.
  static Future<void> get settled => _reading ?? Future.value();

  static void check(String path) {
    final scanned = ScanSession.cropOf(path);
    if (scanned == null) return;
    _waiting.add((path, scanned));
    _reading ??= _readWaiting();
  }

  static Future<void> _readWaiting() async {
    while (_waiting.isNotEmpty) {
      final (path, scanned) = _waiting.removeAt(0);
      await _check(path, scanned);
    }
    _reading = null;
  }

  static Future<void> _check(String path, ScanCrop before) async {
    // Changed or dropped by the user while it waited its turn.
    if (ScanSession.cropOf(path) != before) return;
    try {
      final turns = await readTurns(PageEditRecipeExt.defaultsForSource(path));
      if (turns == null || turns == 0) return;
      if (ScanSession.cropOf(path) != before) return;
      final upright = PageEditRecipeExt.defaultsForSource(
        path,
      ).copyWith(rotationQuarters: (before.quarterTurns + turns) % 4);
      final thumbnail = await _imaging.renderPagePreview(
        upright,
        maxDimension: 480,
        jpegQuality: 80,
      );
      if (ScanSession.cropOf(path) != before) return;
      ScanSession.remember(
        path,
        corners: before.corners ?? const [],
        quarterTurns: before.quarterTurns + turns,
        thumbnail: thumbnail,
      );
      _turned.add(path);
    } catch (e) {
      // The page keeps the direction the phone was held in.
      debugPrint('PageDirection: $e');
    }
  }
}
