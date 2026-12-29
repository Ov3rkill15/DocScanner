import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../widgets/sheet_parts.dart';

/// What to do with changes that are not saved when the editor is closed.
enum LeaveChoice { save, discard }

/// Asks what to do with the changes to a saved document. Null to go on editing.
Future<LeaveChoice?> askToSaveChanges(BuildContext context) {
  final pal = AppPalette.of(context);
  return showDialog<LeaveChoice>(
    context: context,
    builder: (dialog) => _LeaveDialog(
      title: 'Simpan perubahan?',
      message: 'Perubahan pada halaman ini belum disimpan ke pustaka.',
      actions: [
        _textButton(
          'Buang',
          pal.danger,
          () => Navigator.pop(dialog, LeaveChoice.discard),
        ),
        _textButton('Batal', pal.body, () => Navigator.pop(dialog)),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, LeaveChoice.save),
          style: FilledButton.styleFrom(backgroundColor: pal.accent),
          child: const Text('Simpan'),
        ),
      ],
    ),
  );
}

/// Asks whether pages that were never saved may be lost.
Future<bool> confirmDiscardScan(BuildContext context) async {
  final pal = AppPalette.of(context);
  final discard = await showDialog<bool>(
    context: context,
    builder: (dialog) => _LeaveDialog(
      title: 'Keluar tanpa menyimpan?',
      message: 'Hasil scan ini belum disimpan.',
      actions: [
        _textButton('Lanjut Edit', pal.ink, () => Navigator.pop(dialog, false)),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          style: FilledButton.styleFrom(backgroundColor: AppColors.crimson),
          child: const Text('Buang'),
        ),
      ],
    ),
  );
  return discard ?? false;
}

Widget _textButton(String label, Color color, VoidCallback onPressed) =>
    TextButton(
      onPressed: onPressed,
      child: Text(
        label,
        style: AppTheme.jakarta(fontWeight: FontWeight.w700, color: color),
      ),
    );

class _LeaveDialog extends StatelessWidget {
  final String title;
  final String message;
  final List<Widget> actions;

  const _LeaveDialog({
    required this.title,
    required this.message,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return AlertDialog(
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
      title: Text(
        title,
        style: AppTheme.jakarta(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: pal.ink,
        ),
      ),
      content: Text(message, style: AppTheme.jakarta(color: pal.body)),
      actions: actions,
    );
  }
}

/// Where new pages come from.
enum PageSource { scan, gallery }

/// Asks where to get more pages. Null when cancelled.
Future<PageSource?> askPageSource(BuildContext context) {
  final pal = AppPalette.of(context);
  return showModalBottomSheet<PageSource>(
    context: context,
    backgroundColor: pal.sheet,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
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
              'Tambah halaman',
              style: AppTheme.jakarta(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: pal.ink,
              ),
            ),
            const SizedBox(height: 12),
            SheetActionTile(
              icon: LucideIcons.scanLine,
              accent: pal.accent,
              title: 'Scan Kamera Baru',
              subtitle: 'Deteksi tepi dokumen otomatis',
              onTap: () => Navigator.pop(sheet, PageSource.scan),
            ),
            const SizedBox(height: 8),
            SheetActionTile(
              icon: LucideIcons.imagePlus,
              accent: pal.sage,
              title: 'Impor dari Galeri Foto',
              subtitle: 'Pilih satu atau beberapa foto',
              onTap: () => Navigator.pop(sheet, PageSource.gallery),
            ),
          ],
        ),
      ),
    ),
  );
}
