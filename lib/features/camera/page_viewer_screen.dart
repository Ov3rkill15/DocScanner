import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/scan_session.dart';
import 'captured_page.dart';

/// What can be done with one page of a scan.
typedef PageAction = Future<void> Function(CapturedPage page);

/// Shows the scanned pages as they will be saved, cropped and straightened, one per screen.
class PageViewerScreen extends StatefulWidget {
  final int initialIndex;

  /// The pages as they are now; [changes] tells when to ask again.
  final List<CapturedPage> Function() pages;
  final Listenable changes;
  final RustImagingService imaging;

  /// Left out while scanning, when edges are not set yet and the camera is already open.
  final PageAction? onAdjust;
  final PageAction onTurn;
  final PageAction? onRetake;
  final PageAction onRemove;

  const PageViewerScreen({
    super.key,
    required this.initialIndex,
    required this.pages,
    required this.changes,
    required this.imaging,
    this.onAdjust,
    required this.onTurn,
    this.onRetake,
    required this.onRemove,
  });

  @override
  State<PageViewerScreen> createState() => _PageViewerScreenState();
}

class _PageViewerScreenState extends State<PageViewerScreen> {
  late final PageController _controller = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;
  bool _zoomed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _remove(CapturedPage page) async {
    // The last page ends the whole scan, which is asked about on the screen below.
    if (widget.pages().length == 1) Navigator.of(context).pop();
    await widget.onRemove(page);
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return ListenableBuilder(
      listenable: widget.changes,
      builder: (context, _) {
        final pages = widget.pages();
        if (pages.isEmpty) return ColoredBox(color: pal.canvas);
        final index = _index.clamp(0, pages.length - 1);
        final page = pages[index];
        final issue = page.issue;
        return Scaffold(
          backgroundColor: pal.canvas,
          // Kept out of the body so the undo message shows above the buttons.
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  if (widget.onAdjust case final act?)
                    _action(
                      pal.ink,
                      LucideIcons.crop,
                      'Atur tepi',
                      () => act(page),
                    ),
                  _action(
                    pal.ink,
                    LucideIcons.rotateCw,
                    'Putar',
                    () => widget.onTurn(page),
                  ),
                  if (widget.onRetake case final act?)
                    _action(
                      pal.ink,
                      LucideIcons.camera,
                      'Foto ulang',
                      () => act(page),
                    ),
                  _action(
                    pal.danger,
                    LucideIcons.trash2,
                    'Hapus',
                    () => _remove(page),
                  ),
                ],
              ),
            ),
          ),
          body: SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Kembali',
                      color: pal.ink,
                      icon: const Icon(LucideIcons.arrowLeft),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Text(
                      issue == null
                          ? 'Halaman ${index + 1} dari ${pages.length}'
                          : 'Halaman ${index + 1} dari ${pages.length}, '
                                '${issue.label.toLowerCase()}',
                      style: AppTheme.jakarta(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: pal.ink,
                      ),
                    ),
                  ],
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    physics: _zoomed
                        ? const NeverScrollableScrollPhysics()
                        : const PageScrollPhysics(),
                    itemCount: pages.length,
                    onPageChanged: (index) => setState(() => _index = index),
                    itemBuilder: (_, i) => _SharpPage(
                      // A new crop or direction needs a new picture.
                      key: ValueKey((
                        pages[i].path,
                        ScanSession.cropOf(pages[i].path),
                      )),
                      page: pages[i],
                      imaging: widget.imaging,
                      onZoomed: (zoomed) {
                        if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                      },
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

  Widget _action(Color color, IconData icon, String label, VoidCallback onTap) {
    return Expanded(
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: const Size(0, 60),
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
        onPressed: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              style: AppTheme.jakarta(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One page that can be zoomed. Its small picture shows until the sharp one is ready.
class _SharpPage extends StatefulWidget {
  final CapturedPage page;
  final RustImagingService imaging;
  final ValueChanged<bool> onZoomed;

  const _SharpPage({
    super.key,
    required this.page,
    required this.imaging,
    required this.onZoomed,
  });

  @override
  State<_SharpPage> createState() => _SharpPageState();
}

class _SharpPageState extends State<_SharpPage> {
  final TransformationController _zoom = TransformationController();
  Uint8List? _sharp;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_onZoom);
    _load();
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  void _onZoom() => widget.onZoomed(_zoom.value.getMaxScaleOnAxis() > 1.01);

  Future<void> _load() async {
    try {
      final picture = await widget.imaging.renderPagePreview(
        PageEditRecipeExt.defaultsForSource(widget.page.path),
        maxDimension: 1800,
        jpegQuality: 88,
      );
      if (mounted) setState(() => _sharp = picture);
    } catch (e) {
      // The small picture stays, so the page can still be judged.
      debugPrint('PageViewerScreen: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final picture = _sharp ?? widget.page.thumbnail;
    if (picture == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return InteractiveViewer(
      transformationController: _zoom,
      maxScale: 5,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox.expand(
          child: Image.memory(
            picture,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
        ),
      ),
    );
  }
}
