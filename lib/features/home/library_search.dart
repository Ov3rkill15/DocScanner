import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';

/// The search field with the switch between a grid and a list next to it.
class LibrarySearchRow extends StatelessWidget {
  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final bool isGrid;
  final VoidCallback onToggleView;

  const LibrarySearchRow({
    super.key,
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
    required this.isGrid,
    required this.onToggleView,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 48,
            decoration: BoxDecoration(
              color: pal.track,
              borderRadius: BorderRadius.circular(999),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(LucideIcons.search, size: 18, color: pal.mute),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: controller,
                    onChanged: onChanged,
                    style: AppTheme.jakarta(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: pal.ink,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: 'Cari dokumen atau teks',
                      hintStyle: AppTheme.jakarta(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: pal.mute,
                      ),
                    ),
                  ),
                ),
                if (query.isNotEmpty)
                  GestureDetector(
                    onTap: onClear,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(LucideIcons.x, size: 16, color: pal.mute),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        ViewToggle(isGrid: isGrid, onToggle: onToggleView),
      ],
    );
  }
}

class ViewToggle extends StatelessWidget {
  final bool isGrid;
  final VoidCallback onToggle;

  const ViewToggle({super.key, required this.isGrid, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return IconButton(
      tooltip: isGrid ? 'Tampilan Daftar' : 'Tampilan Grid',
      onPressed: onToggle,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      style: IconButton.styleFrom(backgroundColor: pal.track),
      icon: Icon(
        isGrid ? LucideIcons.list : LucideIcons.layoutGrid,
        size: 20,
        color: pal.ink,
      ),
    );
  }
}

/// Says that nothing leaves the phone, and how much is in the library.
class LibraryStatusRow extends StatelessWidget {
  final int documentCount;
  final String totalSize;

  const LibraryStatusRow({
    super.key,
    required this.documentCount,
    required this.totalSize,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Row(
      children: [
        Icon(LucideIcons.shieldCheck, size: 14, color: pal.sage),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Diproses di perangkat | $documentCount dokumen · $totalSize',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.jakarta(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: pal.body,
              tabular: true,
            ),
          ),
        ),
      ],
    );
  }
}
