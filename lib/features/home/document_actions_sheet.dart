import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/scan_document.dart';
import '../../widgets/sheet_parts.dart';

enum DocumentAction {
  edit,
  moveToGroup,
  mergeInto,
  export,
  recognizeText,
  sign,
  editTags,
  toggleLock,
  rename,
  delete,
}

/// Asks what to do with [document]. Null when cancelled.
Future<DocumentAction?> showDocumentActions(
  BuildContext context,
  ScanDocument document, {
  required bool hasOtherDocuments,
}) {
  final pal = AppPalette.of(context);

  return showModalBottomSheet<DocumentAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: pal.sheet,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
    builder: (sheet) {
      Widget tile(
        DocumentAction action,
        IconData icon,
        Color color,
        String title, {
        String? subtitle,
        int? subtitleLines,
      }) => ListTile(
        leading: Icon(icon, size: 20, color: color),
        title: Text(
          title,
          style: AppTheme.jakarta(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: action == DocumentAction.delete ? pal.danger : pal.ink,
          ),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle,
                maxLines: subtitleLines,
                overflow: subtitleLines == null ? null : TextOverflow.ellipsis,
                style: AppTheme.jakarta(fontSize: 12, color: pal.body),
              ),
        onTap: () => Navigator.pop(sheet, action),
      );

      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  document.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.jakarta(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: pal.ink,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Divider(color: pal.border, height: 1),
              tile(
                DocumentAction.edit,
                LucideIcons.slidersHorizontal,
                pal.ink,
                'Buka Editor Pro',
              ),
              tile(
                DocumentAction.moveToGroup,
                LucideIcons.folder,
                pal.sage,
                'Pindahkan ke Grup',
              ),
              if (hasOtherDocuments)
                tile(
                  DocumentAction.mergeInto,
                  LucideIcons.folderInput,
                  pal.sage,
                  'Gabungkan ke dokumen lain',
                  subtitle: 'Halamannya masuk paling akhir di sana',
                ),
              tile(
                DocumentAction.export,
                LucideIcons.download,
                pal.accent,
                'Ekspor & Kompresi (PDF / Foto)',
              ),
              tile(
                DocumentAction.recognizeText,
                LucideIcons.scanText,
                pal.sage,
                'Jalankan Inspektur OCR',
              ),
              tile(
                DocumentAction.sign,
                LucideIcons.penTool,
                pal.sage,
                'Bubuhkan Tanda Tangan',
              ),
              tile(
                DocumentAction.editTags,
                LucideIcons.tag,
                pal.amberLabel,
                'Kelola Kategori & Tag',
                subtitle: document.tags.isEmpty
                    ? null
                    : document.tags.join(', '),
                subtitleLines: 1,
              ),
              tile(
                DocumentAction.toggleLock,
                document.isLocked ? LucideIcons.lockOpen : LucideIcons.lock,
                document.isLocked ? pal.sage : pal.accent,
                document.isLocked
                    ? 'Buka Kunci Biometrik'
                    : 'Kunci Dokumen (Sidik Jari)',
                subtitle: document.isLocked
                    ? 'Dokumen saat ini tersembunyi & terlindungi sidik jari'
                    : 'Sembunyikan pratinjau & wajibkan sidik jari saat dibuka',
              ),
              tile(
                DocumentAction.rename,
                LucideIcons.pencil,
                pal.ink,
                'Ganti Nama',
              ),
              tile(
                DocumentAction.delete,
                LucideIcons.trash2,
                pal.danger,
                'Hapus Dokumen',
              ),
            ],
          ),
        ),
      );
    },
  );
}
