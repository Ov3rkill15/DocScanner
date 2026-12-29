import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';

/// The row of large buttons that start a scan or one of the other tools.
class QuickTools extends StatelessWidget {
  final VoidCallback onScan;
  final VoidCallback onIdCard;
  final VoidCallback onImport;
  final VoidCallback onOcr;
  final VoidCallback onMerge;
  final VoidCallback onSign;

  const QuickTools({
    super.key,
    required this.onScan,
    required this.onIdCard,
    required this.onImport,
    required this.onOcr,
    required this.onMerge,
    required this.onSign,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return SizedBox(
      height: 118,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          Semantics(
            button: true,
            label: 'Scan Baru, Deteksi tepi otomatis',
            child: Material(
              color: pal.accent,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onScan,
                child: SizedBox(
                  width: 132,
                  height: 116,
                  child: Stack(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              LucideIcons.scanLine,
                              size: 26,
                              color: Colors.white,
                            ),
                            const Spacer(),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Scan Baru',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.jakarta(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _ToolCard(
            icon: LucideIcons.idCard,
            title: 'KTP 2 Sisi (A4)',
            onTap: onIdCard,
          ),
          const SizedBox(width: 10),
          _ToolCard(
            icon: LucideIcons.imagePlus,
            title: 'Import Foto',
            onTap: onImport,
          ),
          const SizedBox(width: 10),
          _ToolCard(
            icon: LucideIcons.scanText,
            title: 'Ekstrak Teks (OCR)',
            onTap: onOcr,
          ),
          const SizedBox(width: 10),
          _ToolCard(
            icon: LucideIcons.merge,
            title: 'Gabung PDF',
            onTap: onMerge,
          ),
          const SizedBox(width: 10),
          _ToolCard(
            icon: LucideIcons.penTool,
            title: 'Tanda Tangan',
            onTap: onSign,
          ),
        ],
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  const _ToolCard({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Semantics(
      button: true,
      label: title,
      child: Material(
        color: pal.surface,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            width: 104,
            height: 116,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 24, color: pal.ink),
                const Spacer(),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.jakarta(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: pal.ink,
                    height: 1.2,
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
