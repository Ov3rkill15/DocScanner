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
  static final Map<String, Completer<void>> _checks = {};

  /// Paths of pages whose direction or picture just changed; [ScanSession] has the new ones.
  static Stream<String> get turned => _turned.stream;

  /// Done once every page checked so far has its direction.
  static Future<void> get settled => _reading ?? Future.value();

  /// Done once these pages have their direction, whatever else is still waiting.
  static Future<void> checked(Iterable<String> paths) async {
    for (final path in paths) {
      await _checks[path]?.future;
    }
  }

  static void check(String path) {
    final scanned = ScanSession.cropOf(path);
    if (scanned == null) return;
    _waiting.add((path, scanned));
    _checks[path] = Completer();
    _reading ??= _readWaiting();
  }

  /// Turns a page a quarter to the right because the user asked for it.
  static Future<void> turn(String path) async {
    final known = ScanSession.cropOf(path);
    ScanSession.remember(
      path,
      corners: known?.corners ?? const [],
      quarterTurns: (known?.quarterTurns ?? 0) + 1,
      thumbnail: ScanSession.thumbnailOf(path),
    );
    final turned = ScanSession.cropOf(path);
    _turned.add(path);
    try {
      final thumbnail = await _render(
        PageEditRecipeExt.defaultsForSource(path),
      );
      // Turned again or dropped while the picture was made.
      if (ScanSession.cropOf(path) != turned) return;
      ScanSession.setThumbnail(path, thumbnail);
      _turned.add(path);
    } catch (e) {
      // The page itself is turned; only its small picture is old.
      debugPrint('PageDirection: $e');
    }
  }

  static Future<Uint8List> _render(PageEditRecipe page) =>
      _imaging.renderPagePreview(page, maxDimension: 480, jpegQuality: 80);

  static Future<void> _readWaiting() async {
    while (_waiting.isNotEmpty) {
      final (path, scanned) = _waiting.removeAt(0);
      await _check(path, scanned);
      _checks.remove(path)?.complete();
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
      final thumbnail = await _render(upright);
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
