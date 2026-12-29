import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../widgets/sheet_parts.dart';
import 'editor_controller.dart';
import 'page_thumbnail.dart';

/// What can be started from the sheet with all pages.
enum PageOverviewAction { separate, add }

/// Shows all pages of [controller] in a grid, to choose or delete one. Null when closed or a page
/// was chosen, which [onSelect] is called with.
Future<PageOverviewAction?> showPageOverview(
  BuildContext context,
  EditorController controller, {
  required ValueChanged<int> onSelect,
}) {
  final pal = AppPalette.of(context);
  return showModalBottomSheet<PageOverviewAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: pal.sheet,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (ctx) => DraggableScrollableSheet(
      initialChildSize: 0.62,
      minChildSize: 0.4,
      maxChildSize: 0.88,
      expand: false,
      builder: (_, scrollCtrl) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final pages = controller.pages;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              children: [
                const SheetHandle(),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Semua Halaman (${pages.length})',
                        style: AppTheme.jakarta(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: pal.ink,
                          tabular: true,
                        ),
                      ),
                    ),
                    if (pages.length > 1)
                      TextButton.icon(
                        onPressed: () =>
                            Navigator.pop(ctx, PageOverviewAction.separate),
                        icon: Icon(
                          LucideIcons.folderOutput,
                          size: 15,
                          color: pal.sageSoftText,
                        ),
                        label: Text(
                          'Pisahkan Hal ${controller.currentIndex + 1}',
                          style: AppTheme.jakarta(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: pal.sageSoftText,
                            tabular: true,
                          ),
                        ),
                      ),
                    TextButton.icon(
                      onPressed: () =>
                          Navigator.pop(ctx, PageOverviewAction.add),
                      icon: Icon(LucideIcons.plus, size: 16, color: pal.accent),
                      label: Text(
                        'Tambah',
                        style: AppTheme.jakarta(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: pal.accent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: GridView.builder(
                    controller: scrollCtrl,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.72,
                        ),
                    itemCount: pages.length,
                    itemBuilder: (_, idx) {
                      final page = pages[idx];
                      final isSelected = idx == controller.currentIndex;
                      return GestureDetector(
                        onTap: () {
                          onSelect(idx);
                          Navigator.pop(ctx);
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: pal.tray,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? pal.accent
                                  : page.issue != null
                                  ? pal.amber
                                  : pal.border,
                              width: isSelected || page.issue != null ? 2.2 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              PageThumbnail(controller, page),
                              Positioned(
                                left: 8,
                                bottom: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    page.issue == null
                                        ? 'Hal ${idx + 1}'
                                        : 'Hal ${idx + 1}, ${page.issue!.toLowerCase()}',
                                    style: AppTheme.jakarta(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                      tabular: true,
                                    ),
                                  ),
                                ),
                              ),
                              if (pages.length > 1)
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  child: IconButton(
                                    tooltip: 'Hapus halaman ${idx + 1}',
                                    constraints: const BoxConstraints(
                                      minWidth: 48,
                                      minHeight: 48,
                                    ),
                                    onPressed: () =>
                                        controller.deletePageAt(idx),
                                    icon: Container(
                                      padding: const EdgeInsets.all(5),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.65,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        LucideIcons.trash2,
                                        size: 13,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}
