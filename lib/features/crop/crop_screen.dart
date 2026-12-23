import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../services/rust_imaging_service.dart';
import '../../src/rust/lib.dart';
import '../../src/rust/pipeline/recipe.dart';

class CropScreenResult {
  final Point2DArray4 cropQuad;
  final int rotationQuarters;

  const CropScreenResult({
    required this.cropQuad,
    required this.rotationQuarters,
  });
}

/// Screen 04: Potong & Luruskan (4-Point Perspective Crop + 2.5x Loupe + Auto-Detect).
/// Instant frame-0 node dragging via unified canvas gesture tracking and Light/Dark theme support.
class CropScreen extends StatefulWidget {
  final String imagePath;
  final Point2DArray4? initialQuad;
  final int initialRotationQuarters;
  final RustImagingService? imagingService;

  const CropScreen({
    super.key,
    required this.imagePath,
    this.initialQuad,
    this.initialRotationQuarters = 0,
    this.imagingService,
  });

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen>
    with SingleTickerProviderStateMixin {
  static const List<String> _cornerNames = [
    'Kiri atas',
    'Kanan atas',
    'Kanan bawah',
    'Kiri bawah',
  ];

  late final RustImagingService _imaging;
  late List<Offset> _corners;
  late int _quarters;

  Uint8List? _uncroppedPreviewBytes;
  Size _sourceIntrinsicSize = const Size(3, 4);
  bool _hasDimensions = false;
  bool _isDetecting = false;

  int _selectedCornerIndex = 0;
  int? _draggingCornerIndex;
  int? _draggingEdgeIndex;

  late final AnimationController _tweenController;
  List<Offset>? _tweenStart;
  List<Offset>? _tweenEnd;

  @override
  void initState() {
    super.initState();
    _imaging = widget.imagingService ?? RustImagingService();
    _quarters = widget.initialRotationQuarters % 4;
    if (widget.initialQuad != null) {
      var pts = widget.initialQuad!
          .map((p) => Offset(p.x.clamp(0.0, 1.0), p.y.clamp(0.0, 1.0)))
          .toList(growable: true);
      for (int q = 0; q < _quarters; q++) {
        pts = _rotatePointsClockwise(pts);
      }
      _corners = List<Offset>.of(pts);
    } else {
      _corners = _defaultInsetCorners();
    }

    _tweenController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    )..addListener(() {
        if (_tweenStart == null || _tweenEnd == null) return;
        final t = Curves.easeOutCubic.transform(_tweenController.value);
        setState(() {
          _corners = List<Offset>.generate(
            4,
            (i) => Offset.lerp(_tweenStart![i], _tweenEnd![i], t)!,
          );
        });
      });

    _loadDimensionsAndPreview();
  }

  @override
  void dispose() {
    _tweenController.dispose();
    super.dispose();
  }

  /// Always returns a fresh, mutable growable list so frame-0 dragging never mutates a const list.
  List<Offset> _defaultInsetCorners() => <Offset>[
        const Offset(0.04, 0.04),
        const Offset(0.96, 0.04),
        const Offset(0.96, 0.96),
        const Offset(0.04, 0.96),
      ];

  List<Offset> _rotatePointsClockwise(List<Offset> pts) {
    final mapped = pts.map((p) => Offset(1.0 - p.dy, p.dx)).toList();
    return <Offset>[mapped[3], mapped[0], mapped[1], mapped[2]];
  }

  List<Offset> _rotatePointsCounterClockwise(List<Offset> pts) {
    final reordered = <Offset>[pts[1], pts[2], pts[3], pts[0]];
    return reordered.map((p) => Offset(p.dy, 1.0 - p.dx)).toList();
  }

  Future<void> _loadDimensionsAndPreview() async {
    // 1. Fast header-only dimension read (< 1 ms) so nodes are positioned and draggable immediately!
    try {
      final (rawW, rawH) = await _imaging.getImageDimensions(widget.imagePath);
      if (mounted && rawW > 0 && rawH > 0) {
        final oddQuarter = (_quarters % 2) == 1;
        final w = oddQuarter ? rawH.toDouble() : rawW.toDouble();
        final h = oddQuarter ? rawW.toDouble() : rawH.toDouble();
        setState(() {
          _sourceIntrinsicSize = Size(w, h);
          _hasDimensions = true;
        });
      }
    } catch (_) {}

    // 2. Render upright rotation-adjusted uncropped preview via Rust
    try {
      final recipe = PageEditRecipe(
        sourcePath: widget.imagePath,
        cropQuad: null,
        rotationQuarters: _quarters,
        fineAngleDeg: 0.0,
        filter: DocumentFilter.original,
        brightness: 0.0,
        contrast: 1.0,
        signatures: const [],
      );
      final bytes = await _imaging.renderPagePreview(
        recipe,
        maxDimension: 1120,
        jpegQuality: 84,
      );
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final imgSize = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();

      if (!mounted) return;
      setState(() {
        _uncroppedPreviewBytes = bytes;
        _sourceIntrinsicSize = imgSize;
        _hasDimensions = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _hasDimensions = true);
    }
  }

  void _animateToCorners(List<Offset> target) {
    final disableMotion = MediaQuery.of(context).disableAnimations;
    if (disableMotion) {
      setState(() => _corners = List<Offset>.of(target));
      return;
    }
    _tweenStart = List<Offset>.of(_corners);
    _tweenEnd = List<Offset>.of(target);
    _tweenController.forward(from: 0.0);
  }

  void _handleRotate90() {
    setState(() {
      _quarters = (_quarters + 1) % 4;
      _corners = _rotatePointsClockwise(_corners);
      _sourceIntrinsicSize = Size(
        _sourceIntrinsicSize.height,
        _sourceIntrinsicSize.width,
      );
      _uncroppedPreviewBytes = null;
    });
    _loadDimensionsAndPreview();
  }

  Future<void> _handleAutoDetect() async {
    if (_isDetecting) return;
    setState(() => _isDetecting = true);
    try {
      final detected = await _imaging.detectDocumentQuad(widget.imagePath);
      if (detected.length == 4 && mounted) {
        var pts = detected
            .map((p) => Offset(p.x.clamp(0.0, 1.0), p.y.clamp(0.0, 1.0)))
            .toList();
        for (int q = 0; q < _quarters; q++) {
          pts = _rotatePointsClockwise(pts);
        }
        _animateToCorners(pts);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deteksi otomatis gagal: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isDetecting = false);
    }
  }

  bool get _isQuadValidAndAligned {
    double area2 = 0;
    double sign = 0;
    for (int i = 0; i < 4; i++) {
      final p0 = _corners[i];
      final p1 = _corners[(i + 1) % 4];
      final p2 = _corners[(i + 2) % 4];
      area2 += p0.dx * p1.dy - p1.dx * p0.dy;
      final cross =
          (p1.dx - p0.dx) * (p2.dy - p1.dy) - (p1.dy - p0.dy) * (p2.dx - p1.dx);
      if (cross.abs() < 1e-4) return false;
      if (sign == 0) {
        sign = cross.sign;
      } else if (cross.sign != sign) {
        return false;
      }
    }
    return (area2.abs() * 0.5) >= 0.08;
  }

  void _handleApply() {
    if (!_isQuadValidAndAligned) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Area potong menyilang atau terlalu kecil. Sesuaikan ke-4 sudut.',
          ),
          backgroundColor: AppColors.crimson,
        ),
      );
      return;
    }

    var srcPts = List<Offset>.of(_corners);
    for (int q = 0; q < _quarters; q++) {
      srcPts = _rotatePointsCounterClockwise(srcPts);
    }

    final quad = makeQuadFromList([
      for (final pt in srcPts)
        Point2D(
          x: pt.dx.clamp(0.0, 1.0),
          y: pt.dy.clamp(0.0, 1.0),
        ),
    ]);

    Navigator.pop(
      context,
      CropScreenResult(
        cropQuad: quad,
        rotationQuarters: _quarters,
      ),
    );
  }

  Rect _computeContainedImageRect(Size box) {
    if (box.width <= 0 || box.height <= 0) return Rect.zero;
    final srcAspect = _sourceIntrinsicSize.width /
        math.max(1.0, _sourceIntrinsicSize.height);
    final boxAspect = box.width / box.height;
    double drawW;
    double drawH;
    if (srcAspect > boxAspect) {
      drawW = box.width;
      drawH = drawW / srcAspect;
    } else {
      drawH = box.height;
      drawW = drawH * srcAspect;
    }
    final left = (box.width - drawW) * 0.5;
    final top = (box.height - drawH) * 0.5;
    return Rect.fromLTWH(left, top, drawW, drawH);
  }

  /// Selects the closest corner or edge midpoint on initial touch so dragging works on the very first touch.
  void _beginCanvasDrag(Offset localPos, Rect imageRect) {
    if (imageRect.width <= 0 || imageRect.height <= 0) return;
    _tweenController.stop();

    final screenCorners = List<Offset>.generate(
      4,
      (i) => Offset(
        imageRect.left + _corners[i].dx * imageRect.width,
        imageRect.top + _corners[i].dy * imageRect.height,
      ),
    );

    // 1. Check corners first (generous 48dp touch radius)
    int? bestCorner;
    double bestCornerDist = 48.0;
    for (int i = 0; i < 4; i++) {
      final d = (screenCorners[i] - localPos).distance;
      if (d <= bestCornerDist) {
        bestCornerDist = d;
        bestCorner = i;
      }
    }

    if (bestCorner != null) {
      setState(() {
        _selectedCornerIndex = bestCorner!;
        _draggingCornerIndex = bestCorner;
        _draggingEdgeIndex = null;
      });
      return;
    }

    // 2. Check edge midpoints & edge segments (42dp radius to midpoint, or 26dp to segment)
    int? bestEdge;
    double bestEdgeDist = 42.0;
    for (int e = 0; e < 4; e++) {
      final a = screenCorners[e];
      final b = screenCorners[(e + 1) % 4];
      final mid = Offset.lerp(a, b, 0.5)!;
      final dMid = (mid - localPos).distance;
      final dSeg = _distanceToSegment(localPos, a, b);
      final score = math.min(dMid, dSeg <= 26.0 ? dSeg + 6.0 : 9999.0);
      if (score <= bestEdgeDist) {
        bestEdgeDist = score;
        bestEdge = e;
      }
    }

    if (bestEdge != null) {
      setState(() {
        _selectedCornerIndex = bestEdge!;
        _draggingEdgeIndex = bestEdge;
        _draggingCornerIndex = null;
      });
      return;
    }

    // 3. Fallback: snap selection to closest corner within 115dp so one-handed thumb drags always grab cleanly
    int? nearCorner;
    double nearDist = 115.0;
    for (int i = 0; i < 4; i++) {
      final d = (screenCorners[i] - localPos).distance;
      if (d <= nearDist) {
        nearDist = d;
        nearCorner = i;
      }
    }
    if (nearCorner != null) {
      setState(() {
        _selectedCornerIndex = nearCorner!;
        _draggingCornerIndex = nearCorner;
        _draggingEdgeIndex = null;
      });
    }
  }

  double _distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 <= 1e-6) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2)
        .clamp(0.0, 1.0);
    final proj = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
    return (p - proj).distance;
  }

  void _updateCanvasDrag(Offset delta, Rect imageRect) {
    if (imageRect.width <= 0 || imageRect.height <= 0) return;
    if (_draggingCornerIndex == null && _draggingEdgeIndex == null) return;

    final dx = delta.dx / imageRect.width;
    final dy = delta.dy / imageRect.height;

    setState(() {
      if (_draggingCornerIndex != null) {
        final idx = _draggingCornerIndex!;
        _corners[idx] = Offset(
          (_corners[idx].dx + dx).clamp(0.0, 1.0),
          (_corners[idx].dy + dy).clamp(0.0, 1.0),
        );
      } else if (_draggingEdgeIndex != null) {
        final i0 = _draggingEdgeIndex!;
        final i1 = (i0 + 1) % 4;
        _corners[i0] = Offset(
          (_corners[i0].dx + dx).clamp(0.0, 1.0),
          (_corners[i0].dy + dy).clamp(0.0, 1.0),
        );
        _corners[i1] = Offset(
          (_corners[i1].dx + dx).clamp(0.0, 1.0),
          (_corners[i1].dy + dy).clamp(0.0, 1.0),
        );
      }
    });
  }

  void _endCanvasDrag() {
    if (_draggingCornerIndex != null || _draggingEdgeIndex != null) {
      setState(() {
        _draggingCornerIndex = null;
        _draggingEdgeIndex = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final activeIdx = _draggingCornerIndex ?? _selectedCornerIndex;
    final activePt = _corners[activeIdx];
    final coordX = (activePt.dx * _sourceIntrinsicSize.width).round();
    final coordY = (activePt.dy * _sourceIntrinsicSize.height).round();
    final aligned = _isQuadValidAndAligned;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pal.systemOverlay,
      child: Scaffold(
        backgroundColor: pal.canvas,
        body: SafeArea(
          child: Column(
            children: [
              // Top Header
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      tooltip: 'Batal',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      icon: Icon(
                        LucideIcons.x,
                        color: pal.ink,
                        size: 22,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            'Potong & Luruskan',
                            style: AppTheme.jakarta(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: pal.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Seret sudut atau sisi ke tepi kertas',
                            style: AppTheme.jakarta(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: pal.body,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _handleRotate90,
                      tooltip: 'Putar 90 derajat',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      icon: Icon(
                        LucideIcons.rotateCw,
                        color: pal.ink,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),

              // Main Interactive Crop Canvas
              Expanded(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Container(
                    decoration: BoxDecoration(
                      color: pal.previewBackdrop,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: pal.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final canvasSize = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        final paddedSize = Size(
                          math.max(40, canvasSize.width - 32),
                          math.max(40, canvasSize.height - 32),
                        );
                        final innerRect =
                            _computeContainedImageRect(paddedSize)
                                .shift(const Offset(16, 16));

                        final canInteract = innerRect.width > 0 &&
                            (_hasDimensions ||
                                _uncroppedPreviewBytes != null ||
                                File(widget.imagePath).existsSync());

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanDown: canInteract
                              ? (d) => _beginCanvasDrag(
                                    d.localPosition,
                                    innerRect,
                                  )
                              : null,
                          onPanStart: canInteract
                              ? (d) {
                                  if (_draggingCornerIndex == null &&
                                      _draggingEdgeIndex == null) {
                                    _beginCanvasDrag(
                                      d.localPosition,
                                      innerRect,
                                    );
                                  }
                                }
                              : null,
                          onPanUpdate: canInteract
                              ? (d) => _updateCanvasDrag(d.delta, innerRect)
                              : null,
                          onPanEnd: canInteract ? (_) => _endCanvasDrag() : null,
                          onPanCancel: canInteract ? _endCanvasDrag : null,
                          child: RepaintBoundary(
                            child: Stack(
                              clipBehavior: Clip.hardEdge,
                              children: [
                                if (canInteract)
                                  Positioned.fromRect(
                                    rect: innerRect,
                                    child: _buildPreviewImageWidget(pal),
                                  )
                                else
                                  Center(
                                    child: CircularProgressIndicator(
                                      color: pal.sage,
                                    ),
                                  ),

                                if (canInteract)
                                  Positioned.fill(
                                    child: CustomPaint(
                                      painter: _PerspectiveQuadPainter(
                                        imageRect: innerRect,
                                        corners: _corners,
                                        activeCornerIndex: _draggingCornerIndex,
                                        activeEdgeIndex: _draggingEdgeIndex,
                                        scrimColor: Colors.black.withValues(
                                          alpha: pal.isDark ? 0.58 : 0.42,
                                        ),
                                      ),
                                    ),
                                  ),

                                if (canInteract &&
                                    (_draggingCornerIndex != null ||
                                        _draggingEdgeIndex != null))
                                  _buildMagnifierLoupe(
                                    canvasSize,
                                    innerRect,
                                    pal,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),

              // Status Pills Row
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: pal.surface,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: pal.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: pal.sage,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                '${_cornerNames[activeIdx]} ($coordX, $coordY)',
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.jakarta(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: pal.ink,
                                  tabular: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: aligned
                            ? pal.sage.withValues(alpha: 0.16)
                            : pal.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: aligned
                              ? pal.sage.withValues(alpha: 0.45)
                              : pal.border,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (aligned) ...[
                            Icon(
                              LucideIcons.check,
                              size: 14,
                              color: pal.sageSoftText,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            aligned ? 'Tepi presisi' : 'Belum pas tepi',
                            style: AppTheme.jakarta(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: aligned ? pal.sageSoftText : pal.body,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Bottom Action Bar (h=56)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                child: SizedBox(
                  height: 56,
                  child: Row(
                    children: [
                      SizedBox(
                        height: 50,
                        child: OutlinedButton.icon(
                          onPressed: () =>
                              _animateToCorners(_defaultInsetCorners()),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: pal.ink,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                          icon: Icon(
                            LucideIcons.refreshCcw,
                            size: 16,
                            color: pal.ink,
                          ),
                          label: Text(
                            'Reset',
                            style: AppTheme.jakarta(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 50,
                        child: OutlinedButton.icon(
                          onPressed: _isDetecting ? null : _handleAutoDetect,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: pal.ink,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                          icon: _isDetecting
                              ? SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: pal.amber,
                                  ),
                                )
                              : Icon(
                                  LucideIcons.scan,
                                  size: 16,
                                  color: pal.ink,
                                ),
                          label: Text(
                            'Auto-Detect',
                            style: AppTheme.jakarta(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 50,
                          child: FilledButton(
                            onPressed: _handleApply,
                            style: FilledButton.styleFrom(
                              backgroundColor: pal.sage,
                              foregroundColor: Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            child: Text(
                              'Terapkan',
                              style: AppTheme.jakarta(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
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
      ),
    );
  }

  Widget _buildPreviewImageWidget(AppPalette pal) {
    if (_uncroppedPreviewBytes != null) {
      return Image.memory(
        _uncroppedPreviewBytes!,
        fit: BoxFit.fill,
        gaplessPlayback: true,
      );
    }
    final file = File(widget.imagePath);
    if (file.existsSync()) {
      return RotatedBox(
        quarterTurns: _quarters,
        child: Image.file(
          file,
          fit: BoxFit.fill,
          cacheWidth: 900,
        ),
      );
    }
    return Container(color: pal.surface);
  }

  Widget _buildMagnifierLoupe(
    Size canvasSize,
    Rect imageRect,
    AppPalette pal,
  ) {
    const double radius = 54.0;
    const double diameter = radius * 2;
    const double zoom = 2.5;

    final Offset normFocus;
    if (_draggingCornerIndex != null) {
      normFocus = _corners[_draggingCornerIndex!];
    } else {
      final e = _draggingEdgeIndex!;
      normFocus = Offset.lerp(_corners[e], _corners[(e + 1) % 4], 0.5)!;
    }

    final hx = imageRect.left + normFocus.dx * imageRect.width;
    final hy = imageRect.top + normFocus.dy * imageRect.height;

    final offsetX = hx < canvasSize.width * 0.5 ? 92.0 : -92.0;
    final offsetY = hy < canvasSize.height * 0.5 ? 104.0 : -104.0;

    final loupeCenterX =
        (hx + offsetX).clamp(radius + 8.0, canvasSize.width - radius - 8.0);
    final loupeCenterY =
        (hy + offsetY).clamp(radius + 8.0, canvasSize.height - radius - 16.0);

    final relX = normFocus.dx * imageRect.width;
    final relY = normFocus.dy * imageRect.height;

    return Positioned(
      left: loupeCenterX - radius,
      top: loupeCenterY - radius,
      width: diameter,
      height: diameter + 14,
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            Container(
              width: diameter,
              height: diameter,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: pal.surface,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: ClipOval(
                child: Stack(
                  children: [
                    Positioned(
                      left: radius - relX * zoom,
                      top: radius - relY * zoom,
                      width: imageRect.width * zoom,
                      height: imageRect.height * zoom,
                      child: _buildPreviewImageWidget(pal),
                    ),
                    const Positioned.fill(
                      child: CustomPaint(painter: _LoupeCrosshairPainter()),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.ink,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white24),
                ),
                child: Text(
                  '2.5x',
                  style: AppTheme.jakarta(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    tabular: true,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoupeCrosshairPainter extends CustomPainter {
  const _LoupeCrosshairPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    const arm = 14.0;

    final outerPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.80)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    final innerPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(Offset(cx - arm, cy), Offset(cx + arm, cy), outerPaint);
    canvas.drawLine(Offset(cx, cy - arm), Offset(cx, cy + arm), outerPaint);
    canvas.drawLine(Offset(cx - arm, cy), Offset(cx + arm, cy), innerPaint);
    canvas.drawLine(Offset(cx, cy - arm), Offset(cx, cy + arm), innerPaint);

    canvas.drawCircle(
      Offset(cx, cy),
      2.8,
      Paint()..color = AppColors.sage,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PerspectiveQuadPainter extends CustomPainter {
  final Rect imageRect;
  final List<Offset> corners;
  final int? activeCornerIndex;
  final int? activeEdgeIndex;
  final Color scrimColor;

  const _PerspectiveQuadPainter({
    required this.imageRect,
    required this.corners,
    required this.activeCornerIndex,
    required this.activeEdgeIndex,
    required this.scrimColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final pts = corners
        .map(
          (c) => Offset(
            imageRect.left + c.dx * imageRect.width,
            imageRect.top + c.dy * imageRect.height,
          ),
        )
        .toList();

    final quadPath = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    final dimPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addPath(quadPath, Offset.zero);
    canvas.drawPath(dimPath, Paint()..color = scrimColor);

    final guidePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.38)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    for (int step = 1; step <= 2; step++) {
      final t = step / 3.0;
      final left = Offset.lerp(pts[0], pts[3], t)!;
      final right = Offset.lerp(pts[1], pts[2], t)!;
      canvas.drawLine(left, right, guidePaint);

      final top = Offset.lerp(pts[0], pts[1], t)!;
      final bottom = Offset.lerp(pts[3], pts[2], t)!;
      canvas.drawLine(top, bottom, guidePaint);
    }

    final borderPaint = Paint()
      ..color = AppColors.sage
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(quadPath, borderPaint);

    // 4 Edge-midpoint capsule handles
    for (int e = 0; e < 4; e++) {
      final p0 = pts[e];
      final p1 = pts[(e + 1) % 4];
      final mid = Offset.lerp(p0, p1, 0.5)!;
      final angle = math.atan2(p1.dy - p0.dy, p1.dx - p0.dx);
      final isEdgeActive = activeEdgeIndex == e;

      canvas.save();
      canvas.translate(mid.dx, mid.dy);
      canvas.rotate(angle);
      final rrect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: 26, height: 8),
        const Radius.circular(999),
      );
      canvas.drawRRect(
        rrect,
        Paint()..color = isEdgeActive ? AppColors.sage : Colors.white,
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = isEdgeActive ? Colors.white : AppColors.sage
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
      canvas.restore();
    }

    // 4 Corner circular handles
    for (int i = 0; i < 4; i++) {
      final p = pts[i];
      final isActive = activeCornerIndex == i;
      if (isActive) {
        canvas.drawCircle(
          p,
          20,
          Paint()..color = AppColors.sage.withValues(alpha: 0.28),
        );
        canvas.drawCircle(p, 13, Paint()..color = AppColors.sage);
        canvas.drawCircle(
          p,
          13,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.0,
        );
      } else {
        canvas.drawCircle(p, 12, Paint()..color = Colors.white);
        canvas.drawCircle(
          p,
          12,
          Paint()
            ..color = AppColors.sage
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.0,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PerspectiveQuadPainter oldDelegate) => true;
}
