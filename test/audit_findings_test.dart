// Reproduces other findings of docs/AUDIT.md. The number in each name is the finding.
//
// These tests describe the wanted behaviour and FAIL on the current code.
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/home/home_screen.dart';
import 'package:coba_aplikasi_flutter/features/pdf_gallery/pdf_gallery_screen.dart';
import 'package:coba_aplikasi_flutter/models/doc_group.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/library/library_store.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/pdf_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/stores.dart';

class _NoRust implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The phone is full, or the app is closed, just when a change is written.
class _FullDisk implements LibraryStore {
  final LibraryStore _store;

  _FullDisk(this._store);

  @override
  Future<List<ScanDocument>> documents() => _store.documents();

  @override
  Future<ScanDocument?> document(String id) => _store.document(id);

  @override
  Future<List<ScanDocument>> places() => _store.places();

  @override
  Future<List<DocGroup>> groups() => _store.groups();

  @override
  Future<void> write({
    List<ScanDocument> documents = const [],
    Set<String> onTop = const {},
    List<ScanDocument> places = const [],
    Set<String> removed = const {},
    List<DocGroup>? groups,
  }) => throw const FileSystemException('No space left on device');

  @override
  Future<void> replace({
    List<ScanDocument>? documents,
    List<DocGroup>? groups,
  }) => throw const FileSystemException('No space left on device');
}

/// A PDF of three pages of which the second cannot be drawn.
class _BadPage extends NativeScannerChannel {
  @override
  Future<int> getPdfPageCount(String pdfPath) async => 3;

  @override
  Future<String?> renderPdfPageThumb({
    required String pdfPath,
    required int pageIndex,
    int maxWidth = 420,
    required String outputPath,
  }) async {
    if (pageIndex == 1) return null;
    File(outputPath).writeAsStringSync('$pageIndex');
    return outputPath;
  }
}

class _CountsPages extends PdfService {
  int? pages;

  _CountsPages() : super(nativeChannel: _BadPage());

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
    pages = imagePaths.length;
    File(outputPath!).writeAsStringSync('smaller');
    return outputPath;
  }
}

/// Counts how often a fingerprint was asked for, and never accepts one.
class _Locked extends NativeScannerChannel {
  int asked = 0;

  @override
  Future<bool> authenticateBiometric({
    String title = '',
    String subtitle = '',
  }) async {
    asked++;
    return false;
  }
}

void main() => forEachStore(() {
  late Directory dir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockRust(_NoRust());
  });

  setUp(() {
    dir = Directory.systemTemp.createTempSync('audit_findings');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<ScanDocument> document(
    FileService files,
    String id, {
    bool isLocked = false,
  }) async {
    final folder = await files.createDocumentFolder(id);
    final photo = File(p.join(folder, 'orig_p.jpg'))..writeAsStringSync(id);
    return ScanDocument(
      id: id,
      name: 'Dokumen $id',
      folderPath: folder,
      isLocked: isLocked,
      pages: [ScanPage(id: 'p_$id', imagePath: photo.path)],
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  test('B-02 changes made at the same time are all kept', () async {
    final files = FileService();
    await Future.wait([for (var i = 0; i < 5; i++) files.createGroup('G$i')]);
    expect(await files.loadGroups(), hasLength(5));
  });

  test('B-02 a document changed while others are saved keeps both', () async {
    final files = FileService();
    await files.saveDocument(await document(files, 'a'));
    await Future.wait([
      for (var i = 0; i < 5; i++)
        document(files, 'n$i').then(FileService().saveDocument),
      files.updateDocument('a', (saved) => saved.isLocked = true),
      files.createGroup('G'),
    ]);
    final saved = await files.loadDocuments();
    expect(saved, hasLength(6));
    expect(saved.firstWhere((doc) => doc.id == 'a').isLocked, isTrue);
  });

  test('B-02 a change that fails does not hold up the next one', () async {
    final files = FileService();
    await files.saveDocument(await document(files, 'a'));
    final failing = files.updateDocument('a', (_) => throw StateError('no'));
    final next = files.updateDocument('a', (saved) => saved.name = 'Baru');
    await expectLater(failing, throwsStateError);
    expect((await next)?.name, 'Baru');
  });

  test('B-03 a merge that fails keeps the photos of both documents', () async {
    final files = FileService();
    final (a, b) = (await document(files, 'a'), await document(files, 'b'));
    await files.saveDocuments([a, b]);
    final open = FileService.openStore;
    addTearDown(() {
      FileService.openStore = open;
      FileService.forgetStores();
    });
    FileService.openStore = (folder, onRepair) async =>
        _FullDisk(await open(folder, onRepair));
    FileService.forgetStores();
    await expectLater(
      files.appendPagesToDocument(
        targetDocumentId: 'a',
        sourcePages: b.pages,
        removeSourceDocumentId: 'b',
      ),
      throwsA(isA<FileSystemException>()),
    );
    for (final saved in await files.loadDocuments()) {
      expect(
        File(saved.pages.first.imagePath).existsSync(),
        isTrue,
        reason: 'the photo of ${saved.name} is gone',
      );
    }
  });

  test('B-04 compressing a PDF never drops a page', () async {
    final pdf = File(p.join(dir.path, 'asli.pdf'))
      ..writeAsStringSync('original with three pages');
    final service = _CountsPages();
    try {
      await service.recompressExistingPdf(pdf.path);
    } catch (_) {
      // Refusing is fine, as long as the original is still there.
    }
    expect(
      service.pages == 3 || pdf.readAsStringSync().startsWith('original'),
      isTrue,
      reason: 'the original was replaced by one of ${service.pages} pages',
    );
  });

  testWidgets('B-05 renaming a PDF does not erase another one', (tester) async {
    tester.view.physicalSize = const Size(411, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory pdfs;
    await tester.runAsync(() async {
      pdfs = await FileService().getExportedPdfsDirectory();
      File(p.join(pdfs.path, 'Tugas.pdf')).writeAsStringSync('tugas');
      File(p.join(pdfs.path, 'Rapor.pdf')).writeAsStringSync('rapor');
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: PdfGalleryScreen(isGridView: false)),
        ),
      );
    });
    await settle(tester);
    await tester.longPress(find.text('Rapor'));
    await settle(tester);
    await tester.tap(find.text('Ganti Nama'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Tugas');
    await tester.tap(find.text('Simpan'));
    await settle(tester);
    expect([
      for (final file in pdfs.listSync().whereType<File>())
        file.readAsStringSync(),
    ], unorderedEquals(['tugas', 'rapor']));
  });

  testWidgets('S-01 a locked document cannot be deleted by selecting it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(411, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final files = FileService();
    final channel = _Locked();
    await tester.runAsync(() async {
      await files.saveDocuments([await document(files, 'ktp', isLocked: true)]);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            fileService: files,
            scannerChannel: channel,
            enablePlatformChecks: false,
          ),
        ),
      );
    });
    await settle(tester);
    await tester.tap(find.text('Pilih'));
    await settle(tester);
    await tester.tap(find.text('Dokumen ktp'));
    await settle(tester);
    await tester.tap(find.byTooltip('Hapus pilihan'));
    await settle(tester);
    final confirm = find.widgetWithText(FilledButton, 'Hapus');
    if (confirm.evaluate().isNotEmpty) await tester.tap(confirm);
    await settle(tester);
    final left = await tester.runAsync(files.loadDocuments);
    expect(
      left,
      hasLength(1),
      reason: 'deleted after asking for a fingerprint ${channel.asked} times',
    );
  });
});
