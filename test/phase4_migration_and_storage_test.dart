import 'dart:io';
import 'package:coba_aplikasi_flutter/models/app_settings.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/ocr_service.dart';
import 'package:coba_aplikasi_flutter/services/settings_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/stores.dart';

void main() {
  group('Phase 4: Deterministic v1 -> v2 JSON Migration', () {
    test(
      'v1 ScanDocument & ScanPage deserialize cleanly into v2 PageEditRecipe',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'docscanner_mig_',
        );
        try {
          final origFile = File(p.join(tempDir.path, 'orig_1.jpg'))
            ..writeAsBytesSync([1, 2, 3]);
          final processedOnDisk = File(p.join(tempDir.path, 'orig_1_magic.jpg'))
            ..writeAsBytesSync([4, 5, 6]);

          final v1Json = <String, dynamic>{
            'id': 'doc_v1_001',
            'name': 'KTP Lama v1',
            'folderPath': tempDir.path,
            'createdAt': '2026-08-01T10:00:00.000',
            'updatedAt': '2026-08-01T10:05:00.000',
            'pdfPath': null,
            'thumbnailPath': null,
            'pages': [
              {
                'id': 'p1',
                'imagePath': origFile.path,
                'processedImagePath': processedOnDisk.path,
                'filterApplied': 'Magic',
                'rotation': 180,
                'orderIndex': 0,
                'capturedAt': '2026-08-01T10:00:00.000',
              },
              {
                'id': 'p2',
                'imagePath': origFile.path,
                'processedImagePath': p.join(tempDir.path, 'missing_bw.jpg'),
                'filterApplied': 'B&W',
                'rotation': 270,
                'orderIndex': 1,
                'capturedAt': '2026-08-01T10:01:00.000',
              },
            ],
          };

          final doc = ScanDocument.fromJson(v1Json);
          expect(doc.schemaVersion, 2);
          expect(doc.category, 'Dokumen');
          expect(doc.smartTag, isNull);
          expect(doc.hasOcr, isFalse);
          expect(doc.hasSignature, isFalse);
          expect(doc.pages.length, 2);

          // Page 1: legacy processedImagePath exists on disk -> preserved as sourcePath
          final p1 = doc.pages[0];
          expect(p1.imagePath, origFile.path);
          expect(p1.recipe.sourcePath, processedOnDisk.path);
          expect(p1.recipe.filter, DocumentFilter.magicColor);
          expect(p1.recipe.rotationQuarters, 2);

          // Page 2: missing legacy processedImagePath falls back safely to imagePath
          final p2 = doc.pages[1];
          expect(p2.recipe.sourcePath, origFile.path);
          expect(p2.recipe.filter, DocumentFilter.bwPro);
          expect(p2.recipe.rotationQuarters, 3);
        } finally {
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'v1 AppSettings maps CompressionLevel and custom size targets to defaultTargetMb',
      () {
        final sSmall = AppSettings.fromJson({'compressionLevel': 'small'});
        expect(sSmall.defaultTargetMb, closeTo(0.8, 0.001));

        final sLarge = AppSettings.fromJson({'compressionLevel': 'large'});
        expect(sLarge.defaultTargetMb, closeTo(6.0, 0.001));

        final sCustom = AppSettings.fromJson({
          'compressionLevel': 'small',
          'useCustomSizeTarget': true,
          'targetSizeMb': 3.4,
          'showPageNumbers': true,
          'watermarkText': 'ARSIP',
        });
        expect(sCustom.defaultTargetMb, closeTo(3.4, 0.001));
        expect(sCustom.showPageNumbers, isTrue);
        expect(sCustom.watermarkText, 'ARSIP');
      },
    );
  });

  forEachStore(() {
    group('Phase 4: FileService Security, Atomic Writes & Full-Text Search', () {
      test('rejects path-traversal identifiers in FileService', () async {
        final tempDir = await Directory.systemTemp.createTemp('docscanner_fs_');
        try {
          final fs = FileService(baseDirOverride: () async => tempDir);
          expect(() => FileService.validateSafeId(''), throwsArgumentError);
          expect(
            () => FileService.validateSafeId('../escape'),
            throwsArgumentError,
          );
          expect(
            () => FileService.validateSafeId('sub/dir'),
            throwsArgumentError,
          );
          expect(
            () => FileService.validateSafeId(r'sub\dir'),
            throwsArgumentError,
          );
          await expectLater(
            fs.createDocumentFolder('../outside'),
            throwsArgumentError,
          );
        } finally {
          await tempDir.delete(recursive: true);
        }
      });

      test(
        'atomically persists documents and settings.json and searches OCR text',
        () async {
          final tempDir = await Directory.systemTemp.createTemp(
            'docscanner_atomic_',
          );
          try {
            final fs = FileService(baseDirOverride: () async => tempDir);
            final ss = SettingsService(baseDirOverride: () async => tempDir);

            final docFolder = await fs.createDocumentFolder('doc_2026_abc');
            final doc = ScanDocument(
              id: 'doc_2026_abc',
              name: 'Kontrak Sewa Apartemen',
              folderPath: docFolder,
              smartTag: 'Legal',
              pages: [
                ScanPage(
                  id: 'page_1',
                  imagePath: p.join(docFolder, 'orig_page_1.jpg'),
                  cachedOcr: const OcrResult(
                    fullText: 'PERJANJIAN SEWA MENYEWA PASAL DELAPAN',
                    lines: [],
                    imageWidth: 1200,
                    imageHeight: 1600,
                  ),
                ),
              ],
            );

            await fs.saveDocuments([doc]);
            expect(
              File(p.join(tempDir.path, 'documents.json.tmp')).existsSync(),
              isFalse,
            );

            final reloaded = await fs.loadDocuments();
            expect(reloaded.length, 1);
            expect(reloaded.first.hasOcr, isTrue);
            expect(reloaded.first.smartTag, 'Legal');

            // Search matches both title and embedded cachedOcr text
            expect(fs.searchDocuments(reloaded, 'apartemen').length, 1);
            expect(fs.searchDocuments(reloaded, 'pasal delapan').length, 1);
            expect(fs.searchDocuments(reloaded, 'tidak ada').isEmpty, isTrue);

            await ss.saveSettings(
              const AppSettings(
                defaultTargetMb: 1.5,
                defaultFilter: DocumentFilter.bwPro,
                themePreference: 'dark',
              ),
            );
            expect(
              File(p.join(tempDir.path, 'settings.json.tmp')).existsSync(),
              isFalse,
            );
            final loadedSettings = await ss.loadSettings();
            expect(loadedSettings.defaultTargetMb, closeTo(1.5, 0.001));
            expect(loadedSettings.defaultFilter, DocumentFilter.bwPro);
            expect(loadedSettings.themePreference, 'dark');
          } finally {
            await tempDir.delete(recursive: true);
          }
        },
      );
    });
  });

  group('Damaged documents.json never erases the library', () {
    setUpAll(useJsonStore);
    tearDownAll(useRustStore);
    late Directory dir;
    late FileService fs;
    File meta() => File(p.join(dir.path, 'documents.json'));
    ScanDocument doc(String id) =>
        ScanDocument(id: id, name: id, folderPath: dir.path);
    List<File> damaged() => dir
        .listSync()
        .whereType<File>()
        .where((f) => p.basename(f.path).startsWith('documents.damaged-'))
        .toList();

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('docscanner_damaged_');
      fs = FileService(baseDirOverride: () async => dir);
      FileService.takeRecoveryNotice();
    });
    tearDown(() => dir.delete(recursive: true));

    test(
      'restores the backup and keeps the damaged file through the next save',
      () async {
        await fs.saveDocuments([doc('a')]);
        await fs.saveDocuments([doc('a'), doc('b')]);
        meta().writeAsStringSync('[{"id":"a"');

        final loaded = await fs.loadDocuments();
        expect(loaded.map((d) => d.id), ['a']);
        expect(FileService.takeRecoveryNotice(), isNotNull);
        expect(FileService.takeRecoveryNotice(), isNull);

        await fs.saveDocuments([doc('c'), ...loaded]);
        expect((await fs.loadDocuments()).map((d) => d.id), ['c', 'a']);
        expect(damaged().single.readAsStringSync(), '[{"id":"a"');
      },
    );

    test('without a backup the damaged content is still kept', () async {
      meta().writeAsStringSync('');
      expect(await fs.loadDocuments(), isEmpty);
      await fs.saveDocuments([doc('new')]);
      expect(damaged(), hasLength(1));
    });

    test('one bad entry does not hide the others', () async {
      await fs.saveDocuments([doc('a'), doc('b')]);
      final text = meta().readAsStringSync();
      meta().writeAsStringSync('[42,${text.substring(1)}');

      expect((await fs.loadDocuments()).map((d) => d.id), ['a', 'b']);
      expect((await fs.loadDocuments()).map((d) => d.id), ['a', 'b']);
      expect(damaged(), hasLength(1));
      expect(meta().existsSync(), isTrue);
    });

    test('a first run has an empty library and no notice', () async {
      expect(await fs.loadDocuments(), isEmpty);
      expect(FileService.takeRecoveryNotice(), isNull);
    });
  });
}
