import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/compression_level.dart';
import '../models/recipe_extensions.dart';
import '../models/scan_page.dart';
import '../src/rust/api/pdf_api.dart' as rust_pdf;
import '../src/rust/pipeline/recipe.dart';
import 'exported_files.dart';
import 'file_service.dart';
import 'native_scanner_channel.dart';
import 'ocr_service.dart';

/// What came of making a PDF smaller. Only [replaced] changes the file.
enum RecompressResult { replaced, notSmaller, unreadable }

/// Single-pass Rust PDF generation, size estimation, lossless merge, and lossless page reordering.
class PdfService {
  final FileService _fileService;
  final OcrService _ocrService;
  final NativeScannerChannel _nativeChannel;

  PdfService({
    FileService? fileService,
    OcrService? ocrService,
    NativeScannerChannel? nativeChannel,
  }) : _fileService = fileService ?? FileService(),
       _ocrService = ocrService ?? OcrService(),
       _nativeChannel = nativeChannel ?? NativeScannerChannel();

  /// Live slider size & effective DPI estimation via Rust header inspection.
  Future<rust_pdf.PdfSizeEstimate> estimatePdfSize({
    required List<PageEditRecipe> recipes,
    required double targetSizeMb,
    required bool makeSearchable,
  }) {
    return rust_pdf.estimatePdfSize(
      recipes: recipes,
      targetSizeMb: targetSizeMb,
      makeSearchable: makeSearchable,
    );
  }

  /// Builds a PDF in a single pass from [pages] (reusing cachedOcr or running upright ML Kit OCR
  /// when [makeSearchable] is enabled) and writes to app-private `DocScanner/exports/pdf/` (or [outputPath]).
  Future<rust_pdf.PdfBuildResult> buildPdfFromPages({
    required List<ScanPage> pages,
    required String title,
    required double targetSizeMb,
    bool showPageNumbers = false,
    String? watermarkText,
    bool makeSearchable = false,
    String? outputPath,
  }) async {
    final recipes = pages.map((p) => p.recipe).toList();
    List<rust_pdf.OcrPageInput>? ocrInputs;

    if (makeSearchable) {
      ocrInputs = <rust_pdf.OcrPageInput>[];
      for (final page in pages) {
        OcrResult? ocr = page.cachedOcr;
        if (ocr == null) {
          try {
            ocr = await _ocrService.recognizeRecipe(page.recipe);
            page.cachedOcr = ocr;
          } catch (_) {
            ocr = null;
          }
        }
        if (ocr != null) {
          ocrInputs.add(ocr.toRustPageInput());
        } else {
          ocrInputs.add(
            const rust_pdf.OcrPageInput(
              sourceWidth: 0,
              sourceHeight: 0,
              lines: [],
            ),
          );
        }
      }
    }

    final resolvedOutput = outputPath ?? await _resolvePrivatePdfPath(title);
    return rust_pdf.buildPdf(
      recipes: recipes,
      ocrPages: ocrInputs,
      options: rust_pdf.PdfExportOptions(
        title: title,
        targetSizeMb: targetSizeMb.clamp(0.5, 8.0),
        showPageNumbers: showPageNumbers,
        watermarkText:
            (watermarkText != null && watermarkText.trim().isNotEmpty)
            ? watermarkText.trim()
            : null,
        makeSearchable: makeSearchable,
      ),
      outputPath: resolvedOutput,
    );
  }

  /// Convenience builder for raw image paths (e.g. combining exported images into a PDF).
  Future<String> generatePdfFromImagePaths({
    required List<String> imagePaths,
    required String documentName,
    double targetSizeMb = 2.0,
    bool showPageNumbers = false,
    String? watermarkText,
    bool makeSearchable = false,
    String? outputPath,
  }) async {
    final pages = [
      for (int i = 0; i < imagePaths.length; i++)
        ScanPage(
          id: 'img_$i',
          imagePath: imagePaths[i],
          orderIndex: i,
          recipe: PageEditRecipeExt.defaultsForSource(imagePaths[i]),
        ),
    ];
    final res = await buildPdfFromPages(
      pages: pages,
      title: documentName,
      targetSizeMb: targetSizeMb,
      showPageNumbers: showPageNumbers,
      watermarkText: watermarkText,
      makeSearchable: makeSearchable,
      outputPath: outputPath,
    );
    return res.outputPath;
  }

  /// Losslessly merges multiple existing PDF files via lopdf without rasterizing pages.
  Future<rust_pdf.PdfBuildResult> mergePdfs({
    required List<String> inputPdfPaths,
    required String title,
    String? outputPath,
  }) async {
    final resolvedOutput = outputPath ?? await _resolvePrivatePdfPath(title);
    return rust_pdf.mergePdfs(
      inputPdfPaths: inputPdfPaths,
      outputPath: resolvedOutput,
    );
  }

  /// Losslessly subsets and/or reorders pages of an existing PDF (0-based [pageIndices]) via lopdf.
  Future<rust_pdf.PdfBuildResult> reorderPdfPages({
    required String inputPdfPath,
    required List<int> pageIndices,
    String? outputPath,
  }) {
    return rust_pdf.reorderPdfPages(
      inputPdfPath: inputPdfPath,
      pageIndices: pageIndices,
      outputPath: outputPath ?? inputPdfPath,
    );
  }

  /// Makes an existing PDF smaller by drawing its pages again as pictures, so text in it can no
  /// longer be searched. The original is only replaced once the new file is complete, has every
  /// page, and is smaller.
  Future<({int before, int after, RecompressResult result})>
  recompressExistingPdf(
    String pdfPath, {
    CompressionLevel level = CompressionLevel.medium,
    double? targetSizeMb,
  }) async {
    final before = await File(pdfPath).length();
    final pageCount = await _nativeChannel.getPdfPageCount(pdfPath);
    if (pageCount <= 0) {
      return (
        before: before,
        after: before,
        result: RecompressResult.unreadable,
      );
    }

    final tempDir = await getTemporaryDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final frames = [
      for (int i = 0; i < pageCount; i++)
        p.join(tempDir.path, 'recompress_${stamp}_$i.jpg'),
    ];
    // Beside the original, so that it can be renamed over it. Clearing the cache finds what a
    // closed app left behind by the end of this name.
    final smaller = '${p.withoutExtension(pdfPath)}_compressed.tmp';
    try {
      for (final (i, frame) in frames.indexed) {
        final rendered = await _nativeChannel.renderPdfPageThumb(
          pdfPath: pdfPath,
          pageIndex: i,
          maxWidth: 1800,
          outputPath: frame,
        );
        if (rendered == null) {
          return (
            before: before,
            after: before,
            result: RecompressResult.unreadable,
          );
        }
      }
      await generatePdfFromImagePaths(
        imagePaths: frames,
        documentName: p.basenameWithoutExtension(pdfPath),
        targetSizeMb: targetSizeMb ?? level.targetMb,
        outputPath: smaller,
      );
      final after = await File(smaller).length();
      if (after >= before) {
        return (
          before: before,
          after: before,
          result: RecompressResult.notSmaller,
        );
      }
      await File(smaller).rename(pdfPath);
      return (before: before, after: after, result: RecompressResult.replaced);
    } finally {
      for (final path in [...frames, smaller]) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }
  }

  /// A free place for a PDF that belongs to no document of its own.
  Future<String> _resolvePrivatePdfPath(String title) async {
    final safeName = FileService.sanitizeFileName(title);
    final baseName = safeName.toLowerCase().endsWith('.pdf')
        ? safeName.substring(0, safeName.length - 4)
        : safeName;
    final paths = await ExportedFiles(_fileService).pathsFor(
      await _fileService.getExportedPdfsDirectory(),
      baseName,
      ['.pdf'],
    );
    return paths.single;
  }
}
