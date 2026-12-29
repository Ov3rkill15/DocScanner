import 'dart:async';
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/groups/people_export.dart';
import 'package:coba_aplikasi_flutter/features/groups/people_export_screen.dart';
import 'package:coba_aplikasi_flutter/models/compression_level.dart';
import 'package:coba_aplikasi_flutter/models/doc_group.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/pdf_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/api/pdf_api.dart' as rust;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Writes the title instead of a real PDF. Someone called "Rusak" cannot be made, and the PDF of
/// "Tebal" is larger than any size.
class _Pdf extends PdfService {
  Completer<void>? gate;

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
    await gate?.future;
    if (title == 'Rusak') throw Exception('foto hilang');
    File(outputPath!)
      ..createSync(recursive: true)
      ..writeAsStringSync(title);
    return rust.PdfBuildResult(
      outputPath: outputPath,
      finalBytes: BigInt.from(title == 'Tebal' ? 9000000 : 1),
      pageCount: pages.length,
      elapsedMs: BigInt.zero,
    );
  }
}

class _Channel extends NativeScannerChannel {
  String? folder;
  Map<String, String> saved = {};

  @override
  Future<String?> saveFolderToDownloads({
    required String sourceDir,
    required String folder,
  }) async {
    this.folder = folder;
    saved = {
      for (final file in Directory(
        sourceDir,
      ).listSync(recursive: true).whereType<File>())
        p.relative(file.path, from: sourceDir): file.readAsStringSync(),
    };
    return 'Download/DocScanner/PDF/$folder';
  }
}

void main() {
  late Directory dir;
  late _Pdf pdf;
  late _Channel channel;
  late PeopleExport export;

  final asdos = DocGroup(id: 'asdos', name: 'Asdos');
  final kelas = DocGroup(id: 'kelas', name: 'Kelas A', parentId: 'asdos');
  final first = DocGroup(id: 'd1', name: 'Dokumen 1', parentId: 'kelas');
  final second = DocGroup(id: 'd2', name: 'Dokumen 2', parentId: 'kelas');

  var minute = 0;
  ScanDocument scan(String name, DocGroup group) => ScanDocument(
    id: 'doc${minute++}',
    name: name,
    folderPath: dir.path,
    groupId: group.id,
    createdAt: DateTime(2026, 1, 1, 8, minute),
    pages: [ScanPage(id: 'page$minute', imagePath: 'none.jpg')],
  );

  GroupTree tree(List<ScanDocument> documents) =>
      GroupTree([asdos, kelas, first, second], documents);

  List<String> labels(PdfFolder folder) => [
    for (final person in folder.people) person.label,
  ];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('people_export_test');
    pdf = _Pdf();
    channel = _Channel();
    export = PeopleExport(pdf: pdf, channel: channel, tempDir: () async => dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('people are numbered in the order they were scanned', () {
    final documents = [
      for (final name in ['Alwan', 'Dodo', 'Keju', 'Sosis']) scan(name, first),
    ];
    final folders = pdfFolders(tree(documents.reversed.toList()), first.id);
    expect(labels(folders.single), [
      '1. Alwan',
      '2. Dodo',
      '3. Keju',
      '4. Sosis',
    ]);
  });

  test('from ten people on the numbers have equally many digits', () {
    final folders = pdfFolders(
      tree([for (var i = 1; i <= 10; i++) scan('Orang $i', first)]),
      first.id,
    );
    expect(labels(folders.single).first, '01. Orang 1');
    expect(labels(folders.single).last, '10. Orang 10');
  });

  test('every group inside gets a folder of its own that starts at 1', () {
    final twin = DocGroup(id: 'd3', name: 'dokumen 1', parentId: 'kelas');
    final folders = pdfFolders(
      GroupTree(
        [asdos, kelas, first, second, twin],
        [scan('Alwan', first), scan('Dodo', second), scan('Keju', twin)],
      ),
      asdos.id,
    );
    expect(
      [for (final folder in folders) folder.folder],
      ['Kelas A/Dokumen 1', 'Kelas A/Dokumen 2', 'Kelas A/dokumen 1 (2)'],
    );
    expect(folders.expand(labels), ['1. Alwan', '1. Dodo', '1. Keju']);
  });

  test('names that no file can have are made safe', () {
    expect(safeName(' Ayu / Budi: "A" '), 'Ayu _ Budi_ _A_');
    expect(safeName('../..'), '_');
    expect(safeName(' . '), 'Tanpa nama');
    expect(safeName('é' * 90).length, lessThanOrEqualTo(60));
  });

  test(
    'someone who fails keeps the number and does not stop the others',
    () async {
      final isDone = await export.make(
        pdfFolders(
          tree([
            scan('Alwan', first),
            scan('Rusak', first),
            scan('Keju', first),
          ]),
          first.id,
        ),
        size: CompressionLevel.medium,
        isSearchable: false,
        onProgress: (_) {},
      );
      expect(isDone, isTrue);
      expect(export.failed, ['2. Rusak']);
      await export.save([asdos, kelas, first]);
      expect(channel.folder, 'Asdos/Kelas A/Dokumen 1');
      expect(channel.saved, {'1. Alwan.pdf': 'Alwan', '3. Keju.pdf': 'Keju'});
    },
  );

  group('screen', () {
    Future<void> open(WidgetTester tester, List<ScanDocument> documents) async {
      tester.view.physicalSize = const Size(411, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = FileService(baseDirOverride: () async => dir);
      await tester.runAsync(() async {
        await files.saveGroups([asdos, kelas, first, second]);
        await files.saveDocuments(documents);
        await tester.pumpWidget(
          MaterialApp(
            home: PeopleExportScreen(
              groupId: kelas.id,
              fileService: files,
              channel: channel,
              onOpen: (_) async {},
              export: export,
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
    }

    /// Files are read and written outside the clock of the test, a few steps after each other.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    }

    testWidgets('one tap saves everyone and says where', (tester) async {
      await open(tester, [scan('Alwan', first), scan('Dodo', second)]);
      expect(find.text('1. Alwan.pdf'), findsOneWidget);
      await tester.tap(find.text('Simpan 2 PDF'));
      await settle(tester);
      expect(channel.saved.keys, {
        'Dokumen 1/1. Alwan.pdf',
        'Dokumen 2/1. Dodo.pdf',
      });
      expect(
        find.text('2 PDF disimpan di Download/DocScanner/PDF/Asdos/Kelas A'),
        findsOneWidget,
      );
    });

    testWidgets('a PDF above the chosen size is named', (tester) async {
      await open(tester, [scan('Alwan', first), scan('Tebal', first)]);
      await tester.tap(find.text('Simpan 2 PDF'));
      await settle(tester);
      expect(
        find.textContaining('supaya tulisannya tetap terbaca: '),
        findsOneWidget,
      );
      expect(find.textContaining('2. Tebal.'), findsWidgets);
    });

    testWidgets('cancelling saves nothing', (tester) async {
      await open(tester, [scan('Alwan', first), scan('Dodo', first)]);
      pdf.gate = Completer();
      await tester.tap(find.text('Simpan 2 PDF'));
      await settle(tester);
      expect(find.text('Membuat PDF 1 dari 2'), findsOneWidget);
      await tester.tap(find.text('Batal'));
      pdf.gate!.complete();
      await settle(tester);
      expect(channel.folder, isNull);
      expect(find.text('Simpan 2 PDF'), findsOneWidget);
    });
  });
}
