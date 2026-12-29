import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../widgets/app_logo.dart';

/// The name of the app and the way to the settings.
class HomeTitleBar extends StatelessWidget {
  final VoidCallback onSettings;

  const HomeTitleBar({super.key, required this.onSettings});

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);

    return SizedBox(
      height: 56,
      child: Row(
        children: [
          const BrandMark(size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'DocScanner',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.jakarta(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: pal.ink,
              ),
            ),
          ),
          Semantics(
            button: true,
            label: 'Pengaturan',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onSettings,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(LucideIcons.settings, size: 22, color: pal.ink),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What can be done with the documents picked in the library.
class LibrarySelectionBar extends StatelessWidget {
  final int count;

  /// Whether there is a document that is not picked, to merge the others into.
  final bool canMergeInto;
  final VoidCallback onCancel;
  final VoidCallback onMoveToGroup;
  final VoidCallback onMergeInto;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  const LibrarySelectionBar({
    super.key,
    required this.count,
    required this.canMergeInto,
    required this.onCancel,
    required this.onMoveToGroup,
    required this.onMergeInto,
    required this.onExport,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Batal pilih',
            onPressed: onCancel,
            icon: Icon(LucideIcons.x, color: pal.ink),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              '$count dipilih',
              style: AppTheme.jakarta(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: pal.ink,
                tabular: true,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Pindahkan ke grup',
            onPressed: count > 0 ? onMoveToGroup : null,
            icon: Icon(LucideIcons.folder, color: pal.sage),
          ),
          if (canMergeInto)
            IconButton(
              tooltip: 'Gabungkan ke dokumen lain',
              onPressed: onMergeInto,
              icon: Icon(LucideIcons.folderInput, color: pal.sage),
            ),
          IconButton(
            tooltip: 'Ekspor Gabungan',
            onPressed: count > 0 ? onExport : null,
            icon: Icon(LucideIcons.merge, color: pal.accent),
          ),
          IconButton(
            tooltip: 'Hapus pilihan',
            onPressed: count > 0 ? onDelete : null,
            icon: Icon(LucideIcons.trash2, color: pal.danger),
          ),
        ],
      ),
    );
  }
}

/// The files picked in one of the galleries, and what that gallery can do with them.
class GallerySelection {
  final int count;
  final VoidCallback onSelectAll;
  final VoidCallback onDelete;
  final VoidCallback onShare;
  final VoidCallback onCancel;
  final VoidCallback? onCombinePdf;

  const GallerySelection({
    required this.count,
    required this.onSelectAll,
    required this.onDelete,
    required this.onShare,
    required this.onCancel,
    this.onCombinePdf,
  });
}

class GallerySelectionBar extends StatelessWidget {
  final GallerySelection selection;

  const GallerySelectionBar(this.selection, {super.key});

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Batal pilih',
            onPressed: selection.onCancel,
            icon: Icon(LucideIcons.x, color: pal.ink),
          ),
          Expanded(
            child: Text(
              '${selection.count} file dipilih',
              style: AppTheme.jakarta(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: pal.ink,
                tabular: true,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Pilih semua',
            onPressed: selection.onSelectAll,
            icon: Icon(LucideIcons.checkCheck, color: pal.ink),
          ),
          if (selection.onCombinePdf != null)
            IconButton(
              tooltip: 'Gabung ke PDF',
              onPressed: selection.onCombinePdf,
              icon: Icon(LucideIcons.filePlus2, color: pal.accent),
            ),
          IconButton(
            tooltip: 'Bagikan',
            onPressed: selection.onShare,
            icon: Icon(LucideIcons.share2, color: pal.sage),
          ),
          IconButton(
            tooltip: 'Hapus',
            onPressed: selection.onDelete,
            icon: Icon(LucideIcons.trash2, color: pal.danger),
          ),
        ],
      ),
    );
  }
}
