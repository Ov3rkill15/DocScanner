import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/scan_document.dart';
import 'library_filter.dart';

/// The categories, each with how many documents it has.
class CategoryPills extends StatelessWidget {
  final String selected;
  final int Function(String category) countOf;
  final ValueChanged<String> onSelected;

  const CategoryPills({
    super.key,
    required this.selected,
    required this.countOf,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final activeBg = pal.ink;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: DocumentCategories.filterOrder.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, idx) {
          final cat = DocumentCategories.filterOrder[idx];
          final count = countOf(cat);
          final isSelected = selected == cat;

          return Semantics(
            button: true,
            selected: isSelected,
            label: '$cat $count',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelected(cat),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: isSelected ? activeBg : pal.track,
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      cat,
                      style: AppTheme.jakarta(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isSelected ? pal.canvas : pal.ink,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$count',
                      style: AppTheme.jakarta(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isSelected
                            ? pal.canvas.withValues(alpha: 0.78)
                            : pal.body,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The tags in use. Tapping the selected one again gives null.
class TagStrip extends StatelessWidget {
  final List<String> tags;
  final String? selected;
  final int Function(String tag) countOf;
  final ValueChanged<String?> onSelected;

  const TagStrip({
    super.key,
    required this.tags,
    required this.selected,
    required this.countOf,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: tags.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, idx) {
          final tag = tags[idx];
          final isSelected = selected?.toLowerCase() == tag.toLowerCase();
          final tagCount = countOf(tag);

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onSelected(isSelected ? null : tag),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: isSelected
                    ? pal.amber
                    : pal.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$tag  $tagCount',
                    style: AppTheme.jakarta(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? Colors.white : pal.amberLabel,
                      tabular: true,
                    ),
                  ),
                  if (isSelected) ...[
                    const SizedBox(width: 4),
                    const Icon(LucideIcons.x, size: 12, color: Colors.white),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The title above the documents, with the button to pick several and the sort menu.
class SortBar extends StatelessWidget {
  final int visibleCount;
  final bool isSelecting;
  final VoidCallback onToggleSelecting;
  final DocumentSortBy sortBy;
  final ValueChanged<DocumentSortBy> onSort;

  const SortBar({
    super.key,
    required this.visibleCount,
    required this.isSelecting,
    required this.onToggleSelecting,
    required this.sortBy,
    required this.onSort,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Terbaru',
                style: AppTheme.jakarta(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                ),
              ),
              if (visibleCount >= 2 && !isSelecting)
                Text(
                  'Tahan & seret kartu ke kartu lain untuk gabung halaman',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.jakarta(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: pal.mute,
                  ),
                ),
            ],
          ),
        ),
        if (visibleCount > 0)
          TextButton(
            onPressed: onToggleSelecting,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(44, 36),
            ),
            child: Text(
              isSelecting ? 'Selesai' : 'Pilih',
              style: AppTheme.jakarta(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: pal.accent,
              ),
            ),
          ),
        PopupMenuButton<DocumentSortBy>(
          initialValue: sortBy,
          onSelected: onSort,
          color: pal.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: pal.border),
          ),
          itemBuilder: (_) => [
            for (final mode in DocumentSortBy.values)
              PopupMenuItem<DocumentSortBy>(
                value: mode,
                child: Row(
                  children: [
                    Icon(
                      mode == sortBy
                          ? LucideIcons.check
                          : LucideIcons.arrowUpDown,
                      size: 15,
                      color: mode == sortBy ? pal.accent : pal.body,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      mode.label,
                      style: AppTheme.jakarta(
                        fontSize: 13.5,
                        fontWeight: mode == sortBy
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: pal.ink,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    sortBy.label,
                    style: AppTheme.jakarta(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: pal.body,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(LucideIcons.chevronDown, size: 15, color: pal.body),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
