import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';

/// Floating bottom navigation with the scan button (no GPU-blocking BackdropFilter blur). It places
/// itself in a [Stack].
class HomeDock extends StatelessWidget {
  final int activeTab;
  final ValueChanged<int> onTab;
  final VoidCallback onScan;

  const HomeDock({
    super.key,
    required this.activeTab,
    required this.onTab,
    required this.onScan,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final bgColor = pal.canvas;
    final pillBg = pal.surface.withValues(alpha: 0.97);

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: RepaintBoundary(
        child: Stack(
          alignment: Alignment.bottomCenter,
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(
              child: Container(
                height: 112,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      bgColor.withValues(alpha: 0.0),
                      bgColor.withValues(alpha: 0.88),
                      bgColor,
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(
                bottom: 22 + MediaQuery.paddingOf(context).bottom * 0.4,
              ),
              child: SizedBox(
                width: 330,
                height: 72,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 330,
                      height: 72,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: pal.isDark ? 0.36 : 0.10,
                            ),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _DockTab(
                              icon: LucideIcons.house,
                              label: 'Beranda',
                              isSelected: activeTab == 0,
                              onTap: () => onTab(0),
                            ),
                          ),
                          const SizedBox(width: 124),
                          Expanded(
                            child: _DockTab(
                              icon: LucideIcons.folderOpen,
                              label: 'Alat & File',
                              isSelected: activeTab == 1,
                              onTap: () => onTab(1),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 8,
                      child: Semantics(
                        button: true,
                        label: 'Pindai dokumen baru',
                        child: GestureDetector(
                          onTap: onScan,
                          child: Container(
                            width: 116,
                            height: 56,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: pal.accent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Scan',
                              style: AppTheme.jakarta(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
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
          ],
        ),
      ),
    );
  }
}

class _DockTab extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _DockTab({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final color = isSelected ? pal.ink : pal.mute;

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.jakarta(
                  fontSize: 10.5,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
