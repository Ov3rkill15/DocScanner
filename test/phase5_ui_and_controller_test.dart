import 'dart:io';

import 'package:coba_aplikasi_flutter/config/app_theme.dart';
import 'package:coba_aplikasi_flutter/features/crop/crop_screen.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_controller.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_screen.dart';
import 'package:coba_aplikasi_flutter/features/export/export_sheet.dart';
import 'package:coba_aplikasi_flutter/features/home/home_screen.dart';
import 'package:coba_aplikasi_flutter/features/id_card/id_card_mode_screen.dart';
import 'package:coba_aplikasi_flutter/features/signature/signature_screen.dart';
import 'package:coba_aplikasi_flutter/models/recipe_extensions.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/ocr_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:coba_aplikasi_flutter/widgets/app_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

final RegExp _emojiRegex = RegExp(
  r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]',
  unicode: true,
);

void _assertZeroEmojisInTree(WidgetTester tester) {
  for (final widget in tester.allWidgets) {
    if (widget is Text && widget.data != null) {
      expect(
        _emojiRegex.hasMatch(widget.data!),
        isFalse,
        reason: 'Unexpected Unicode emoji found in Text("${widget.data}")',
      );
    } else if (widget is RichText) {
      final plain = widget.text.toPlainText();
      expect(
        _emojiRegex.hasMatch(plain),
        isFalse,
        reason: 'Unexpected Unicode emoji found in RichText("$plain")',
      );
    }
  }
}

void main() {
  group('Phase 5: EditorController Non-Destructive Recipe & Undo/Redo', () {
    test(
      'Rotate preserves Filter, Filter preserves Rotate & Crop, Undo/Redo restores exact state',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'docscanner_ctrl_',
        );
        try {
          final rawA = File(p.join(tempDir.path, 'page_a.jpg'))
            ..writeAsBytesSync([10, 20, 30, 40]);
          final rawB = File(p.join(tempDir.path, 'page_b.jpg'))
            ..writeAsBytesSync([50, 60, 70, 80]);

          final ctrl = EditorController.fromImagePaths([
            rawA.path,
            rawB.path,
          ], autoRenderPreviews: false);
          addTearDown(ctrl.dispose);

          expect(ctrl.pageCount, 2);
          expect(ctrl.canUndo, isFalse);
          expect(ctrl.currentRecipe.filter, DocumentFilter.original);
          expect(ctrl.currentRecipe.rotationQuarters, 0);

          // 1. Apply B&W Pro filter on page 0
          ctrl.setFilter(DocumentFilter.bwPro);
          expect(ctrl.currentRecipe.filter, DocumentFilter.bwPro);
          expect(ctrl.currentRecipe.rotationQuarters, 0);
          expect(ctrl.canUndo, isTrue);

          // 2. Rotate clockwise -> must preserve B&W Pro filter
          ctrl.rotateClockwise();
          expect(ctrl.currentRecipe.rotationQuarters, 1);
          expect(ctrl.currentRecipe.filter, DocumentFilter.bwPro);

          // 3. Apply perspective crop -> must preserve filter
          final customQuad = makeQuadFromList(const [
            Point2D(x: 0.05, y: 0.06),
            Point2D(x: 0.95, y: 0.05),
            Point2D(x: 0.94, y: 0.95),
            Point2D(x: 0.06, y: 0.94),
          ]);
          ctrl.applyCropResult(
            CropScreenResult(cropQuad: customQuad, rotationQuarters: 1),
          );
          expect(ctrl.currentRecipe.cropQuad, isNotNull);
          expect(ctrl.currentRecipe.filter, DocumentFilter.bwPro);

          // 4. Switch filter to Magic Color -> must preserve rotation & cropQuad
          ctrl.setFilter(DocumentFilter.magicColor);
          expect(ctrl.currentRecipe.filter, DocumentFilter.magicColor);
          expect(ctrl.currentRecipe.rotationQuarters, 1);
          expect(ctrl.currentRecipe.cropQuad![0].x, closeTo(0.05, 1e-4));

          // 5. Verify raw source image bytes on disk were NEVER touched
          expect(rawA.readAsBytesSync(), [10, 20, 30, 40]);
          expect(ctrl.currentPage.imagePath, rawA.path);

          // 6. Enable applyFilterToAll -> syncs page 1 to Magic Color
          expect(ctrl.pages[1].recipe.filter, DocumentFilter.original);
          ctrl.setApplyFilterToAll(true);
          expect(ctrl.pages[1].recipe.filter, DocumentFilter.magicColor);

          // 7. Undo step-by-step and Redo
          ctrl.undo(); // undoes batch filter sync
          expect(ctrl.pages[1].recipe.filter, DocumentFilter.original);
          expect(ctrl.canRedo, isTrue);

          ctrl.undo(); // undoes Magic Color -> back to B&W Pro
          expect(ctrl.currentRecipe.filter, DocumentFilter.bwPro);
          expect(ctrl.currentRecipe.cropQuad, isNotNull);

          ctrl.redo(); // restores Magic Color
          expect(ctrl.currentRecipe.filter, DocumentFilter.magicColor);
        } finally {
          await tempDir.delete(recursive: true);
        }
      },
    );
  });

  group('Phase 5: Dual-Mode Studio Widget Tests & Zero-Emoji Invariant', () {
    testWidgets(
      'HomeScreen renders Bento tools, category filters, OCR search, floating dock, and zero emojis',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 932));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('docscanner_home_'),
        );
        final dir = tempDir!;
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await dir.exists()) {
              await dir.delete(recursive: true);
            }
          });
        });

        final fileService = FileService(baseDirOverride: () async => dir);

        // Start empty -> verify empty state CTA
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: HomeScreen(
              fileService: fileService,
              enablePlatformChecks: false,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(BrandMark), findsOneWidget);
        expect(find.text('DocScanner'), findsOneWidget);
        expect(find.textContaining('Diproses di perangkat'), findsOneWidget);
        expect(find.text('Scan Baru'), findsOneWidget);
        expect(find.text('Import Foto'), findsOneWidget);
        expect(find.text('Mulai Scan'), findsOneWidget);
        expect(find.text('Beranda'), findsOneWidget);
        expect(find.text('Alat & File'), findsOneWidget);
        _assertZeroEmojisInTree(tester);

        // Seed 2 documents (one KTP with OCR text, one Nota) and verify live search + category pills
        await tester.runAsync(() async {
          final dummyImg = File(p.join(dir.path, 'sample.jpg'))
            ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
          await fileService.saveDocuments([
            ScanDocument(
              id: 'doc_ktp_1',
              name: 'KTP Budi Santoso',
              folderPath: dir.path,
              category: DocumentCategories.idCard,
              smartTag: 'Identitas',
              pages: [
                ScanPage(
                  id: 'p1',
                  imagePath: dummyImg.path,
                  cachedOcr: const OcrResult(
                    fullText: 'PROVINSI JAWA BARAT NIK 3273010101990001',
                    lines: [],
                    imageWidth: 800,
                    imageHeight: 500,
                  ),
                ),
              ],
            ),
            ScanDocument(
              id: 'doc_nota_2',
              name: 'Nota Pembelian Alat',
              folderPath: dir.path,
              category: DocumentCategories.receipt,
              pages: [
                ScanPage(id: 'p2', imagePath: dummyImg.path),
                ScanPage(id: 'p3', imagePath: dummyImg.path),
              ],
            ),
          ]);
        });

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('populated_home'),
            theme: AppTheme.lightTheme,
            home: HomeScreen(
              key: const ValueKey('home_populated'),
              fileService: fileService,
              enablePlatformChecks: false,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('KTP Budi Santoso'), findsOneWidget);
        expect(find.text('Nota Pembelian Alat'), findsOneWidget);
        expect(find.text('Identitas'), findsOneWidget);
        _assertZeroEmojisInTree(tester);

        // Search by OCR text ("3273010101990001") -> filters down to KTP Budi Santoso
        await tester.enterText(find.byType(TextField), '3273010101990001');
        await tester.pump();

        expect(find.text('KTP Budi Santoso'), findsOneWidget);
        expect(find.text('Nota Pembelian Alat'), findsNothing);
      },
    );

    testWidgets(
      'EditorScreen renders Dark Studio top bar, 5 filter tiles, 6 dock tools, and zero emojis',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 932));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('docscanner_ed_'),
        );
        final dir = tempDir!;
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await dir.exists()) {
              await dir.delete(recursive: true);
            }
          });
        });

        final paths = await tester.runAsync(() async {
          final raw1 = File(p.join(dir.path, 's1.jpg'))
            ..writeAsBytesSync([1, 2, 3]);
          final raw2 = File(p.join(dir.path, 's2.jpg'))
            ..writeAsBytesSync([4, 5, 6]);
          return [raw1.path, raw2.path];
        });

        final ctrl = EditorController.fromImagePaths(
          paths!,
          autoRenderPreviews: false,
        );
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: EditorScreen(controllerOverride: ctrl),
          ),
        );
        await tester.pump();

        expect(find.text('Hal 1 dari 2'), findsOneWidget);
        expect(find.text('Simpan'), findsOneWidget);
        expect(find.text('Terapkan ke semua'), findsOneWidget);
        expect(find.text('Asli'), findsOneWidget);
        expect(find.text('B&W Pro'), findsOneWidget);
        expect(find.text('Magic Color'), findsOneWidget);
        expect(find.text('Hapus Bayangan'), findsOneWidget);
        expect(find.text('Abu-abu'), findsOneWidget);

        expect(find.text('Potong'), findsOneWidget);
        expect(find.text('Putar'), findsOneWidget);
        expect(find.text('TTD'), findsOneWidget);
        expect(find.text('OCR Teks'), findsOneWidget);
        expect(find.text('Hapus'), findsOneWidget);

        _assertZeroEmojisInTree(tester);
      },
    );

    testWidgets('a page held in the filmstrip is felt at every place', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final ctrl = EditorController.fromImagePaths([
        'none/1.jpg',
        'none/2.jpg',
        'none/3.jpg',
      ], autoRenderPreviews: false);
      addTearDown(ctrl.dispose);
      final moved = ctrl.pages.first.id;
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controllerOverride: ctrl)),
      );
      await tester.pump();

      final felt = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final finger = await tester.startGesture(
        tester.getCenter(find.byKey(ValueKey('filmstrip_$moved'))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 12; i++) {
        await finger.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await finger.up();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(ctrl.pages.last.id, moved);
      expect(felt, [
        'HapticFeedbackType.mediumImpact',
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
      ]);
    });

    testWidgets(
      'ExportSheet shows Saran without a sparkle icon, suggests OCR filename, and disables OCR on JPG',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 932));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final page = ScanPage(
          id: 'p_exp',
          imagePath: 'dummy_nonexistent.jpg',
          cachedOcr: const OcrResult(
            fullText: 'Kontrak Kerja Sama Tahunan',
            lines: [
              OcrLine(
                text: 'Kontrak Kerja Sama Tahunan',
                left: 10,
                top: 10,
                width: 300,
                height: 30,
              ),
            ],
            imageWidth: 600,
            imageHeight: 800,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: ExportSheet(pages: [page], initialTitle: 'Scan_Awal'),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Ekspor Dokumen'), findsOneWidget);
        expect(find.text('Saran'), findsOneWidget);
        expect(find.byIcon(LucideIcons.sparkles), findsNothing);
        expect(find.text('Ringan'), findsOneWidget);
        expect(find.text('Seimbang'), findsOneWidget);
        expect(find.text('HD'), findsOneWidget);
        expect(find.text('Bagikan'), findsOneWidget);
        expect(find.text('Simpan ke Perangkat'), findsOneWidget);
        _assertZeroEmojisInTree(tester);

        // Tap "Saran" -> generates smart sanitized title from cachedOcr first line
        await tester.tap(find.text('Saran'));
        await tester.pump();
        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(
          textField.controller!.text,
          startsWith('Kontrak_Kerja_Sama_Tahunan_'),
        );

        // Switch format to "Gambar JPG" -> suffix changes to .jpg and shows Foto folder
        await tester.tap(find.text('Gambar JPG'));
        await tester.pump();
        expect(find.text('.jpg'), findsOneWidget);
        expect(find.textContaining('Download/DocScanner/Foto'), findsOneWidget);
        _assertZeroEmojisInTree(tester);
      },
    );

    testWidgets(
      'CropScreen allows dragging corner nodes immediately on first entry without pressing bottom buttons',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 932));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('docscanner_crop_'),
        );
        final dir = tempDir!;
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await dir.exists()) {
              await dir.delete(recursive: true);
            }
          });
        });

        final imgPath = await tester.runAsync(() async {
          final f = File(p.join(dir.path, 'crop_sample.jpg'))
            ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
          return f.path;
        });

        CropScreenResult? appliedResult;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      appliedResult = await Navigator.push<CropScreenResult>(
                        ctx,
                        MaterialPageRoute(
                          builder: (_) => CropScreen(imagePath: imgPath!),
                        ),
                      );
                    },
                    child: const Text('Open Crop'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Crop'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Verify Light Mode consistency on CropScreen
        final cropScaffold = tester.widget<Scaffold>(
          find.byType(Scaffold).last,
        );
        expect(cropScaffold.backgroundColor, AppPalette.light.canvas);

        // Drag top-left corner (for 3:4 image centered inside 430x932 CropScreen, TL is near (46, 215))
        await tester.dragFrom(const Offset(50, 215), const Offset(70, 80));
        await tester.pump();

        // Tap Terapkan -> confirm updated corner was stored (not default 0.04, 0.04)
        await tester.tap(find.text('Terapkan'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(appliedResult, isNotNull);
        expect(appliedResult!.cropQuad[0].x, greaterThan(0.08));
        expect(appliedResult!.cropQuad[0].y, greaterThan(0.08));
      },
    );

    testWidgets(
      'EditorScreen and SignatureScreen match Light and Dark themes consistently',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 932));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final ctrl = EditorController.fromImagePaths([
          'sample_light_dark.jpg',
        ], autoRenderPreviews: false);
        addTearDown(ctrl.dispose);

        // 1. Light Theme -> EditorScreen uses Light Canvas (#F6F4EF)
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: EditorScreen(controllerOverride: ctrl),
          ),
        );
        await tester.pump();
        final lightScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(lightScaffold.backgroundColor, AppPalette.light.canvas);

        // 2. Dark Theme -> EditorScreen uses Dark Canvas (#12110F)
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('dark_editor'),
            theme: AppTheme.darkTheme,
            home: EditorScreen(controllerOverride: ctrl),
          ),
        );
        await tester.pump();
        final darkScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(darkScaffold.backgroundColor, AppPalette.dark.canvas);

        // 3. Dark Theme SignatureScreen renders visible buttons & title
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('dark_sig'),
            theme: AppTheme.darkTheme,
            home: const SignatureScreen(),
          ),
        );
        await tester.pump();
        expect(find.text('Buat Tanda Tangan'), findsOneWidget);
        expect(find.text('Ulangi'), findsOneWidget);
        expect(find.text('Simpan Tanda Tangan'), findsOneWidget);
        _assertZeroEmojisInTree(tester);
      },
    );
  });

  group('Phase 5: Append / Merge Pages into Existing Document Groups', () {
    test(
      'FileService.appendPagesToDocument merges pages preserving recipes and deletes merged source doc',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'docscanner_merge_grp_',
        );
        try {
          final fileService = FileService(baseDirOverride: () async => tempDir);
          final img1 = File(p.join(tempDir.path, 'raw1.jpg'))
            ..writeAsBytesSync([1, 2, 3]);
          final img2 = File(p.join(tempDir.path, 'raw2.jpg'))
            ..writeAsBytesSync([4, 5, 6]);

          final groupA = ScanDocument(
            id: 'doc_group_a',
            name: 'Kelompok Tugas',
            folderPath: tempDir.path,
            pages: [ScanPage(id: 'pa1', imagePath: img1.path)],
          );
          final standaloneB = ScanDocument(
            id: 'doc_single_b',
            name: 'Foto Tambahan',
            folderPath: tempDir.path,
            pages: [
              ScanPage(
                id: 'pb1',
                imagePath: img2.path,
                recipe: PageEditRecipeExt.defaultsForSource(
                  img2.path,
                  filter: DocumentFilter.bwPro,
                ).copyWith(rotationQuarters: 1),
              ),
            ],
          );

          await fileService.saveDocuments([groupA, standaloneB]);

          final merged = await fileService.appendPagesToDocument(
            targetDocumentId: 'doc_group_a',
            sourcePages: standaloneB.pages,
            removeSourceDocumentId: 'doc_single_b',
          );

          expect(merged.pageCount, 2);
          expect(merged.pages[1].recipe.filter, DocumentFilter.bwPro);
          expect(merged.pages[1].recipe.rotationQuarters, 1);

          final remaining = await fileService.loadDocuments();
          expect(remaining.length, 1);
          expect(remaining.first.id, 'doc_group_a');
          expect(remaining.first.pageCount, 2);
        } finally {
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'ScanDocument multi-tag & isLocked serialization and legacy smartTag migration',
      () {
        final legacyJson = <String, dynamic>{
          'id': 'doc_legacy_tag',
          'name': 'Tagihan_Listrik',
          'folderPath': 'dummy_folder',
          'createdAt': '2026-12-01T10:00:00.000Z',
          'category': DocumentCategories.receipt,
          'smartTag': 'PLN',
          'pages': <dynamic>[],
        };

        final migrated = ScanDocument.fromJson(legacyJson);
        expect(migrated.tags, <String>['PLN']);
        expect(migrated.smartTag, 'PLN');
        expect(migrated.isLocked, isFalse);

        migrated.addTag('Prioritas');
        migrated.addTag('pln'); // case-insensitive duplicate ignored
        expect(migrated.tags, <String>['PLN', 'Prioritas']);
        expect(migrated.hasTag('prioritas'), isTrue);

        migrated.removeTag('PLN');
        expect(migrated.tags, <String>['Prioritas']);
        migrated.isLocked = true;

        final roundTrip = ScanDocument.fromJson(migrated.toJson());
        expect(roundTrip.tags, <String>['Prioritas']);
        expect(roundTrip.isLocked, isTrue);

        final collected = FileService().collectAllTags(<ScanDocument>[
          migrated,
          ScanDocument(
            id: 'doc_other',
            name: 'Lain',
            folderPath: 'dummy_folder',
            createdAt: DateTime(2026, 12, 2),
            tags: <String>['Pajak', 'prioritas'],
          ),
        ]);
        expect(collected, containsAll(<String>['Pajak', 'Prioritas']));
        expect(collected.length, 2);
      },
    );

    test(
      'FileService.extractPageToNewDocument and EditorController.extractCurrentPageToNewGroup split page cleanly',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'docscanner_extract_test_',
        );
        try {
          final img1 = File('${tempDir.path}${Platform.pathSeparator}p1.jpg');
          final img2 = File('${tempDir.path}${Platform.pathSeparator}p2.jpg');
          await img1.writeAsBytes(const <int>[1, 2, 3]);
          await img2.writeAsBytes(const <int>[4, 5, 6]);

          final fileService = FileService(baseDirOverride: () async => tempDir);
          final page1 = ScanPage(id: 'page_1', imagePath: img1.path);
          final page2 = ScanPage(id: 'page_2', imagePath: img2.path);
          final groupDoc = ScanDocument(
            id: 'doc_group_split',
            name: 'Bundel_Awal',
            folderPath: tempDir.path,
            createdAt: DateTime(2026, 12, 10),
            category: DocumentCategories.document,
            tags: <String>['Penting'],
            pages: <ScanPage>[page1, page2],
          );
          await fileService.saveDocuments(<ScanDocument>[groupDoc]);

          final controller = EditorController.fromDocument(
            groupDoc,
            fileService: fileService,
            autoRenderPreviews: false,
          );
          controller.selectPage(1);
          final extracted = await controller.extractCurrentPageToNewGroup(
            'Halaman_Terpisah',
          );

          expect(extracted, isNotNull);
          expect(extracted!.name, 'Halaman_Terpisah');
          expect(extracted.pageCount, 1);
          expect(
            File(extracted.pages.first.imagePath).readAsBytesSync(),
            const <int>[4, 5, 6],
          );
          expect(controller.pages.length, 1);
          expect(
            File(controller.pages.first.imagePath).readAsBytesSync(),
            const <int>[1, 2, 3],
          );

          final loaded = await fileService.loadDocuments();
          expect(loaded.length, 2);
          final persistedOriginal = loaded.firstWhere(
            (d) => d.id == 'doc_group_split',
          );
          final persistedExtracted = loaded.firstWhere(
            (d) => d.id == extracted.id,
          );
          expect(persistedOriginal.pageCount, 1);
          expect(persistedExtracted.pageCount, 1);

          controller.dispose();
        } finally {
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'OcrResult.withUpdatedBlockText updates block and recomputes fullText',
      () {
        const initial = OcrResult(
          fullText: 'Blok Satu\n\nBlok Dua',
          lines: <OcrLine>[],
          imageWidth: 1000,
          imageHeight: 1400,
          blocks: <OcrBlock>[
            OcrBlock(
              text: 'Blok Satu',
              left: 0,
              top: 0,
              width: 100,
              height: 20,
            ),
            OcrBlock(
              text: 'Blok Dua',
              left: 0,
              top: 30,
              width: 100,
              height: 20,
            ),
          ],
        );

        final updated = initial.withUpdatedBlockText(0, 'Blok Satu Revisi');
        expect(updated.blocks[0].text, 'Blok Satu Revisi');
        expect(updated.blocks[1].text, 'Blok Dua');
        expect(updated.fullText, 'Blok Satu Revisi\n\nBlok Dua');
        expect(updated.wordCount, 5);
      },
    );

    testWidgets(
      'IdCardModeScreen renders in Light & Dark themes without overflow or emojis',
      (WidgetTester tester) async {
        for (final brightness in <Brightness>[
          Brightness.light,
          Brightness.dark,
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.light
                  ? AppTheme.lightTheme
                  : AppTheme.darkTheme,
              home: const IdCardModeScreen(),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Mode KTP 2 Sisi (A4)'), findsOneWidget);
          expect(find.text('Sisi Depan (Wajib)'), findsOneWidget);
          expect(find.text('Sisi Belakang (Opsional)'), findsOneWidget);
          expect(find.text('Watermark Verifikasi Keamanan'), findsOneWidget);
          _assertZeroEmojisInTree(tester);
        }
      },
    );
  });
}
