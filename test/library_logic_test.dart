// Filtering, sorting, merging and importing without a screen.
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/home/library_filter.dart';
import 'package:coba_aplikasi_flutter/features/home/library_operations.dart';
import 'package:coba_aplikasi_flutter/models/doc_group.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/pdf_service.dart';
import 'package:coba_aplikasi_flutter/services/rust_imaging_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/screen_harness.dart';

void main() {
  useTemporaryLibrary();
  final files = FileService();
  final library = LibraryOperations(
    files: files,
    channel: NativeScannerChannel(),
    pdfs: PdfService(),
    imaging: RustImagingService(),
  );

  test('the filter looks inside groups only when it narrows', () async {
    final group = await files.createGroup('Kelas');
    await files.saveDocuments([
      await makeDocument(files, 'Budi', groupId: group.id, tags: ['Pajak']),
      await makeDocument(files, 'Surat'),
    ]);
    final all = await files.loadDocuments();
    final groups = GroupTree(await files.loadGroups(), all);
    final filter = LibraryFilter();
    List<String> names() => [
      for (final document in filter.visibleOf(all, groups)) document.name,
    ];

    expect(filter.isActive, isFalse);
    expect(names(), ['Surat']);
    filter.query = '  ';
    expect(filter.isActive, isFalse);
    filter.tag = 'pajak';
    expect(names(), ['Budi']);
    filter
      ..reset()
      ..category = DocumentCategories.document
      ..sortBy = DocumentSortBy.name;
    expect(names(), ['Budi', 'Surat']);
    filter.reset();
    expect(filter.isActive, isFalse);
    expect(filter.sortBy, DocumentSortBy.name);
  });

  test('a document with a PDF counts as one, whatever its category', () async {
    final document = await makeDocument(
      files,
      'Nota',
      category: DocumentCategories.receipt,
    );
    bool isPdf() =>
        LibraryFilter.isInCategory(document, DocumentCategories.pdf);
    expect(isPdf(), isFalse);
    document.pdfPath = '/nota.pdf';
    expect(isPdf(), isTrue);
    expect(
      LibraryFilter.isInCategory(document, DocumentCategories.receipt),
      isTrue,
    );
  });

  test('merging leaves out the target itself', () async {
    final a = await makeDocument(files, 'A');
    final b = await makeDocument(files, 'B', pages: 2);
    await files.saveDocuments([a, b]);
    // Thumbnails cannot be made without Rust, which is no reason to fail.
    final merged = await library.mergeInto(a, [a, b]);
    expect(merged.pageCount, 3);
    expect([for (final doc in await files.loadDocuments()) doc.name], ['A']);
  });

  test('a PDF that cannot be read does not hold up the others', () async {
    final pdf = File('${libraryFolder.path}/surat.pdf')..writeAsStringSync('x');
    final gone = '${libraryFolder.path}/hilang.pdf';
    expect(await library.importPdfs([gone, pdf.path]), 1);
    expect(await files.listSavedPdfs(), hasLength(1));
  });
}
