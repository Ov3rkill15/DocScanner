import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/scan_outlines.dart';
import '../crop/crop_screen.dart';
import 'camera_controller.dart';
import 'discard_dialog.dart';

/// Shows every page once scanning is done, so a wrong crop can be fixed by hand. Pages whose
/// outline is unsure are marked. Pops true to go on and null when the pages are discarded.
class ReviewScreen extends StatefulWidget {
  final List<CapturedPage> pages;
  final RustImagingService? imaging;

  const ReviewScreen({super.key, required this.pages, this.imaging});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  late final RustImagingService _imaging =
      widget.imaging ?? RustImagingService();
  late final List<CapturedPage> _pages = List.of(widget.pages);
  bool _leaving = false;

  Future<void> _adjust(int index) async {
    final page = _pages[index];
    final known = ScanOutlines.of(page.path);
    final result = await Navigator.of(context).push<CropScreenResult>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: page.path,
          initialQuad: known?.corners,
          initialRotationQuarters: known?.quarterTurns ?? 0,
          imagingService: _imaging,
        ),
      ),
    );
    if (result == null || !mounted) return;
    ScanOutlines.remember(
      page.path,
      result.cropQuad,
      quarterTurns: result.rotationQuarters,
    );
    setState(() => _pages[index] = page.checked(page.thumbnail));
    try {
      final thumbnail = await _imaging.renderPagePreview(
        PageEditRecipeExt.defaultsForSource(page.path),
        maxDimension: 480,
        jpegQuality: 80,
      );
      if (mounted) setState(() => _pages[index] = page.checked(thumbnail));
    } catch (e) {
      // The crop itself is kept; only the small picture stays the old one.
      debugPrint('ReviewScreen: $e');
    }
  }

  void _leave(bool? result) {
    if (_leaving) return;
    setState(() => _leaving = true);
    Navigator.of(context).pop(result);
  }

  Future<void> _confirmLeave() async {
    final discard = await confirmDiscardPages(
      context,
      count: _pages.length,
      stayLabel: 'Kembali',
    );
    if (discard && mounted) _leave(null);
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final doubtful = _pages.where((page) => page.doubtful).length;
    return PopScope(
      canPop: _leaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: pal.canvas,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  tooltip: 'Tutup',
                  color: pal.ink,
                  icon: const Icon(LucideIcons.x),
                  onPressed: _confirmLeave,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Periksa halaman',
                      style: AppTheme.jakarta(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: pal.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      doubtful == 0
                          ? 'Ketuk halaman kalau tepinya belum pas.'
                          : '$doubtful halaman perlu dicek. Ketuk untuk mengatur tepinya.',
                      style: AppTheme.jakarta(fontSize: 14, color: pal.body),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    childAspectRatio: 0.7,
                  ),
                  itemCount: _pages.length,
                  itemBuilder: (_, index) => _PageTile(
                    number: index + 1,
                    page: _pages[index],
                    onTap: () => _adjust(index),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: SizedBox(
                  height: 52,
                  child: FilledButton(
                    onPressed: () => _leave(true),
                    child: const Text('Lanjut'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PageTile extends StatelessWidget {
  final int number;
  final CapturedPage page;
  final VoidCallback onTap;

  const _PageTile({
    required this.number,
    required this.page,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final thumbnail = page.thumbnail;
    return Semantics(
      button: true,
      label: page.doubtful
          ? 'Halaman $number, tepi perlu dicek'
          : 'Halaman $number, atur tepi',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          children: [
            Expanded(
              child: Center(
                // The border keeps white paper apart from the light background.
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                    border: Border.all(
                      color: page.doubtful ? pal.amber : pal.handle,
                      width: page.doubtful ? 2 : 1,
                    ),
                  ),
                  child: thumbnail != null
                      ? Image.memory(
                          thumbnail,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                        )
                      : Image.file(
                          File(page.path),
                          fit: BoxFit.contain,
                          cacheWidth: 480,
                          errorBuilder: (_, _, _) => const SizedBox.expand(),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              page.doubtful ? '$number. Cek tepinya' : '$number',
              textAlign: TextAlign.center,
              style: AppTheme.jakarta(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: page.doubtful ? pal.ink : pal.body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
