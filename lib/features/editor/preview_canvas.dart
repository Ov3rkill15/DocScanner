import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../models/scan_page.dart';
import '../../src/rust/pipeline/recipe.dart';
import 'editor_controller.dart';

/// How far the preview is zoomed in. The editor goes back to the whole page when another one is
/// chosen.
class PreviewZoom extends ChangeNotifier {
  final TransformationController transform = TransformationController();

  /// Follows [transform], but not every tiny step of it.
  double get scale => _scale;
  double _scale = 1;

  void reset() {
    if (_scale <= 1.01) return;
    clear();
    notifyListeners();
  }

  /// Like [reset] but tells nobody, for use during a build.
  void clear() {
    transform.value = Matrix4.identity();
    _scale = 1;
  }

  /// Call while the fingers move.
  void follow() {
    final scale = transform.value.getMaxScaleOnAxis();
    if ((scale - _scale).abs() > 0.04) _show(scale);
  }

  /// Call when the fingers are lifted.
  void settle() {
    final scale = transform.value.getMaxScaleOnAxis();
    if (scale <= 1.03 && _scale != 1) {
      reset();
    } else if (scale != _scale) {
      _show(scale);
    }
  }

  void _show(double scale) {
    _scale = scale;
    notifyListeners();
  }

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }
}

/// The current page, which can be zoomed or compared with how it was before the filter.
class PreviewCanvas extends StatefulWidget {
  final EditorController controller;
  final PreviewZoom zoom;

  const PreviewCanvas({
    super.key,
    required this.controller,
    required this.zoom,
  });

  @override
  State<PreviewCanvas> createState() => _PreviewCanvasState();
}

class _PreviewCanvasState extends State<PreviewCanvas> {
  double _splitRatio = 0.5;

  /// Page whose sharp picture is on screen, so that later edits keep showing it while they decode.
  String? _sharpPageId;

  EditorController get _controller => widget.controller;
  PreviewZoom get _zoom => widget.zoom;

  /// A small picture of the page as it is now, shown until the sharp one is ready. Null rather
  /// than the uncropped photo, which would jump to the crop a moment later.
  Widget? _buildQuickPicture(ScanPage page) {
    final bytes = _controller.quickPictureFor(page);
    if (bytes != null) {
      return Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true);
    }
    final path =
        page.thumbnailPath ??
        (page.recipe.showsWholePhoto ? page.recipe.sourcePath : null);
    if (path == null || !File(path).existsSync()) return null;
    return Image.file(
      File(path),
      fit: BoxFit.contain,
      cacheWidth: 540,
      filterQuality: FilterQuality.medium,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _zoom,
    builder: (context, _) => _buildCanvas(AppPalette.of(context)),
  );

  Widget _buildCanvas(AppPalette pal) {
    final afterBytes = _controller.filteredPreviewBytes;
    final beforeBytes = _controller.originalPreviewBytes;
    final recipe = _controller.currentRecipe;
    final activeFilterLabel = recipe.filter.uiLabel;
    final hasFilterDelta =
        recipe.filter != DocumentFilter.original ||
        recipe.brightness != 0.0 ||
        recipe.contrast != 1.0;

    // Fast lightweight placeholder during route entrance (uses pre-cached 360px thumbnail, NEVER full 12MP file!)
    if (afterBytes == null) {
      _sharpPageId = null;
      final quickPicture = _buildQuickPicture(_controller.currentPage);
      return Container(
        width: double.infinity,
        height: double.infinity,
        decoration: BoxDecoration(
          color: pal.previewBackdrop,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: pal.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (quickPicture != null)
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: quickPicture,
                ),
              )
            else
              Positioned(
                bottom: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: pal.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: pal.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: pal.accent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Menyiapkan HD',
                        style: AppTheme.jakarta(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: pal.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final showSplit =
        _controller.compareModeEnabled && hasFilterDelta && beforeBytes != null;
    if (showSplit && _zoom.scale > 1.01) {
      _zoom.clear();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.maxHeight;
        final splitX = (maxW * _splitRatio).clamp(0.0, maxW);

        return GestureDetector(
          onDoubleTap: () {
            if (_zoom.scale > 1.05) {
              _zoom.reset();
            } else if (hasFilterDelta) {
              _controller.setCompareMode(!_controller.compareModeEnabled);
            }
          },
          child: Container(
            width: maxW,
            height: maxH,
            decoration: BoxDecoration(
              color: pal.previewBackdrop,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: pal.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (showSplit)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Image.memory(
                      afterBytes,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  )
                else
                  InteractiveViewer(
                    transformationController: _zoom.transform,
                    minScale: 1.0,
                    maxScale: 4.0,
                    panEnabled: _zoom.scale > 1.02,
                    onInteractionUpdate: (_) => _zoom.follow(),
                    onInteractionEnd: (_) => _zoom.settle(),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Image.memory(
                        afterBytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        // Decoding takes a few frames; keep the small picture up until then.
                        frameBuilder: (_, child, frame, _) {
                          final page = _controller.currentPage;
                          if (frame != null) _sharpPageId = page.id;
                          return _sharpPageId == page.id
                              ? child
                              : _buildQuickPicture(page) ?? child;
                        },
                      ),
                    ),
                  ),
                if (showSplit)
                  ClipRect(
                    clipper: _LeftSplitClipper(splitFraction: _splitRatio),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Image.memory(
                        beforeBytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                if (showSplit)
                  Positioned(
                    top: 12,
                    left: 12,
                    child: _CanvasBadgePill(pal: pal, label: 'Sebelum'),
                  )
                else if (_zoom.scale > 1.05)
                  Positioned(
                    top: 10,
                    left: 10,
                    child: GestureDetector(
                      onTap: _zoom.reset,
                      child: _CanvasBadgePill(
                        pal: pal,
                        label: '${_zoom.scale.toStringAsFixed(1)}x · Reset',
                        icon: LucideIcons.zoomIn,
                        active: true,
                      ),
                    ),
                  ),
                if (hasFilterDelta)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: GestureDetector(
                      onTap: () => _controller.setCompareMode(
                        !_controller.compareModeEnabled,
                      ),
                      child: _CanvasBadgePill(
                        pal: pal,
                        label: _controller.compareModeEnabled
                            ? '$activeFilterLabel · Tutup Banding'
                            : '$activeFilterLabel · Bandingkan',
                        icon: LucideIcons.columns2,
                        active: _controller.compareModeEnabled,
                      ),
                    ),
                  ),
                if (showSplit) ...[
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: (splitX - 1).clamp(0.0, maxW - 2),
                    child: IgnorePointer(
                      child: Container(width: 2, color: Colors.white),
                    ),
                  ),
                  Positioned(
                    top: (maxH / 2) - 24,
                    left: (splitX - 24).clamp(0.0, maxW - 48),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (details) {
                        final next = ((splitX + details.delta.dx) / maxW).clamp(
                          0.04,
                          0.96,
                        );
                        setState(() => _splitRatio = next);
                      },
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Container(
                            width: 46,
                            height: 34,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: AppColors.hair),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x40000000),
                                  blurRadius: 10,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  LucideIcons.chevronLeft,
                                  size: 14,
                                  color: AppColors.ink,
                                ),
                                Icon(
                                  LucideIcons.chevronRight,
                                  size: 14,
                                  color: AppColors.ink,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                if (_controller.isRenderingPreview)
                  Positioned(
                    bottom: 12,
                    right: 12,
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: pal.accent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LeftSplitClipper extends CustomClipper<Rect> {
  final double splitFraction;

  const _LeftSplitClipper({required this.splitFraction});

  @override
  Rect getClip(Size size) {
    return Rect.fromLTWH(
      0,
      0,
      (size.width * splitFraction).clamp(0.0, size.width),
      size.height,
    );
  }

  @override
  bool shouldReclip(covariant _LeftSplitClipper oldClipper) {
    return oldClipper.splitFraction != splitFraction;
  }
}

/// Lightweight high-contrast badge pill without GPU-heavy live BackdropFilter blur.
class _CanvasBadgePill extends StatelessWidget {
  final AppPalette pal;
  final String label;
  final IconData? icon;
  final bool active;

  const _CanvasBadgePill({
    required this.pal,
    required this.label,
    this.icon,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final bg = active ? pal.accent : pal.surface.withValues(alpha: 0.92);
    final fg = active ? Colors.white : pal.ink;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: active ? pal.accent : pal.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: AppTheme.jakarta(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
