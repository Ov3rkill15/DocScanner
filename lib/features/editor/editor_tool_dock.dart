import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../inspector/inspector_screen.dart';
import 'editor_controller.dart';

/// The tools for the current page, at the bottom of the editor.
class EditorToolDock extends StatelessWidget {
  final EditorController controller;
  final bool isFilterOpen;
  final VoidCallback onFilter;
  final VoidCallback onCrop;
  final ValueChanged<InspectorTab> onInspect;
  final VoidCallback onDelete;

  const EditorToolDock({
    super.key,
    required this.controller,
    required this.isFilterOpen,
    required this.onFilter,
    required this.onCrop,
    required this.onInspect,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final hasSig = controller.currentPage.hasSignatures;
    final hasOcr =
        controller.currentPage.cachedOcr != null &&
        controller.currentPage.cachedOcr!.fullText.trim().isNotEmpty;

    return Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _DockToolItem(
            icon: LucideIcons.slidersHorizontal,
            label: 'Filter',
            isActive: isFilterOpen,
            onTap: onFilter,
          ),
          _DockToolItem(
            icon: LucideIcons.crop,
            label: 'Potong',
            isActive: controller.currentRecipe.cropQuad != null,
            onTap: onCrop,
          ),
          _DockToolItem(
            icon: LucideIcons.rotateCw,
            label: 'Putar',
            onTap: controller.rotateClockwise,
          ),
          _DockToolItem(
            icon: LucideIcons.penTool,
            label: 'TTD',
            isActive: hasSig,
            onTap: () => onInspect(InspectorTab.sign),
          ),
          _DockToolItem(
            icon: LucideIcons.scanText,
            label: 'OCR Teks',
            isActive: hasOcr,
            onTap: () => onInspect(InspectorTab.ocr),
          ),
          _DockToolItem(
            icon: LucideIcons.trash2,
            label: 'Hapus',
            isDestructive: true,
            onTap: onDelete,
          ),
        ],
      ),
    );
  }
}

class _DockToolItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isActive;
  final bool isDestructive;

  const _DockToolItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isActive = false,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final Color fg = isDestructive
        ? pal.danger
        : (isActive ? pal.ink : pal.body);

    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 54),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isActive ? pal.track : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Icon(icon, size: 21, color: fg),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: AppTheme.jakarta(
                      fontSize: 11,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                      color: fg,
                    ),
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
