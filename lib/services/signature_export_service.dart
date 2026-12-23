import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:signature/signature.dart';

/// Background baked into a shared signature PNG.
enum SignatureBackground { transparent, white }

/// Renders drawn signatures to PNG and prepares cropped copies for sharing.
class SignatureExportService {
  /// Saved signatures keep the 2:1 frame that the Inspector overlay expects.
  static const int frameWidth = 1440;
  static const int frameHeight = 720;
  static const double _maxDrawScale = 2.0;

  /// Prefix of shared copies in the temp dir, recognised by the cache cleanup.
  static const String exportPrefix = 'Tanda_Tangan_';

  final Future<Directory> Function() _outputDir;

  SignatureExportService({Future<Directory> Function()? outputDirOverride})
      : _outputDir = outputDirOverride ?? getTemporaryDirectory;

  /// Renders [points] centred in a transparent 2:1 frame. Drawings larger than
  /// the frame are scaled down to fit, so no stroke is ever cut off.
  static Future<Uint8List?> renderDrawing({
    required List<Point> points,
    required ui.Color penColor,
    required double penWidth,
  }) async {
    if (points.isEmpty) return null;

    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (final point in points) {
      minX = math.min(minX, point.offset.dx);
      minY = math.min(minY, point.offset.dy);
      maxX = math.max(maxX, point.offset.dx);
      maxY = math.max(maxY, point.offset.dy);
    }
    final scale = [
      _maxDrawScale,
      frameWidth / (maxX - minX + penWidth * 2),
      frameHeight / (maxY - minY + penWidth * 2),
    ].reduce(math.min);

    final scaled = SignatureController(
      penStrokeWidth: penWidth * scale,
      penColor: penColor,
      exportPenColor: penColor,
      exportBackgroundColor: const ui.Color(0x00000000),
      points: [
        for (final point in points)
          Point(point.offset * scale, point.type, point.pressure),
      ],
    );
    try {
      return await scaled.toPngBytes(width: frameWidth, height: frameHeight);
    } finally {
      scaled.dispose();
    }
  }

  /// Writes a copy of [source] cropped to its ink into the temp dir.
  /// The signature stored in the app is never modified.
  Future<File> exportPng(
    File source, {
    SignatureBackground background = SignatureBackground.transparent,
  }) async {
    final codec = await ui.instantiateImageCodec(await source.readAsBytes());
    final image = (await codec.getNextFrame()).image;
    codec.dispose();

    final Uint8List png;
    try {
      png = await _cropToInk(image, background);
    } finally {
      image.dispose();
    }

    final dir = await _outputDir();
    await dir.create(recursive: true);
    final out = File(p.join(dir.path, exportFileName(source, background)));
    return out.writeAsBytes(png, flush: true);
  }

  static String exportFileName(File source, SignatureBackground background) {
    final millis = int.tryParse(
      p.basenameWithoutExtension(source.path).split('_').last,
    );
    final created = millis != null
        ? DateTime.fromMillisecondsSinceEpoch(millis)
        : source.lastModifiedSync();
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(created);
    final suffix = background == SignatureBackground.white ? '_putih' : '';
    return '$exportPrefix$stamp$suffix.png';
  }

  static Future<Uint8List> _cropToInk(
    ui.Image image,
    SignatureBackground background,
  ) async {
    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (raw == null) throw StateError('Gambar tanda tangan tidak terbaca');
    final rgba = raw.buffer.asUint8List();

    final width = image.width;
    final height = image.height;
    var left = width, top = height, right = -1, bottom = -1;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (rgba[(y * width + x) * 4 + 3] == 0) continue;
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }
    if (right < 0) throw StateError('Tanda tangan kosong');

    final inkWidth = right - left + 1;
    final inkHeight = bottom - top + 1;
    final pad = math.max(16, (math.max(inkWidth, inkHeight) * 0.06).round());

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    if (background == SignatureBackground.white) {
      canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
    }
    canvas.drawImage(
      image,
      ui.Offset((pad - left).toDouble(), (pad - top).toDouble()),
      ui.Paint(),
    );
    final picture = recorder.endRecording();
    final cropped = await picture.toImage(
      inkWidth + pad * 2,
      inkHeight + pad * 2,
    );
    picture.dispose();
    try {
      final png = await cropped.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw StateError('Gagal membuat PNG');
      return png.buffer.asUint8List();
    } finally {
      cropped.dispose();
    }
  }
}
