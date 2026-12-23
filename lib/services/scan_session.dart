import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../src/rust/lib.dart';
import '../src/rust/pipeline/recipe.dart';

/// How a scanned photo becomes a page: its outline, if one is known, and the turn that makes it
/// upright.
typedef ScanCrop = ({Point2DArray4? corners, int quarterTurns});

/// Photos from the in-app camera that are not saved in the library yet.
///
/// The photos sit in their own folder, so the folder itself is the list of unsaved pages: a page
/// is deleted once it is saved or thrown away, and whatever is left after a crash can be offered
/// again. A small file next to them keeps the outlines.
///
/// Every scan entry point passes plain file paths around, so outlines are looked up by path.
class ScanSession {
  ScanSession._();

  static const _photoPrefix = 'scan_page_';
  static const _viewSuffix = '.view.jpg';

  static final Map<String, ScanCrop> _crops = {};
  static final Map<String, Uint8List> _thumbnails = {};
  static Future<void> _writing = Future.value();

  static Future<Directory> folder() async {
    final base = await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'scan_session'))
      ..createSync(recursive: true);
  }

  static ScanCrop? cropOf(String path) => _crops[path];

  /// Picture of the page as cropped by [cropOf], shown until a sharper one is ready.
  static Uint8List? thumbnailOf(String path) => _thumbnails[path];

  static void remember(
    String path, {
    List<Point2D> corners = const [],
    int quarterTurns = 0,
    Uint8List? thumbnail,
  }) {
    _crops[path] = (
      corners: corners.length == 4
          ? Point2DArray4(List<Point2D>.unmodifiable(corners))
          : null,
      quarterTurns: quarterTurns % 4,
    );
    setThumbnail(path, thumbnail);
    _writeOutlines();
  }

  static void setThumbnail(String path, Uint8List? thumbnail) {
    if (thumbnail == null) {
      _thumbnails.remove(path);
    } else {
      _thumbnails[path] = thumbnail;
    }
  }

  /// Marks pages that now have a copy in the library. The photos stay until [release], because
  /// the open editor may still go back to them, but they are no longer offered again.
  static Future<void> markSaved(Iterable<String> paths) async {
    final ours = paths.where(_crops.containsKey).toList();
    if (ours.isEmpty) return;
    for (final path in ours) {
      await _ignoreMissing(() => File('$path.saved').create());
    }
  }

  /// Deletes photos that are saved or no longer wanted. Paths from elsewhere are left alone.
  static Future<void> release(Iterable<String> paths) async {
    final ours = paths.where(_crops.containsKey).toList();
    if (ours.isEmpty) return;
    for (final path in ours) {
      _crops.remove(path);
      _thumbnails.remove(path);
      await _deletePhoto(path);
    }
    _writeOutlines();
    await _writing;
  }

  /// Pages left by an earlier run of the app, oldest first. Call before the camera is used.
  static Future<List<String>> unsaved() async {
    final dir = await folder();
    final outlines = await _readOutlines(dir);
    final photos = <String>[];
    final names = <String>{
      await for (final entry in dir.list()) p.basename(entry.path),
    };
    for (final name in names.toList()..sort()) {
      final path = p.join(dir.path, name);
      final isPhoto = name.startsWith(_photoPrefix) &&
          name.endsWith('.jpg') &&
          !name.endsWith(_viewSuffix);
      if (isPhoto) {
        if (names.contains('$name.saved')) {
          await _deletePhoto(path);
        } else {
          photos.add(path);
          _crops[path] = outlines[name] ?? (corners: null, quarterTurns: 0);
        }
      } else if (name.startsWith(_photoPrefix) &&
          !names.any((n) => n.endsWith('.jpg') && name.startsWith('$n.'))) {
        // Half-written or left behind by a photo that is gone.
        await _ignoreMissing(File(path).delete);
      }
    }
    return photos;
  }

  static Future<void> _deletePhoto(String path) async {
    // The marker goes last, so a crash halfway cannot bring a saved page back.
    for (final suffix in ['', _viewSuffix, '.saved']) {
      await _ignoreMissing(File('$path$suffix').delete);
    }
  }

  static Future<void> _ignoreMissing(Future<Object?> Function() action) async {
    try {
      await action();
    } on FileSystemException catch (_) {}
  }

  static Future<File> _outlineFile() async =>
      File(p.join((await folder()).path, 'outlines.json'));

  static void _writeOutlines() {
    _writing = _writing.then((_) async {
      try {
        final file = await _outlineFile();
        final text = jsonEncode({
          for (final MapEntry(key: path, value: crop) in _crops.entries)
            p.basename(path): {
              'turns': crop.quarterTurns,
              'corners': [
                for (final c in crop.corners ?? const <Point2D>[]) [c.x, c.y],
              ],
            },
        });
        final partial = File('${file.path}.part');
        await partial.writeAsString(text, flush: true);
        await partial.rename(file.path);
      } catch (e) {
        // Only the automatic crop would be lost after a crash, never the photo.
        debugPrint('ScanSession: $e');
      }
    });
  }

  static Future<Map<String, ScanCrop>> _readOutlines(Directory dir) async {
    try {
      final text = await File(p.join(dir.path, 'outlines.json')).readAsString();
      return {
        for (final MapEntry(key: name, value: crop)
            in (jsonDecode(text) as Map<String, dynamic>).entries)
          name: (
            corners: switch (crop['corners'] as List) {
              final List c when c.length == 4 => Point2DArray4([
                  for (final [x, y] in c.cast<List>())
                    Point2D(
                      x: (x as num).toDouble(),
                      y: (y as num).toDouble(),
                    ),
                ]),
              _ => null,
            },
            quarterTurns: crop['turns'] as int,
          ),
      };
    } catch (_) {
      return const {};
    }
  }
}
