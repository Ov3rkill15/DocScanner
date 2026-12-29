import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/scan_document.dart';
import '../../widgets/sheet_parts.dart';

/// Where the text recognition gets its page from.
enum OcrSource { scan, gallery, library }

/// What to do with signatures.
enum SignatureTask { create, showSaved, signDocument }

/// Asks what to recognize text in. Null when cancelled.
Future<OcrSource?> askOcrSource(
  BuildContext context, {
  required int documentCount,
}) => _showToolSheet(
  context,
  title: 'Ekstrak Teks (OCR)',
  subtitle: 'Kenali teks Bahasa Indonesia & Latin langsung di perangkat.',
  choices: (pal) => [
    (
      value: OcrSource.scan,
      icon: LucideIcons.scanLine,
      accent: pal.accent,
      title: 'Scan Dokumen Baru',
      subtitle: 'Pindai dengan kamera lalu jalankan OCR',
    ),
    (
      value: OcrSource.gallery,
      icon: LucideIcons.imagePlus,
      accent: pal.sage,
      title: 'Pilih Foto dari Galeri',
      subtitle: 'Ekstrak teks dari foto yang sudah ada',
    ),
    if (documentCount > 0)
      (
        value: OcrSource.library,
        icon: LucideIcons.fileText,
        accent: pal.ink,
        title: 'Pilih dari Pustaka ($documentCount)',
        subtitle: 'Buka Inspektur OCR pada dokumen tersimpan',
      ),
  ],
);

/// Asks what to do with signatures. Null when cancelled.
Future<SignatureTask?> askSignatureTask(
  BuildContext context, {
  required bool hasDocuments,
}) => _showToolSheet(
  context,
  isScrollControlled: true,
  title: 'Tanda Tangan Digital',
  subtitle: 'Gambar tanda tangan baru atau bubuhkan ke dokumen.',
  choices: (pal) => [
    (
      value: SignatureTask.create,
      icon: LucideIcons.penTool,
      accent: pal.accent,
      title: 'Buat Tanda Tangan Baru',
      subtitle: 'Kanvas pena vektor transparan dengan pilihan tinta',
    ),
    (
      value: SignatureTask.showSaved,
      icon: LucideIcons.share2,
      accent: pal.sage,
      title: 'Tanda Tangan Tersimpan',
      subtitle: 'Bagikan atau simpan sebagai PNG',
    ),
    if (hasDocuments)
      (
        value: SignatureTask.signDocument,
        icon: LucideIcons.fileCheck,
        accent: pal.sage,
        title: 'Bubuhkan ke Dokumen Pustaka',
        subtitle: 'Pilih dokumen untuk ditempatkan tanda tangan',
      ),
  ],
);

typedef _Choice<T> = ({
  T value,
  IconData icon,
  Color accent,
  String title,
  String subtitle,
});

Future<T?> _showToolSheet<T>(
  BuildContext context, {
  required String title,
  required String subtitle,
  required List<_Choice<T>> Function(AppPalette pal) choices,
  bool isScrollControlled = false,
}) {
  final pal = AppPalette.of(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    backgroundColor: pal.sheet,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Center(child: SheetHandle()),
            const SizedBox(height: 16),
            Text(
              title,
              style: AppTheme.jakarta(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: pal.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: AppTheme.jakarta(fontSize: 13, color: pal.body),
            ),
            const SizedBox(height: 16),
            for (final (i, choice) in choices(pal).indexed) ...[
              if (i > 0) const SizedBox(height: 8),
              SheetActionTile(
                icon: choice.icon,
                accent: choice.accent,
                title: choice.title,
                subtitle: choice.subtitle,
                onTap: () => Navigator.pop(sheet, choice.value),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Asks which of [documents] to open. Null when cancelled.
Future<ScanDocument?> pickDocument(
  BuildContext context,
  List<ScanDocument> documents,
) => _showDocumentList(
  context,
  documents,
  title: 'Pilih Dokumen',
  itemBuilder: (pal, document, onTap) => Material(
    color: pal.surface,
    borderRadius: BorderRadius.circular(16),
    child: ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      leading: Icon(LucideIcons.fileText, color: pal.ink),
      title: _name(pal, document),
      subtitle: _pageCount(pal, document),
      onTap: onTap,
    ),
  ),
);

/// Asks which of [documents] gets the pages of the others. Null when cancelled.
Future<ScanDocument?> pickMergeTarget(
  BuildContext context,
  List<ScanDocument> documents,
) => _showDocumentList(
  context,
  documents,
  title: 'Pilih dokumen tujuan',
  subtitle: 'Halamannya masuk paling akhir di dokumen itu.',
  itemBuilder: _mergeTarget,
);

Widget _mergeTarget(AppPalette pal, ScanDocument document, VoidCallback onTap) {
  final picture = document.isLocked ? null : document.displayThumbnail;
  return Material(
    color: pal.surface,
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: pal.border),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 40,
                height: 48,
                child: picture != null
                    ? Image.file(
                        File(picture),
                        fit: BoxFit.cover,
                        cacheWidth: 120,
                      )
                    : Container(
                        color: pal.tray,
                        child: Icon(
                          LucideIcons.fileText,
                          size: 18,
                          color: pal.mute,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _name(pal, document),
                  const SizedBox(height: 2),
                  _pageCount(pal, document),
                ],
              ),
            ),
            Icon(LucideIcons.folderInput, size: 18, color: pal.sage),
          ],
        ),
      ),
    ),
  );
}

Widget _name(AppPalette pal, ScanDocument document) => Text(
  document.name,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: AppTheme.jakarta(
    fontSize: 14,
    fontWeight: FontWeight.w700,
    color: pal.ink,
  ),
);

Widget _pageCount(AppPalette pal, ScanDocument document) => Text(
  '${document.pageCount} halaman',
  style: AppTheme.jakarta(fontSize: 12, color: pal.body, tabular: true),
);

Future<ScanDocument?> _showDocumentList(
  BuildContext context,
  List<ScanDocument> documents, {
  required String title,
  String? subtitle,
  required Widget Function(
    AppPalette pal,
    ScanDocument document,
    VoidCallback onTap,
  )
  itemBuilder,
}) {
  final pal = AppPalette.of(context);
  return showModalBottomSheet<ScanDocument>(
    context: context,
    backgroundColor: pal.sheet,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Center(child: SheetHandle()),
            const SizedBox(height: 14),
            Text(
              title,
              style: AppTheme.jakarta(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: pal.ink,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: AppTheme.jakarta(fontSize: 12.5, color: pal.body),
              ),
            ],
            SizedBox(height: subtitle == null ? 10 : 12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: documents.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) => itemBuilder(
                  pal,
                  documents[i],
                  () => Navigator.pop(sheet, documents[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
