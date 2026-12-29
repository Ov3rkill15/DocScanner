import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';

/// Shown instead of documents: either nothing matches the filter, or there is nothing at all.
class EmptyLibrary extends StatelessWidget {
  final bool isFiltered;
  final VoidCallback onResetFilter;
  final VoidCallback onScan;

  const EmptyLibrary({
    super.key,
    required this.isFiltered,
    required this.onResetFilter,
    required this.onScan,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isFiltered ? LucideIcons.fileSearch : LucideIcons.scanLine,
            size: 32,
            color: pal.ink,
          ),
          const SizedBox(height: 16),
          Text(
            isFiltered
                ? 'Tidak ada dokumen yang cocok'
                : 'Pustaka dokumen masih kosong',
            textAlign: TextAlign.center,
            style: AppTheme.jakarta(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: pal.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isFiltered
                ? 'Coba kata kunci lain atau tampilkan semua kategori dokumen.'
                : 'Pindai dokumen kertas, KTP, atau nota dengan deteksi tepi otomatis.',
            textAlign: TextAlign.center,
            style: AppTheme.jakarta(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: pal.body,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: isFiltered ? onResetFilter : onScan,
            style: FilledButton.styleFrom(
              backgroundColor: pal.accent,
              foregroundColor: Colors.white,
            ),
            child: Text(isFiltered ? 'Reset Filter' : 'Mulai Scan'),
          ),
        ],
      ),
    );
  }
}
