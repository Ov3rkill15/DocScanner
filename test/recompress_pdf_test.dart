// "Kompres Ukuran" keeps the original PDF unless the new one is complete and smaller.
import 'dart:io';

import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/pdf_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Pages extends NativeScannerChannel {
  final int? broken;
  _Pages({this.broken});

  @override
  Future<int> getPdfPageCount(String pdfPath) async => 3;

  @override
  Future<String?> renderPdfPageThumb({
    required String pdfPath,
    required int pageIndex,
    int maxWidth = 420,
    required String outputPath,
  }) async {
    File(outputPath).writeAsStringSync('$pageIndex');
    return pageIndex == broken ? null : outputPath;
  }
}

class _Builder extends PdfService {
  final String content;
  final bool fails;

  _Builder(this.content, {this.fails = false, int? broken})
    : super(nativeChannel: _Pages(broken: broken));

  @override
  Future<String> generatePdfFromImagePaths({
    required List<String> imagePaths,
    required String documentName,
    double targetSizeMb = 2,
    bool showPageNumbers = false,
    String? watermarkText,
    bool makeSearchable = false,
    String? outputPath,
  }) async {
    expect(imagePaths, hasLength(3));
    File(outputPath!).writeAsStringSync(content);
    if (fails) throw const FileSystemException('No space left on device');
    return outputPath;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File pdf;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('recompress');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    pdf = File(p.join(dir.path, 'asli.pdf'))..writeAsStringSync('original');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void expectOnlyThePdf(String content) {
    expect(pdf.readAsStringSync(), content);
    expect(dir.listSync().map((file) => p.basename(file.path)), ['asli.pdf']);
  }

  test('a smaller file takes the place of the original', () async {
    final done = await _Builder('small').recompressExistingPdf(pdf.path);
    expect(done, (before: 8, after: 5, result: RecompressResult.replaced));
    expectOnlyThePdf('small');
  });

  test('a file that is not smaller is thrown away', () async {
    final done = await _Builder('much bigger').recompressExistingPdf(pdf.path);
    expect(done, (before: 8, after: 8, result: RecompressResult.notSmaller));
    expectOnlyThePdf('original');
  });

  test('a page that cannot be drawn keeps the original', () async {
    final done = await _Builder(
      'small',
      broken: 2,
    ).recompressExistingPdf(pdf.path);
    expect(done.result, RecompressResult.unreadable);
    expectOnlyThePdf('original');
  });

  test('a build that stops halfway keeps the original', () async {
    await expectLater(
      _Builder('half', fails: true).recompressExistingPdf(pdf.path),
      throwsA(isA<FileSystemException>()),
    );
    expectOnlyThePdf('original');
  });
}
