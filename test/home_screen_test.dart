// What the home screen shows and does, seen from outside: sorting, filters, search, tags, picking
// several documents, the dock and the menus.
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/home/home_screen.dart';
import 'package:coba_aplikasi_flutter/features/pdf_gallery/pdf_gallery_screen.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'support/screen_harness.dart';

class _Fingerprint extends NativeScannerChannel {
  @override
  Future<bool> authenticateBiometric({
    String title = '',
    String subtitle = '',
  }) async => true;
}

/// Another app shared these files with this one.
class _Shared extends NativeScannerChannel {
  final List<String> pdfs;
  final Object? error;

  _Shared(this.pdfs, {this.error});

  @override
  Future<bool> consumeQuickScanFlag() async => false;

  @override
  Future<List<String>> getSharedImages() async =>
      error == null ? const [] : throw error!;

  @override
  Future<List<String>> getSharedPdfs() async => pdfs;
}

void main() {
  useTemporaryLibrary();
  final files = FileService();

  Future<void> open(WidgetTester tester) => tester.show(
    HomeScreen(
      fileService: files,
      scannerChannel: _Fingerprint(),
      enablePlatformChecks: false,
    ),
  );

  Future<List<ScanDocument>> saved(WidgetTester tester) async =>
      (await tester.runAsync(files.loadDocuments))!;

  Future<void> threeDocuments(WidgetTester tester) => tester.runAsync(
    () async => files.saveDocuments([
      await makeDocument(
        files,
        'Beta',
        bytes: 5000,
        category: DocumentCategories.receipt,
        tags: ['Pajak'],
        updatedAt: DateTime(2026, 3),
      ),
      await makeDocument(
        files,
        'alfa',
        bytes: 9000,
        tags: ['Pajak', 'Kuliah'],
        updatedAt: DateTime(2026, 2),
      ),
      await makeDocument(
        files,
        'Cakra',
        bytes: 1000,
        category: DocumentCategories.idCard,
        updatedAt: DateTime(2026, 1),
      ),
    ]),
  );

  List<String> inOrder(WidgetTester tester) =>
      ['Beta', 'alfa', 'Cakra']
        ..sort((a, b) => tester.topOf(a).compareTo(tester.topOf(b)));

  testWidgets('the sort menu orders by date, name and size', (tester) async {
    await threeDocuments(tester);
    await open(tester);
    await tester.tapOn(find.byTooltip('Tampilan Daftar'));
    expect(find.byTooltip('Tampilan Grid'), findsOne);
    expect(inOrder(tester), ['Beta', 'alfa', 'Cakra']);

    await tester.tapOn(find.text('Tanggal'));
    await tester.tapOn(find.text('Nama'));
    expect(inOrder(tester), ['alfa', 'Beta', 'Cakra']);

    await tester.tapOn(find.text('Nama'));
    expect(find.byIcon(LucideIcons.check), findsOne);
    await tester.tapOn(find.text('Ukuran'));
    expect(inOrder(tester), ['alfa', 'Beta', 'Cakra']);
    expect(find.text('Ukuran'), findsOne);
  });

  testWidgets('category pills count and filter', (tester) async {
    await threeDocuments(tester);
    await open(tester);
    for (final label in [
      'Semua 3',
      'Dokumen 1',
      'PDF 0',
      'KTP & ID 1',
      'Nota 1',
    ]) {
      expect(find.bySemanticsLabel(RegExp('^$label')), findsOne);
    }
    await tester.tapOn(find.bySemanticsLabel(RegExp('^Nota 1')));
    expect(find.text('Beta'), findsOne);
    expect(find.text('alfa'), findsNothing);
    expect(find.text('Grup'), findsNothing);

    await tester.tapOn(find.bySemanticsLabel(RegExp('^PDF 0')));
    expect(find.text('Tidak ada dokumen yang cocok'), findsOne);
    await tester.tapOn(find.text('Reset Filter'));
    expect(find.text('alfa'), findsOne);
    expect(find.text('Grup'), findsOne);
  });

  testWidgets('search also looks inside groups', (tester) async {
    await tester.runAsync(() async {
      final group = await files.createGroup('Kelas A');
      await files.saveDocuments([
        await makeDocument(files, 'Budi', groupId: group.id),
        await makeDocument(files, 'Surat'),
      ]);
    });
    await open(tester);
    expect(find.text('Kelas A'), findsOne);
    expect(find.text('Budi'), findsNothing);
    expect(find.textContaining('2 dokumen'), findsOne);

    await tester.enterText(find.byType(TextField), 'budi');
    await tester.settle();
    expect(find.text('Budi'), findsOne);
    expect(find.text('Surat'), findsNothing);
    expect(find.text('Kelas A'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^Semua 1')), findsOne);

    await tester.tapOn(find.byIcon(LucideIcons.x));
    expect(find.text('Budi'), findsNothing);
    expect(find.text('Surat'), findsOne);
  });

  testWidgets('with everything in groups no sort bar is shown', (tester) async {
    await tester.runAsync(() async {
      final group = await files.createGroup('Kelas A');
      await files.saveDocuments([
        await makeDocument(files, 'Budi', groupId: group.id),
      ]);
    });
    await open(tester);
    expect(find.text('Kelas A'), findsOne);
    expect(find.text('Terbaru'), findsNothing);
    expect(find.text('Pustaka dokumen masih kosong'), findsNothing);
  });

  testWidgets('a tag filters, and a second tap takes it off', (tester) async {
    await threeDocuments(tester);
    await open(tester);
    await tester.tapOn(find.text('Kuliah  1'));
    expect(find.text('Beta'), findsNothing);
    expect(find.text('alfa'), findsOne);
    await tester.tapOn(find.text('Kuliah  1'));
    expect(find.text('Beta'), findsOne);
  });

  testWidgets('the tag sheet saves the category and the tags at once', (
    tester,
  ) async {
    await tester.runAsync(
      () async => files.saveDocuments([
        await makeDocument(files, 'Surat', tags: ['Lama']),
      ]),
    );
    await open(tester);
    // The filter on a tag that disappears goes away with it.
    await tester.tapOn(find.text('Lama  1'));
    await tester.tapOn(find.byTooltip('Opsi dokumen'));
    await tester.tapOn(find.text('Kelola Kategori & Tag'));
    expect(find.text('Kategori & Tag Dinamis'), findsOne);

    await tester.tapOn(find.widgetWithText(ChoiceChip, 'Nota'));
    await tester.tapOn(find.widgetWithText(FilterChip, 'Penting'));
    await tester.enterText(find.byType(TextField).last, ' Skripsi ');
    await tester.tapOn(find.byIcon(LucideIcons.plus));
    expect(find.widgetWithText(InputChip, 'Skripsi'), findsOne);
    expect(find.widgetWithText(FilterChip, 'Skripsi'), findsOne);
    await tester.tapOn(find.byTooltip('Hapus tag Lama'));
    var doc = (await saved(tester)).single;
    expect(doc.category, DocumentCategories.receipt);
    expect(doc.tags, ['Penting', 'Skripsi']);

    await tester.tapOn(find.widgetWithText(FilterChip, 'Penting'));
    await tester.tapOn(find.text('Selesai'));
    doc = (await saved(tester)).single;
    expect(doc.tags, ['Skripsi']);
    expect(find.text('Skripsi  1'), findsOne);
    expect(find.text('Surat'), findsOne);
  });

  testWidgets('the bar for several documents counts and goes away', (
    tester,
  ) async {
    await threeDocuments(tester);
    await open(tester);
    await tester.tapOn(find.text('Pilih'));
    expect(find.text('0 dipilih'), findsOne);
    expect(find.text('Grup'), findsNothing);
    IconButton button(String tooltip) => tester.widget(
      find.widgetWithIcon(IconButton, switch (tooltip) {
        'Hapus pilihan' => LucideIcons.trash2,
        'Ekspor Gabungan' => LucideIcons.merge,
        _ => LucideIcons.folder,
      }),
    );
    for (final tooltip in [
      'Hapus pilihan',
      'Ekspor Gabungan',
      'Pindahkan ke grup',
    ]) {
      expect(find.byTooltip(tooltip), findsOne);
      expect(button(tooltip).onPressed, isNull);
    }
    expect(find.byTooltip('Gabungkan ke dokumen lain'), findsNothing);

    await tester.tapOn(find.text('Beta'));
    await tester.tapOn(find.text('alfa'));
    expect(find.text('2 dipilih'), findsOne);
    expect(button('Hapus pilihan').onPressed, isNotNull);
    expect(find.byTooltip('Gabungkan ke dokumen lain'), findsOne);
    await tester.tapOn(find.text('Cakra'));
    expect(find.byTooltip('Gabungkan ke dokumen lain'), findsNothing);

    for (final name in ['Beta', 'alfa', 'Cakra']) {
      await tester.tapOn(find.text(name));
    }
    expect(find.text('DocScanner'), findsOne);

    await tester.tapOn(find.text('Pilih'));
    await tester.tapOn(find.text('Beta'));
    await tester.tapOn(find.byTooltip('Batal pilih'));
    expect(find.text('DocScanner'), findsOne);
    expect(find.text('Pilih'), findsOne);
  });

  testWidgets('holding the only document starts picking', (tester) async {
    await tester.runAsync(
      () async => files.saveDocuments([await makeDocument(files, 'Surat')]),
    );
    await open(tester);
    await tester.longPress(find.text('Surat'));
    await tester.settle();
    expect(find.text('1 dipilih'), findsOne);
  });

  testWidgets('the dock switches between the library and the files', (
    tester,
  ) async {
    await threeDocuments(tester);
    await open(tester);
    await tester.tapOn(find.text('Pilih'));
    await tester.tapOn(find.text('Beta'));
    await tester.tapOn(find.text('Alat & File'));
    expect(find.text('Beta'), findsNothing);
    expect(find.text('Impor PDF Perangkat'), findsOne);
    expect(find.text('DocScanner'), findsOne);
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('^Alat & File'))),
      isSemantics(isSelected: true, isButton: true),
    );
    expect(
      find.byKey(const ValueKey('pdf_gal_0'), skipOffstage: false),
      findsOne,
    );
    await tester.tapOn(find.text('File Gambar'));
    expect(
      find.byKey(const ValueKey('img_gal_0'), skipOffstage: false),
      findsOne,
    );

    // Back goes to the library first, where nothing is picked any more.
    await tester.binding.handlePopRoute();
    await tester.settle();
    expect(find.text('Beta'), findsOne);
    expect(find.text('Pilih'), findsOne);
  });

  testWidgets('files that are picked have their actions in the top bar', (
    tester,
  ) async {
    await open(tester);
    await tester.tapOn(find.text('Alat & File'));
    final done = <String>[];
    final gallery = tester.widget<PdfGalleryScreen>(
      find.byType(PdfGalleryScreen),
    );
    gallery.onSelectionChange!(
      true,
      2,
      () => done.add('all'),
      () => done.add('delete'),
      () => done.add('share'),
      () => done.add('cancel'),
    );
    await tester.settle();
    expect(find.text('2 file dipilih'), findsOne);
    expect(find.byTooltip('Gabung ke PDF'), findsNothing);
    for (final tooltip in ['Pilih semua', 'Bagikan', 'Hapus', 'Batal pilih']) {
      await tester.tapOn(find.byTooltip(tooltip));
    }
    expect(done, ['all', 'share', 'delete', 'cancel']);
    await tester.tapOn(find.text('File Gambar'));
    expect(find.text('DocScanner'), findsOne);
  });

  testWidgets('the menu of a document renames, locks and deletes it', (
    tester,
  ) async {
    await tester.runAsync(
      () async => files.saveDocuments([await makeDocument(files, 'Surat')]),
    );
    await open(tester);
    Future<void> choose(String action) async {
      await tester.tapOn(find.byTooltip('Opsi dokumen'));
      await tester.tapOn(find.text(action));
    }

    await tester.tapOn(find.byTooltip('Opsi dokumen'));
    for (final action in [
      'Buka Editor Pro',
      'Pindahkan ke Grup',
      'Ekspor & Kompresi (PDF / Foto)',
      'Jalankan Inspektur OCR',
      'Bubuhkan Tanda Tangan',
    ]) {
      expect(find.text(action), findsOne);
    }
    // There is no other document to merge into.
    expect(find.text('Gabungkan ke dokumen lain'), findsNothing);
    await tester.tapOn(find.text('Ganti Nama'));
    await tester.enterText(find.byType(TextField).last, 'Surat Baru');
    await tester.tapOn(find.widgetWithText(FilledButton, 'Simpan'));
    expect((await saved(tester)).single.name, 'Surat Baru');

    await choose('Kunci Dokumen (Sidik Jari)');
    expect(
      find.text('"Surat Baru" sekarang dikunci dengan biometrik'),
      findsOne,
    );
    await choose('Buka Kunci Biometrik');
    expect((await saved(tester)).single.isLocked, isFalse);

    await choose('Hapus Dokumen');
    expect(find.text('Hapus "Surat Baru"?'), findsOne);
    await tester.tapOn(find.widgetWithText(FilledButton, 'Hapus'));
    expect(await saved(tester), isEmpty);
    expect(find.text('Pustaka dokumen masih kosong'), findsOne);
  });

  testWidgets('a merge tells the result and offers to open it', (tester) async {
    await threeDocuments(tester);
    await open(tester);
    await tester.tapOn(find.byTooltip('Opsi dokumen').first);
    await tester.tapOn(find.text('Gabungkan ke dokumen lain'));
    expect(find.text('Pilih dokumen tujuan'), findsOne);
    expect(find.text('1 halaman'), findsNWidgets(2));
    await tester.tapOn(find.text('alfa').last);
    expect(find.text('Halaman digabungkan ke "alfa" (2 halaman)'), findsOne);
    expect(find.text('Buka'), findsOne);
  });

  testWidgets('the OCR tool offers the library only when it has documents', (
    tester,
  ) async {
    await open(tester);
    await tester.tapOn(find.text('Ekstrak Teks (OCR)'));
    expect(find.text('Scan Dokumen Baru'), findsOne);
    expect(find.text('Pilih Foto dari Galeri'), findsOne);
    expect(find.textContaining('Pilih dari Pustaka'), findsNothing);

    await threeDocuments(tester);
    await open(tester);
    await tester.tapOn(find.text('Ekstrak Teks (OCR)'));
    await tester.tapOn(find.text('Pilih dari Pustaka (3)'));
    expect(find.text('Pilih Dokumen'), findsOne);
    expect(find.text('1 halaman'), findsNWidgets(3));
  });

  testWidgets('the signature tool opens the saved signatures', (tester) async {
    await threeDocuments(tester);
    await open(tester);
    await tester.drag(find.text('Import Foto'), const Offset(-400, 0));
    await tester.settle();
    await tester.tapOn(find.text('Tanda Tangan'));
    expect(find.text('Tanda Tangan Digital'), findsOne);
    expect(find.text('Buat Tanda Tangan Baru'), findsOne);
    expect(find.text('Bubuhkan ke Dokumen Pustaka'), findsOne);
    await tester.tapOn(find.text('Tanda Tangan Tersimpan'));
    expect(find.text('Tanda Tangan Digital'), findsNothing);
    expect(find.text('Tanda Tangan Tersimpan'), findsOne);
  });

  testWidgets('a shared file that cannot be imported is told about', (
    tester,
  ) async {
    Future<void> share(NativeScannerChannel channel) =>
        tester.show(HomeScreen(fileService: files, scannerChannel: channel));
    final pdf = '${libraryFolder.path}/surat.pdf';
    await tester.runAsync(() => File(pdf).writeAsString('x'));

    await share(_Shared([pdf]));
    expect(find.text('1 PDF berhasil diimpor ke Alat & File'), findsOne);
    expect(find.text('Impor PDF Perangkat'), findsOne);

    await share(_Shared([pdf, '${libraryFolder.path}/hilang.pdf']));
    expect(find.text('1 dari 2 PDF gagal diimpor.'), findsOne);
    expect(find.text('Impor PDF Perangkat'), findsOne);

    await share(_Shared([], error: StateError('rusak')));
    expect(find.text('File dari aplikasi lain gagal dibuka.'), findsOne);
    expect(find.textContaining('rusak'), findsNothing);
  });
}
