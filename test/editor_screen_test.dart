// What the editor shows and does, seen from outside: the top bar, the filters and light, the pages
// and what is asked before anything is lost.
import 'dart:io';
import 'dart:typed_data';

import 'package:coba_aplikasi_flutter/features/camera/captured_page.dart';
import 'package:coba_aplikasi_flutter/features/crop/crop_screen.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_controller.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_screen.dart';
import 'package:coba_aplikasi_flutter/features/inspector/inspector_screen.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/rust_imaging_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/api/imaging_api.dart';
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'support/screen_harness.dart';

/// Draws every page as one pixel.
class _OnePixel extends RustImagingService {
  @override
  Future<Uint8List> renderPagePreview(
    PageEditRecipe recipe, {
    int maxDimension = 1280,
    int jpegQuality = 82,
  }) async => onePixel;

  @override
  Future<List<FilterPreviewThumb>> renderFilterThumbnails(
    PageEditRecipe recipe, {
    int thumbWidth = 160,
  }) async => [];
}

class _FullDisk extends FileService {
  @override
  Future<String> createDocumentFolder(String documentId) =>
      throw const FileSystemException('No space left on device');
}

void main() {
  useTemporaryLibrary();
  final files = FileService();

  Future<EditorController> newScan(
    WidgetTester tester, {
    int pages = 2,
    bool drawsPages = false,
  }) async {
    final editor = EditorController.fromImagePaths(
      [for (var i = 1; i <= pages; i++) 'none/$i.jpg'],
      documentName: 'Scan',
      imagingService: _OnePixel(),
      autoRenderPreviews: drawsPages,
    );
    addTearDown(editor.dispose);
    await tester.show(EditorScreen(controllerOverride: editor));
    return editor;
  }

  /// Opens a saved document from a screen that shows what the editor returned.
  Future<void> openSaved(WidgetTester tester, ScanDocument document) async {
    await tester.show(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push<dynamic>(
            context,
            MaterialPageRoute<dynamic>(
              builder: (_) => EditorScreen(document: document),
            ),
          ),
          child: const Text('Buka'),
        ),
      ),
    );
    await tester.tapOn(find.text('Buka'));
  }

  VoidCallback? pressed(WidgetTester tester, IconData icon) => tester
      .widget<IconButton>(find.widgetWithIcon(IconButton, icon))
      .onPressed;

  testWidgets('the top bar undoes and repeats', (tester) async {
    final editor = await newScan(tester);
    for (final tooltip in ['Kembali', 'Urungkan', 'Ulangi', 'Opsi dokumen']) {
      expect(find.byTooltip(tooltip), findsOne);
    }
    expect(find.bySemanticsLabel(RegExp('^Halaman 1 dari 2')), findsOne);
    expect(pressed(tester, LucideIcons.undo2), isNull);
    await tester.tapOn(find.text('Putar'));
    expect(editor.currentRecipe.rotationQuarters, 1);
    await tester.tapOn(find.byTooltip('Urungkan'));
    expect(editor.currentRecipe.rotationQuarters, 0);
    expect(pressed(tester, LucideIcons.undo2), isNull);
    await tester.tapOn(find.byTooltip('Ulangi'));
    expect(editor.currentRecipe.rotationQuarters, 1);
  });

  testWidgets('filters, light and applying to all pages', (tester) async {
    final editor = await newScan(tester);
    await tester.tapOn(find.byType(Switch));
    expect(editor.applyFilterToAll, isTrue);
    await tester.tapOn(find.text('Abu-abu'));
    expect(editor.pages.map((page) => page.recipe.filter), [
      DocumentFilter.grayscale,
      DocumentFilter.grayscale,
    ]);

    expect(find.byType(Slider), findsNothing);
    await tester.tapOn(find.text('Cahaya'));
    expect(find.text('Kecerahan'), findsOne);
    expect(find.text('Reset'), findsNothing);
    await tester.drag(find.byType(Slider).last, const Offset(60, 0));
    await tester.settle();
    expect(editor.currentRecipe.contrast, greaterThan(1));
    await tester.tapOn(find.text('Reset'));
    expect(editor.currentRecipe.contrast, 1);
    await tester.tapOn(find.text('Cahaya'));
    expect(find.byType(Slider), findsNothing);

    // The button in the dock folds the whole panel.
    await tester.tapOn(find.byIcon(LucideIcons.slidersHorizontal));
    expect(find.text('Abu-abu'), findsNothing);
  });

  testWidgets('the picture can be compared with the unfiltered one', (
    tester,
  ) async {
    final editor = await newScan(tester, drawsPages: true);
    expect(find.textContaining('Bandingkan'), findsNothing);
    editor.setFilter(DocumentFilter.bwPro);
    await tester.settle();
    await tester.tapOn(find.text('B&W Pro · Bandingkan'));
    expect(editor.compareModeEnabled, isTrue);
    expect(find.text('Sebelum'), findsOne);
    double handle() =>
        tester.getCenter(find.byIcon(LucideIcons.chevronLeft)).dx;
    final before = handle();
    await tester.drag(
      find.byIcon(LucideIcons.chevronLeft),
      const Offset(80, 0),
      warnIfMissed: false,
    );
    await tester.settle();
    expect(handle(), greaterThan(before + 30));
    await tester.tapOn(find.text('B&W Pro · Tutup Banding'));
    expect(find.text('Sebelum'), findsNothing);
  });

  testWidgets('the grid of all pages selects, deletes and leads on', (
    tester,
  ) async {
    final editor = await newScan(tester, pages: 3);
    Future<void> openGrid() =>
        tester.tapOn(find.bySemanticsLabel(RegExp('^Halaman . dari .')));

    await openGrid();
    expect(find.text('Semua Halaman (3)'), findsOne);
    await tester.tapOn(find.text('Hal 3'));
    expect(editor.currentIndex, 2);

    await openGrid();
    expect(find.text('Pisahkan Hal 3'), findsOne);
    final second = editor.pages[1].id;
    final delete = find.byTooltip('Hapus halaman 2');
    expect(tester.getSize(delete), const Size(48, 48));
    await tester.tapOn(delete);
    expect(find.text('Semua Halaman (2)'), findsOne);
    expect(editor.pages.map((page) => page.id), isNot(contains(second)));

    await tester.tapOn(find.text('Pisahkan Hal 2'));
    expect(find.text('Pisahkan halaman 2'), findsOne);
    expect(find.text('Scan_Hal2'), findsOne);
    await tester.tapOn(find.text('Batal'));

    await openGrid();
    await tester.tapOn(find.text('Tambah'));
    expect(find.text('Tambah halaman'), findsOne);
    expect(find.text('Scan Kamera Baru'), findsOne);
    expect(find.text('Impor dari Galeri Foto'), findsOne);
  });

  testWidgets('the filmstrip selects a page and adds new ones', (tester) async {
    final editor = await newScan(tester);
    await tester.tapOn(
      find.byKey(ValueKey('filmstrip_${editor.pages.last.id}')),
    );
    expect(find.text('Hal 2 dari 2'), findsOne);
    await tester.tapOn(find.bySemanticsLabel('Tambah halaman baru'));
    expect(find.text('Tambah halaman'), findsOne);
  });

  testWidgets('the dock opens the crop screen and the inspector', (
    tester,
  ) async {
    await newScan(tester);
    await tester.tapOn(find.text('Potong'));
    expect(find.byType(CropScreen), findsOne);
    Navigator.pop(tester.element(find.byType(CropScreen)));
    await tester.settle();
    await tester.tapOn(find.text('TTD'));
    expect(
      tester.widget<InspectorScreen>(find.byType(InspectorScreen)).initialTab,
      InspectorTab.sign,
    );
  });

  testWidgets('a marked page says why, until it is called fine', (
    tester,
  ) async {
    late ScanDocument document;
    await tester.runAsync(() async {
      document = await makeDocument(files, 'Surat', pages: 2);
      document.pages[1].issue = PageIssue.outline.label;
      await files.saveDocuments([document]);
    });
    await tester.show(EditorScreen(document: document));
    // The page that should be looked at comes first.
    expect(find.text('Hal 2 dari 2'), findsOne);
    expect(find.text('Tepi belum pasti'), findsOne);
    expect(find.text('Atur tepi'), findsOne);
    await tester.tapOn(find.text('Sudah benar'));
    expect(find.text('Tepi belum pasti'), findsNothing);
  });

  testWidgets('leaving a new scan asks first', (tester) async {
    await newScan(tester);
    await tester.tapOn(find.byTooltip('Kembali'));
    expect(find.text('Keluar tanpa menyimpan?'), findsOne);
    await tester.tapOn(find.text('Lanjut Edit'));
    expect(find.byType(EditorScreen), findsOne);
    await tester.tapOn(find.byTooltip('Kembali'));
    await tester.tapOn(find.text('Buang'));
    expect(find.byType(EditorScreen), findsNothing);
  });

  testWidgets('leaving a changed document asks what to do', (tester) async {
    late ScanDocument document;
    await tester.runAsync(() async {
      document = await makeDocument(files, 'Surat');
      await files.saveDocuments([document]);
    });
    await openSaved(tester, document);
    await tester.tapOn(find.byTooltip('Kembali'));
    expect(find.byType(EditorScreen), findsNothing);

    await tester.tapOn(find.text('Buka'));
    await tester.tapOn(find.text('Putar'));
    await tester.tapOn(find.byTooltip('Kembali'));
    expect(find.text('Simpan perubahan?'), findsOne);
    await tester.tapOn(find.text('Batal'));
    expect(find.byType(EditorScreen), findsOne);
    await tester.tapOn(find.byTooltip('Kembali'));
    await tester.tapOn(find.text('Buang'));
    expect(find.byType(EditorScreen), findsNothing);
  });

  testWidgets('deleting the last page deletes the document', (tester) async {
    late ScanDocument document;
    await tester.runAsync(() async {
      document = await makeDocument(files, 'Surat', pages: 2);
      await files.saveDocuments([document]);
    });
    await openSaved(tester, document);
    await tester.tapOn(find.text('Hapus'));
    expect(find.text('Hal 1 dari 1'), findsOne);
    await tester.tapOn(find.text('Hapus'));
    expect(find.text('Hapus "Surat"?'), findsOne);
    await tester.tapOn(find.widgetWithText(FilledButton, 'Hapus'));
    expect(find.byType(EditorScreen), findsNothing);
    expect(await tester.runAsync(files.loadDocuments), isEmpty);
  });

  testWidgets('a page is taken out into its own document', (tester) async {
    late ScanDocument document;
    await tester.runAsync(() async {
      document = await makeDocument(files, 'Surat', pages: 2);
      await files.saveDocuments([document]);
    });
    await openSaved(tester, document);
    await tester.tapOn(find.byTooltip('Opsi dokumen'));
    await tester.tapOn(find.text('Pisahkan halaman 1'));
    await tester.enterText(find.byType(TextField), 'Lampiran');
    await tester.tapOn(find.widgetWithText(FilledButton, 'Pisahkan'));
    expect(find.text('Halaman jadi dokumen sendiri: "Lampiran"'), findsOne);
    expect(find.text('Hal 1 dari 1'), findsOne);
  });

  testWidgets('an error is told in plain words', (tester) async {
    final editor = EditorController.fromImagePaths(
      ['none/1.jpg'],
      documentName: 'Scan',
      fileService: _FullDisk(),
      autoRenderPreviews: false,
    );
    addTearDown(editor.dispose);
    await tester.show(EditorScreen(controllerOverride: editor));
    await tester.tapOn(find.text('Simpan'));
    await tester.tapOn(find.text('Simpan ke pustaka'));
    expect(find.text('Gagal menyimpan.'), findsOne);
    expect(find.textContaining('No space'), findsNothing);
    expect(find.byType(EditorScreen), findsOne);
  });
}
