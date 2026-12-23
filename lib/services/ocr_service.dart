import 'dart:io';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../src/rust/api/imaging_api.dart' as rust_imaging;
import '../src/rust/api/pdf_api.dart' as rust_pdf;
import '../models/recipe_extensions.dart';
import '../src/rust/pipeline/recipe.dart';
import 'text_direction.dart';

/// A single recognized line of text and its position in upright page pixel coordinates.
class OcrLine {
  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  const OcrLine({
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  Map<String, dynamic> toJson() => {
        'text': text,
        'left': left,
        'top': top,
        'width': width,
        'height': height,
      };

  factory OcrLine.fromJson(Map<String, dynamic> json) => OcrLine(
        text: json['text'] as String? ?? '',
        left: (json['left'] as num?)?.toDouble() ?? 0.0,
        top: (json['top'] as num?)?.toDouble() ?? 0.0,
        width: (json['width'] as num?)?.toDouble() ?? 0.0,
        height: (json['height'] as num?)?.toDouble() ?? 0.0,
      );

  rust_pdf.OcrLineInput toRustInput() => rust_pdf.OcrLineInput(
        text: text,
        left: left,
        top: top,
        width: width,
        height: height,
      );
}

/// A detected paragraph block used by InspectorScreen for interactive bounding-box highlighting.
class OcrBlock {
  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  const OcrBlock({
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  OcrBlock copyWith({
    String? text,
    double? left,
    double? top,
    double? width,
    double? height,
  }) =>
      OcrBlock(
        text: text ?? this.text,
        left: left ?? this.left,
        top: top ?? this.top,
        width: width ?? this.width,
        height: height ?? this.height,
      );

  Map<String, dynamic> toJson() => {
        'text': text,
        'left': left,
        'top': top,
        'width': width,
        'height': height,
      };

  factory OcrBlock.fromJson(Map<String, dynamic> json) => OcrBlock(
        text: json['text'] as String? ?? '',
        left: (json['left'] as num?)?.toDouble() ?? 0.0,
        top: (json['top'] as num?)?.toDouble() ?? 0.0,
        width: (json['width'] as num?)?.toDouble() ?? 0.0,
        height: (json['height'] as num?)?.toDouble() ?? 0.0,
      );
}

/// Result of running on-device OCR on one upright cropped+rotated page image.
class OcrResult {
  final String fullText;
  final List<OcrLine> lines;
  final List<OcrBlock> blocks;
  final int imageWidth;
  final int imageHeight;

  const OcrResult({
    required this.fullText,
    required this.lines,
    this.blocks = const [],
    required this.imageWidth,
    required this.imageHeight,
  });

  int get wordCount {
    final trimmed = fullText.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed.split(RegExp(r'\s+')).length;
  }

  /// Returns a new [OcrResult] with block at [blockIndex] updated to [newText]
  /// and [fullText] recomputed from all non-empty blocks.
  OcrResult withUpdatedBlockText(int blockIndex, String newText) {
    if (blockIndex < 0 || blockIndex >= blocks.length) return this;
    final updatedBlocks = List<OcrBlock>.of(blocks);
    updatedBlocks[blockIndex] = updatedBlocks[blockIndex].copyWith(text: newText);
    final updatedFullText = updatedBlocks
        .map((b) => b.text.trim())
        .where((t) => t.isNotEmpty)
        .join('\n\n');
    return OcrResult(
      fullText: updatedFullText,
      lines: lines,
      blocks: updatedBlocks,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
  }

  Map<String, dynamic> toJson() => {
        'fullText': fullText,
        'imageWidth': imageWidth,
        'imageHeight': imageHeight,
        'lines': lines.map((l) => l.toJson()).toList(),
        'blocks': blocks.map((b) => b.toJson()).toList(),
      };

  factory OcrResult.fromJson(Map<String, dynamic> json) {
    final lines = (json['lines'] as List<dynamic>?)
            ?.map((e) => OcrLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const <OcrLine>[];
    final rawBlocks = (json['blocks'] as List<dynamic>?)
        ?.map((e) => OcrBlock.fromJson(e as Map<String, dynamic>))
        .toList();
    final blocks = (rawBlocks != null && rawBlocks.isNotEmpty)
        ? rawBlocks
        : lines
            .map(
              (l) => OcrBlock(
                text: l.text,
                left: l.left,
                top: l.top,
                width: l.width,
                height: l.height,
              ),
            )
            .toList();

    return OcrResult(
      fullText: json['fullText'] as String? ?? '',
      imageWidth: (json['imageWidth'] as num?)?.toInt() ?? 0,
      imageHeight: (json['imageHeight'] as num?)?.toInt() ?? 0,
      lines: lines,
      blocks: blocks,
    );
  }

  rust_pdf.OcrPageInput toRustPageInput() => rust_pdf.OcrPageInput(
        sourceWidth: imageWidth,
        sourceHeight: imageHeight,
        lines: lines.map((l) => l.toRustInput()).toList(),
      );
}

/// On-device Latin/Indonesian text recognition aligned to Rust's upright cropped+rotated geometry.
class OcrService {
  /// Runs ML Kit OCR on an existing image path using fast Rust header dimension inspection.
  Future<OcrResult> recognizeText(String imagePath) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFilePath(imagePath);
      final recognized = await recognizer.processImage(inputImage);

      final blocks = <OcrBlock>[
        for (final block in recognized.blocks)
          OcrBlock(
            text: block.text,
            left: block.boundingBox.left,
            top: block.boundingBox.top,
            width: block.boundingBox.width,
            height: block.boundingBox.height,
          ),
      ];

      final lines = <OcrLine>[
        for (final block in recognized.blocks)
          for (final line in block.lines)
            OcrLine(
              text: line.text,
              left: line.boundingBox.left,
              top: line.boundingBox.top,
              width: line.boundingBox.width,
              height: line.boundingBox.height,
            ),
      ];

      final dims = await rust_imaging.getImageDimensions(path: imagePath);

      return OcrResult(
        fullText: recognized.text,
        lines: lines,
        blocks: blocks,
        imageWidth: dims.$1,
        imageHeight: dims.$2,
      );
    } finally {
      await recognizer.close();
    }
  }

  /// Clockwise quarter turns to add to [recipe] so that its text reads upright, or null when no
  /// direction has enough text.
  ///
  /// Text lying on its side is usually found, but not always, so the other directions are tried
  /// only when the picture as it is gives no answer.
  Future<int?> turnsToUpright(PageEditRecipe recipe) async {
    final tempDir = await getTemporaryDirectory();
    final path = p.join(
      tempDir.path,
      'ocr_upright_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      for (final tried in const [0, 1, 3, 2]) {
        await rust_imaging.exportPageImage(
          recipe: recipe.copyWith(
            rotationQuarters: (recipe.rotationQuarters + tried) % 4,
          ),
          outputPath: path,
          quality: 85,
          maxDimension: 1280,
        );
        final found =
            await recognizer.processImage(InputImage.fromFilePath(path));
        final turns = turnsToReadUpright([
          for (final block in found.blocks)
            for (final line in block.lines)
              if (line.cornerPoints.length == 4)
                (
                  text: line.text,
                  angle:
                      readingAngle(line.cornerPoints[0], line.cornerPoints[1]),
                ),
        ]);
        if (turns != null) return (tried + turns) % 4;
      }
      return null;
    } finally {
      await recognizer.close();
      try {
        await File(path).delete();
      } on FileSystemException catch (_) {}
    }
  }

  /// Renders [recipe] upright with crop+rotation+filter (excluding signature overlays) via Rust
  /// to a temporary JPEG, runs ML Kit OCR so coordinates align 1:1 with the PDF image box, and cleans up.
  Future<OcrResult> recognizeRecipe(PageEditRecipe recipe) async {
    final tempDir = await getTemporaryDirectory();
    final tempPath = p.join(
      tempDir.path,
      'ocr_upright_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    final ocrRecipe = PageEditRecipe(
      sourcePath: recipe.sourcePath,
      cropQuad: recipe.cropQuad,
      rotationQuarters: recipe.rotationQuarters,
      fineAngleDeg: recipe.fineAngleDeg,
      filter: recipe.filter,
      brightness: recipe.brightness,
      contrast: recipe.contrast,
      signatures: const [],
    );

    try {
      await rust_imaging.exportPageImage(
        recipe: ocrRecipe,
        outputPath: tempPath,
        quality: 88,
        maxDimension: 2200,
      );
      return await recognizeText(tempPath);
    } finally {
      try {
        final f = File(tempPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }
}
