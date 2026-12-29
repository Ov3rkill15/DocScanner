import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../src/rust/pipeline/recipe.dart';
import 'editor_controller.dart';

/// The filters with an example of each, and the sliders for light when [showsLight].
class FilterPanel extends StatelessWidget {
  static const List<DocumentFilter> _filterOrder = [
    DocumentFilter.original,
    DocumentFilter.bwPro,
    DocumentFilter.magicColor,
    DocumentFilter.shadowRemoval,
    DocumentFilter.grayscale,
  ];

  final EditorController controller;
  final bool showsLight;
  final VoidCallback onToggleLight;

  const FilterPanel({
    super.key,
    required this.controller,
    required this.showsLight,
    required this.onToggleLight,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final activeFilter = controller.currentRecipe.filter;
    final thumbs = controller.filterThumbnails;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Filter',
                      style: AppTheme.jakarta(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: pal.ink,
                      ),
                    ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: onToggleLight,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: showsLight
                              ? pal.accent.withValues(alpha: 0.14)
                              : pal.tray,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LucideIcons.sunMedium,
                              size: 12,
                              color: showsLight ? pal.accent : pal.body,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Cahaya',
                              style: AppTheme.jakarta(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: showsLight ? pal.accent : pal.body,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        'Terapkan ke semua',
                        style: AppTheme.jakarta(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: pal.body,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      height: 28,
                      child: Switch.adaptive(
                        value: controller.applyFilterToAll,
                        activeThumbColor: Colors.white,
                        activeTrackColor: pal.sage,
                        onChanged: controller.setApplyFilterToAll,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: _filterOrder.map((filter) {
                final isSelected = filter == activeFilter;
                final tileBytes = thumbs[filter];

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => controller.setFilter(filter),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 66),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 58,
                          height: 58,
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected ? pal.ink : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(11),
                            child: tileBytes != null
                                ? Image.memory(
                                    tileBytes,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                  )
                                : Container(
                                    color: pal.tray,
                                    alignment: Alignment.center,
                                    child: Icon(
                                      _iconForFilter(filter),
                                      size: 18,
                                      color: isSelected ? pal.ink : pal.body,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          filter.uiLabel,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          style: AppTheme.jakarta(
                            fontSize: 10.5,
                            fontWeight: isSelected
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: isSelected ? pal.ink : pal.body,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          if (showsLight) ...[
            const SizedBox(height: 10),
            _LightSliders(controller),
          ],
        ],
      ),
    );
  }

  static IconData _iconForFilter(DocumentFilter filter) {
    switch (filter) {
      case DocumentFilter.original:
        return LucideIcons.image;
      case DocumentFilter.bwPro:
        return LucideIcons.contrast;
      case DocumentFilter.magicColor:
        return LucideIcons.wandSparkles;
      case DocumentFilter.shadowRemoval:
        return LucideIcons.sun;
      case DocumentFilter.grayscale:
        return LucideIcons.blend;
    }
  }
}

class _LightSliders extends StatelessWidget {
  final EditorController controller;

  const _LightSliders(this.controller);

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final recipe = controller.currentRecipe;
    final hasDelta = recipe.brightness != 0.0 || recipe.contrast != 1.0;

    return Column(
      children: [
        _slider(
          context,
          icon: LucideIcons.sun,
          label: 'Kecerahan',
          value: recipe.brightness,
          min: -0.6,
          max: 0.6,
          onChanged: (v) => controller.updateBrightnessContrast(brightness: v),
        ),
        _slider(
          context,
          icon: LucideIcons.contrast,
          label: 'Kontras',
          value: recipe.contrast,
          min: 0.6,
          max: 1.6,
          onChanged: (v) => controller.updateBrightnessContrast(contrast: v),
          reset: hasDelta
              ? TextButton(
                  onPressed: controller.resetBrightnessContrast,
                  child: Text(
                    'Reset',
                    style: AppTheme.jakarta(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: pal.amberLabel,
                    ),
                  ),
                )
              : null,
        ),
      ],
    );
  }

  Widget _slider(
    BuildContext context, {
    required IconData icon,
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
    Widget? reset,
  }) {
    final pal = AppPalette.of(context);
    return Row(
      children: [
        Icon(icon, size: 14, color: pal.body),
        const SizedBox(width: 8),
        SizedBox(
          width: 68,
          child: Text(
            label,
            style: AppTheme.jakarta(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: pal.ink,
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              activeTrackColor: pal.sage,
              inactiveTrackColor: pal.track,
              thumbColor: pal.sage,
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChangeStart: (_) => controller.beginContinuousAdjustment(),
              onChanged: onChanged,
              onChangeEnd: (_) => controller.endContinuousAdjustment(),
            ),
          ),
        ),
        ?reset,
      ],
    );
  }
}
