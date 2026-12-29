import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../widgets/gallery_selection_callback.dart';
import '../image_gallery/image_gallery_screen.dart';
import '../pdf_gallery/pdf_gallery_screen.dart';
import 'library_search.dart';

/// Alat & File: the exported PDFs and pictures, and what can be done with them.
class FilesTab extends StatelessWidget {
  final Widget header;

  /// 0 shows the PDFs, 1 the pictures.
  final int activePart;
  final ValueChanged<int> onPart;
  final bool isGrid;
  final VoidCallback onToggleView;

  /// A new number makes the galleries read their files again.
  final int refreshCount;
  final GallerySelectionChanged onSelectionChange;
  final VoidCallback onImportPdf;
  final VoidCallback onMerge;
  final VoidCallback onSign;

  const FilesTab({
    super.key,
    required this.header,
    required this.activePart,
    required this.onPart,
    required this.isGrid,
    required this.onToggleView,
    required this.refreshCount,
    required this.onSelectionChange,
    required this.onImportPdf,
    required this.onMerge,
    required this.onSign,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _ActionChip(
                      icon: LucideIcons.folderPlus,
                      label: 'Impor PDF Perangkat',
                      onTap: onImportPdf,
                    ),
                    const SizedBox(width: 8),
                    _ActionChip(
                      icon: LucideIcons.merge,
                      label: 'Gabung PDF',
                      onTap: onMerge,
                    ),
                    const SizedBox(width: 8),
                    _ActionChip(
                      icon: LucideIcons.penTool,
                      label: 'Tanda Tangan',
                      onTap: onSign,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: pal.track,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        children: [
                          _part(pal, 0, LucideIcons.fileText, 'File PDF'),
                          _part(pal, 1, LucideIcons.image, 'File Gambar'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ViewToggle(isGrid: isGrid, onToggle: onToggleView),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: activePart == 0
              ? PdfGalleryScreen(
                  key: ValueKey('pdf_gal_$refreshCount'),
                  isGridView: isGrid,
                  onSelectionChange: onSelectionChange,
                )
              : ImageGalleryScreen(
                  key: ValueKey('img_gal_$refreshCount'),
                  isGridView: isGrid,
                  onSelectionChange: onSelectionChange,
                ),
        ),
      ],
    );
  }

  Widget _part(AppPalette pal, int part, IconData icon, String label) {
    final isActive = activePart == part;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onPart(part),
        child: Container(
          decoration: BoxDecoration(
            color: isActive ? pal.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: isActive ? pal.ink : pal.body),
              const SizedBox(width: 6),
              Text(
                label,
                style: AppTheme.jakarta(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isActive ? pal.ink : pal.body,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Material(
      color: pal.track,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: pal.ink),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: AppTheme.jakarta(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
