import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../models/recipe_extensions.dart';
import '../../models/scan_document.dart';
import '../../models/scan_page.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/pdf_service.dart';
import '../../services/rust_imaging_service.dart';
import '../inspector/inspector_screen.dart';

/// What the home screen does to the library, without anything on the screen.
class LibraryOperations {
  final FileService files;
  final NativeScannerChannel channel;
  final PdfService pdfs;
  final RustImagingService imaging;

  const LibraryOperations({
    required this.files,
    required this.channel,
    required this.pdfs,
    required this.imaging,
  });

  /// Moves all pages of [sources] to the end of [target], and returns it as saved.
  Future<ScanDocument> mergeInto(
    ScanDocument target,
    List<ScanDocument> sources,
  ) async {
    var merged = target;
    for (final source in sources) {
      if (source.id == target.id) continue;
      merged = await files.appendPagesToDocument(
        targetDocumentId: target.id,
        sourcePages: source.pages,
        removeSourceDocumentId: source.id,
      );
    }
    await _refreshThumbnails(merged);
    return merged;
  }

  /// Keeps the text and the signatures that were added to [page] in the inspector.
  Future<void> saveInspection(
    ScanDocument document,
    ScanPage page,
    InspectorResult result,
  ) async {
    final updated = await files.updateDocument(document.id, (saved) {
      final at = saved.pages.indexWhere((other) => other.id == page.id);
      if (at < 0) return;
      saved.pages[at] = saved.pages[at].copyWith(
        recipe: saved.pages[at].recipe.copyWith(
          signatures: result.updatedSignatures,
        ),
        cachedOcr: result.updatedOcr,
      );
      saved
        ..syncMetadataFlags()
        ..updatedAt = DateTime.now();
    });
    if (updated != null) await _refreshThumbnails(updated);
  }

  Future<void> setLocked(ScanDocument document, bool isLocked) =>
      files.updateDocument(
        document.id,
        (saved) => saved
          ..isLocked = isLocked
          ..updatedAt = DateTime.now(),
      );

  /// Makes one PDF of [paths]. Returns where the app keeps it, and where the user finds it.
  Future<({String path, String location})> mergePdfs(List<String> paths) async {
    final stamp = DateFormat('ddMMM_HHmmss').format(DateTime.now());
    final merged = await pdfs.mergePdfs(
      inputPdfPaths: paths,
      title: 'Gabungan_$stamp',
    );
    final location = await channel.saveToDownloads(
      sourcePath: merged.outputPath,
      fileName: p.basename(merged.outputPath),
      mimeType: 'application/pdf',
    );
    return (path: merged.outputPath, location: location);
  }

  /// Copies PDFs from elsewhere into the app and returns how many could be. One that cannot be read
  /// does not hold up the others.
  Future<int> importPdfs(List<String> paths) async {
    var count = 0;
    for (final path in paths) {
      try {
        await files.importExternalPdf(path);
        count++;
      } catch (e) {
        debugPrint('LibraryOperations.importPdfs: $e');
      }
    }
    return count;
  }

  /// The pages are already saved, so an old thumbnail is no reason to call this a failure.
  Future<void> _refreshThumbnails(ScanDocument document) async {
    try {
      await imaging.refreshDocumentThumbnails(document);
      await files.saveThumbnails(document);
    } catch (e) {
      debugPrint('LibraryOperations._refreshThumbnails: $e');
    }
  }
}
