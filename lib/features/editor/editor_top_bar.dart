import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import 'editor_controller.dart';

/// Back, the page number, undo and redo, the menu of the document and the save button.
class EditorTopBar extends StatelessWidget {
  final EditorController controller;
  final bool isSaving;
  final VoidCallback onBack;
  final VoidCallback onShowPages;
  final VoidCallback onShowActions;
  final VoidCallback onSave;

  const EditorTopBar({
    super.key,
    required this.controller,
    required this.isSaving,
    required this.onBack,
    required this.onShowPages,
    required this.onShowActions,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final index = controller.currentIndex;
    final total = controller.pageCount;
    final width = MediaQuery.sizeOf(context).width;
    final isNarrow = MediaQuery.textScalerOf(context).scale(410) > width;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: IconButton(
                  tooltip: 'Kembali',
                  onPressed: onBack,
                  icon: Icon(LucideIcons.arrowLeft, color: pal.ink, size: 21),
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    button: true,
                    label: 'Halaman ${index + 1} dari $total',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: onShowPages,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: 1.0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: pal.track,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    isNarrow
                                        ? '${index + 1}/$total'
                                        : 'Hal ${index + 1} dari $total',
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.jakarta(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: pal.ink,
                                      tabular: true,
                                    ),
                                  ),
                                ),
                                if (!isNarrow) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    LucideIcons.chevronDown,
                                    size: 14,
                                    color: pal.body,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: isNarrow ? 36 : 44,
                height: 48,
                child: IconButton(
                  tooltip: 'Urungkan',
                  onPressed: controller.canUndo ? controller.undo : null,
                  icon: Opacity(
                    opacity: controller.canUndo ? 1.0 : 0.32,
                    child: Icon(LucideIcons.undo2, color: pal.ink, size: 19),
                  ),
                ),
              ),
              SizedBox(
                width: isNarrow ? 36 : 44,
                height: 48,
                child: IconButton(
                  tooltip: 'Ulangi',
                  onPressed: controller.canRedo ? controller.redo : null,
                  icon: Opacity(
                    opacity: controller.canRedo ? 1.0 : 0.32,
                    child: Icon(LucideIcons.redo2, color: pal.ink, size: 19),
                  ),
                ),
              ),
              SizedBox(
                width: isNarrow ? 36 : 44,
                height: 48,
                child: IconButton(
                  tooltip: 'Opsi dokumen',
                  onPressed: onShowActions,
                  icon: Icon(LucideIcons.ellipsis, color: pal.ink, size: 19),
                ),
              ),
              const SizedBox(width: 4),
              Semantics(
                button: true,
                label: 'Simpan',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: isSaving ? null : onSave,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    child: Center(
                      child: Container(
                        height: 44,
                        padding: EdgeInsets.symmetric(
                          horizontal: isNarrow ? 16 : 22,
                        ),
                        decoration: BoxDecoration(
                          color: pal.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                'Simpan',
                                style: AppTheme.jakarta(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
