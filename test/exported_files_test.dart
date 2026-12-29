// Exports of different documents with the same name must not take each other's place, and a
// file cannot be renamed over another one.
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/export/export_sheet.dart';
import 'package:coba_aplikasi_flutter/features/image_gallery/image_gallery_screen.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/exported_files.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/pdf_service.dart';
import 'package:coba_aplikasi_flutter/services/rust_imaging_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/api/pdf_api.dart' as rust;
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Writes the ids of the pages instead of a PDF.
class _Pdf extends PdfService {
  @override
  Future<rust.PdfBuildResult> buildPdfFromPages({
    required List<ScanPage> pages,
    required String title,
    required double targetSizeMb,
    bool showPageNumbers = false,
    String? watermarkText,
    bool makeSearchable = false,
    String? outputPath,
  }) async {
    File(outputPath!).writeAsStringSync(pages.map((page) => page.id).join(' '));
    return rust.PdfBuildResult(
      outputPath: outputPath,
      finalBytes: BigInt.one,
      pageCount: pages.length,
      elapsedMs: BigInt.zero,
    );
  }
}

class _Imaging extends RustImagingService {
  @override
  Future<String> exportPageImage(
    PageEditRecipe recipe, {
    required String outputPath,
    int quality = 90,
    int? maxDimension,
  }) async {
    File(outputPath).writeAsStringSync(recipe.sourcePath);
    return outputPath;
  }
}

class _Channel extends NativeScannerChannel {
  @override
  Future<String> saveToDownloads({
    required String sourcePath,
    required String fileName,
    String mimeType = 'application/pdf',
  }) async => 'Download';

  @override
  Future<String> saveToGallery({
    required String sourcePath,
    required String fileName,
  }) async => 'Download';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final files = FileService();

  setUp(() {
    dir = Directory.systemTemp.createTempSync('exported_files');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Map<String, String> contents(String kind) => {
    for (final file in Directory(
      p.join(dir.path, 'DocScanner', 'exports', kind),
    ).listSync().whereType<File>())
      p.basename(file.path): file.readAsStringSync(),
  };

  ScanDocument document(String id, {int pages = 1, String? pdfPath}) =>
      ScanDocument(
        id: id,
        name: 'Tugas',
        folderPath: dir.path,
        pdfPath: pdfPath,
        pages: [
          for (var i = 1; i <= pages; i++)
            ScanPage(id: '$id$i', imagePath: '$id$i.jpg'),
        ],
      );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> export(
    WidgetTester tester,
    ScanDocument document, {
    (String, String)? part,
    bool asPhotos = false,
  }) async {
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      // The sheet closes itself, so every export starts a new app.
      MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: ExportSheet(
            pages: document.pages,
            initialTitle: document.name,
            persistedDocument: document,
            pdfService: _Pdf(),
            imagingService: _Imaging(),
            nativeChannel: _Channel(),
            fileService: files,
          ),
        ),
      ),
    );
    await settle(tester);
    if (asPhotos) await tester.tap(find.text('Gambar JPG'));
    if (part case (final from, final to)) {
      await tester.tap(find.text('Pilih halaman'));
      await settle(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Dari'), from);
      await tester.enterText(find.widgetWithText(TextField, 'Sampai'), to);
    }
    await settle(tester);
    await tester.tap(find.text('Simpan ke Perangkat'));
    await settle(tester);
  }

  testWidgets('B-06 documents with the same name keep their own PDF', (
    tester,
  ) async {
    final (a, b) = (document('a', pages: 3), document('b', pages: 3));
    await tester.runAsync(() => files.saveDocuments([a, b]));
    await export(tester, a);
    await export(tester, b);
    // Again, so each replaces its own.
    await export(tester, a);
    await export(tester, b);
    expect(contents('pdf'), {
      'Tugas.pdf': 'a1 a2 a3',
      'Tugas (2).pdf': 'b1 b2 b3',
    });
    final saved = await tester.runAsync(files.loadDocuments);
    expect(
      {for (final doc in saved!) doc.id: p.basename(doc.pdfPath!)},
      {'a': 'Tugas.pdf', 'b': 'Tugas (2).pdf'},
    );
  });

  testWidgets('B-06 a part of a document keeps its own PDF too', (
    tester,
  ) async {
    final (a, b) = (document('a', pages: 3), document('b', pages: 3));
    await tester.runAsync(() => files.saveDocuments([a, b]));
    await export(tester, a);
    for (var i = 0; i < 2; i++) {
      await export(tester, a, part: ('1', '2'));
      await export(tester, b, part: ('1', '2'));
    }
    expect(contents('pdf'), {
      'Tugas.pdf': 'a1 a2 a3',
      'Tugas_hal_1-2.pdf': 'a1 a2',
      'Tugas_hal_1-2 (2).pdf': 'b1 b2',
    });
  });

  testWidgets('B-06 photos of documents with the same name are all kept', (
    tester,
  ) async {
    final (a, b) = (document('a', pages: 2), document('b', pages: 2));
    await tester.runAsync(() => files.saveDocuments([a, b]));
    for (var i = 0; i < 2; i++) {
      await export(tester, a, asPhotos: true);
      await export(tester, b, asPhotos: true);
    }
    expect(contents('images'), {
      'Tugas_1.jpg': 'a1.jpg',
      'Tugas_2.jpg': 'a2.jpg',
      'Tugas (2)_1.jpg': 'b1.jpg',
      'Tugas (2)_2.jpg': 'b2.jpg',
    });
  });

  group('names', () {
    late Directory folder;
    late ExportedFiles exports;

    setUp(() async {
      folder = await files.getExportedPdfsDirectory();
      exports = ExportedFiles(files);
    });

    File put(String name) =>
        File(p.join(folder.path, name))..writeAsStringSync(name);

    Future<String> nameFor(String? id) async => p.basename(
      (await exports.pathsFor(folder, 'Tugas', [
        '.pdf',
      ], documentId: id)).single,
    );

    test('a PDF from an older version is replaced by its document', () async {
      final pdf = put('Tugas.pdf').path;
      await files.saveDocuments([document('a', pdfPath: pdf), document('b')]);
      expect(await nameFor('a'), 'Tugas.pdf');
      expect(await nameFor('b'), 'Tugas (2).pdf');
      expect(await nameFor(null), 'Tugas (2).pdf');
    });

    test('a PDF that two documents point to belongs to neither', () async {
      final pdf = put('Tugas.pdf').path;
      await files.saveDocuments([
        document('a', pdfPath: pdf),
        document('b', pdfPath: pdf),
      ]);
      expect(await nameFor('a'), 'Tugas (2).pdf');
    });

    test('capitals do not make another name', () async {
      put('TUGAS.pdf');
      expect(await nameFor(null), 'Tugas (2).pdf');
    });

    test(
      'a document follows its renamed PDF and forgets a deleted one',
      () async {
        final pdf = put('Tugas.pdf');
        await files.saveDocuments([document('a', pdfPath: pdf.path)]);
        await exports.claim([pdf.path], 'a');
        final renamed = p.join(folder.path, 'Lama.pdf');
        await exports.rename(pdf, renamed);
        expect((await files.loadDocuments()).single.pdfPath, renamed);
        put('Tugas.pdf');
        expect(await nameFor('a'), 'Tugas (2).pdf');

        await exports.delete(renamed);
        expect((await files.loadDocuments()).single.pdfPath, isNull);
      },
    );
  });

  testWidgets('B-05 a photo cannot get the name of another one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final folder = await files.getExportedImagesDirectory();
      File(p.join(folder.path, 'Tugas.jpg')).writeAsStringSync('tugas');
      File(p.join(folder.path, 'Rapor.jpg')).writeAsStringSync('rapor');
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ImageGalleryScreen(isGridView: false)),
      ),
    );
    await settle(tester);

    Future<void> rename(String from, String to) async {
      await tester.longPress(find.text(from));
      await settle(tester);
      await tester.tap(find.text('Ganti Nama'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), to);
      await tester.tap(find.text('Simpan'));
      await settle(tester);
    }

    await rename('Rapor', 'tugas');
    expect(find.text('Nama ini sudah dipakai. Pilih nama lain.'), findsOne);
    expect(contents('images'), {'Tugas.jpg': 'tugas', 'Rapor.jpg': 'rapor'});
    await tester.tap(find.text('Batal'));
    await settle(tester);

    await rename('Rapor', 'Rapor');
    await rename('Rapor', 'RAPOR');
    expect(find.byType(AlertDialog), findsNothing);
    expect(contents('images'), {'Tugas.jpg': 'tugas', 'RAPOR.jpg': 'rapor'});
  });
}
