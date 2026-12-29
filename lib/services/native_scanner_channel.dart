import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'scan_session.dart';

/// OS-level Android MethodChannel bridge for ML Kit Document Scanner, Share/Shortcut intents,
/// Scoped Storage public exports (MediaStore / SAF), BiometricPrompt lock, and native PdfRenderer thumbnails.
class NativeScannerChannel {
  static const MethodChannel _channel = MethodChannel(
    'com.example.coba_aplikasi_flutter/image_processing',
  );

  /// Launches Google ML Kit Document Scanner (SCANNER_MODE_FULL, JPEG output, gallery allowed).
  /// Returns an empty list when the user cancels; throws when the scanner cannot run,
  /// so the caller can say so instead of appearing to do nothing.
  Future<List<String>> scanDocument() async {
    final List<dynamic>? paths = await _channel.invokeMethod<List<dynamic>>(
      'scanDocument',
    );
    return paths?.cast<String>() ?? const [];
  }

  /// Asks for the camera permission when needed; true once the camera may be used.
  Future<bool> requestCameraPermission() async {
    return await _channel.invokeMethod<bool>('requestCameraPermission') ??
        false;
  }

  /// Creates the texture the Rust camera draws on. `isUpright` is false when Flutter receives
  /// frames as the sensor sees them and has to turn them itself.
  Future<({int textureId, bool isUpright})> openCameraPreview({
    required int width,
    required int height,
  }) async {
    final reply = await _channel.invokeMapMethod<String, dynamic>(
      'openCameraPreview',
      {'width': width, 'height': height},
    );
    return (
      textureId: (reply!['textureId'] as num).toInt(),
      isUpright: reply['isUpright'] as bool,
    );
  }

  /// Releases the preview texture. Stop the Rust camera first.
  Future<void> closeCameraPreview() =>
      _channel.invokeMethod<void>('closeCameraPreview');

  /// Consumes pending ACTION_SEND / ACTION_SEND_MULTIPLE shared image paths copied to cacheDir.
  Future<List<String>> getSharedImages() async {
    try {
      final List<dynamic>? paths = await _channel.invokeMethod<List<dynamic>>(
        'getSharedImages',
      );
      return paths?.cast<String>() ?? const [];
    } catch (e) {
      debugPrint('NativeScannerChannel.getSharedImages error: $e');
      return const [];
    }
  }

  /// Consumes pending ACTION_SEND / ACTION_SEND_MULTIPLE shared PDF paths copied to cacheDir.
  Future<List<String>> getSharedPdfs() async {
    try {
      final List<dynamic>? paths = await _channel.invokeMethod<List<dynamic>>(
        'getSharedPdfs',
      );
      return paths?.cast<String>() ?? const [];
    } catch (e) {
      debugPrint('NativeScannerChannel.getSharedPdfs error: $e');
      return const [];
    }
  }

  /// Takes the pages that Google's scanner delivered after Android had closed the app behind it, so
  /// no [scanDocument] was waiting for them. They are in the folder of [ScanSession] already.
  Future<List<String>> getRecoveredScan() async {
    try {
      final paths = await _channel.invokeListMethod<String>('getRecoveredScan');
      return paths ?? const [];
    } catch (e) {
      debugPrint('NativeScannerChannel.getRecoveredScan error: $e');
      return const [];
    }
  }

  /// Returns and clears the QUICK_SCAN launcher shortcut flag.
  Future<bool> consumeQuickScanFlag() async {
    try {
      final bool? launched = await _channel.invokeMethod<bool>(
        'consumeQuickScanFlag',
      );
      return launched ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Prompts Android BiometricPrompt (fingerprint / face / device PIN fallback).
  Future<bool> authenticateBiometric({
    String title = 'Verifikasi Identitas',
    String subtitle =
        'Gunakan sidik jari atau kunci layar untuk membuka dokumen',
  }) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>(
        'authenticateBiometric',
        <String, String>{'title': title, 'subtitle': subtitle},
      );
      return ok ?? false;
    } catch (e) {
      debugPrint('NativeScannerChannel.authenticateBiometric error: $e');
      return false;
    }
  }

  /// Exports a file to public `Download/DocScanner/PDF` or `Download/DocScanner/Teks`
  /// via MediaStore (API 29+) or SAF (API 24-28).
  Future<String> saveToDownloads({
    required String sourcePath,
    required String fileName,
    String mimeType = 'application/pdf',
  }) async {
    final String? publicLocation = await _channel.invokeMethod<String>(
      'saveToDownloads',
      {'sourcePath': sourcePath, 'fileName': fileName, 'mimeType': mimeType},
    );
    final folder = mimeType.startsWith('image/')
        ? 'Foto'
        : (mimeType.startsWith('text/') ? 'Teks' : 'PDF');
    return publicLocation ?? 'Download/DocScanner/$folder/$fileName';
  }

  /// Copies the PDFs in [sourceDir], folders included, to `Download/DocScanner/PDF/`[folder] and
  /// returns where they went. Null on Android 9 and older, which let an app save only one file at
  /// a time.
  Future<String?> saveFolderToDownloads({
    required String sourceDir,
    required String folder,
  }) => _channel.invokeMethod<String>('saveFolderToDownloads', {
    'sourceDir': sourceDir,
    'folder': folder,
  });

  /// Exports a JPEG/PNG image to public `Download/DocScanner/Foto` via MediaStore (API 29+) or SAF.
  Future<String> saveToGallery({
    required String sourcePath,
    required String fileName,
  }) async {
    final String? publicLocation = await _channel.invokeMethod<String>(
      'saveToGallery',
      {'sourcePath': sourcePath, 'fileName': fileName},
    );
    return publicLocation ?? 'Download/DocScanner/Foto/$fileName';
  }

  /// Returns the page count of an existing PDF file using Android PdfRenderer.
  Future<int> getPdfPageCount(String pdfPath) async {
    final int? count = await _channel.invokeMethod<int>('getPdfPageCount', {
      'pdfPath': pdfPath,
    });
    return count ?? 0;
  }

  /// Renders a single PDF page to a JPEG thumbnail on disk via Android PdfRenderer.
  Future<String?> renderPdfPageThumb({
    required String pdfPath,
    required int pageIndex,
    required String outputPath,
    int maxWidth = 420,
  }) async {
    try {
      return await _channel.invokeMethod<String>('renderPdfPageThumb', {
        'pdfPath': pdfPath,
        'pageIndex': pageIndex,
        'maxWidth': maxWidth,
        'outputPath': outputPath,
      });
    } catch (e) {
      debugPrint('NativeScannerChannel.renderPdfPageThumb error: $e');
      return null;
    }
  }
}
