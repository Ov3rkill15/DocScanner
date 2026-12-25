import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/page_direction.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/scan_session.dart';
import '../crop/crop_screen.dart';
import 'camera_screen.dart';
import 'captured_page.dart';
import 'discard_dialog.dart';
import 'page_viewer_screen.dart';

enum _PageAction { outline, turn, retake, remove }

/// Shows every page once scanning is done, so a bad one can be fixed, taken again or dropped.
/// Pages that need a look are marked. Pops the pages to keep; null when all are discarded.
class ReviewScreen extends StatefulWidget {
  final List<CapturedPage> pages;
  final NativeScannerChannel channel;
  final RustImagingService? imaging;

  /// No more pages than this can be kept; null for no limit.
  final int? pageLimit;

  const ReviewScreen({
    super.key,
    required this.pages,
    required this.channel,
    this.imaging,
    this.pageLimit,
  });

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  late final RustImagingService _imaging =
      widget.imaging ?? RustImagingService();
  late final List<CapturedPage> _pages = List.of(widget.pages);

  /// Dropped pages, deleted on the way out so that dropping one can be undone until then.
  final List<CapturedPage> _dropped = [];
  bool _leaving = false;

  /// Waiting for the direction of the last pages before going on.
  bool _finishing = false;

  /// Tells the page viewer, which lies above this screen, that [_pages] changed.
  final ValueNotifier<int> _changes = ValueNotifier(0);
  late final StreamSubscription<String> _turned;

  @override
  void initState() {
    super.initState();
    _turned = PageDirection.turned.listen(_showSavedThumbnail);
    _addMissingThumbnails();
  }

  @override
  void dispose() {
    unawaited(_turned.cancel());
    _changes.dispose();
    super.dispose();
  }

  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _changes.value++;
  }

  /// By path, because a page is replaced when its picture changes.
  int _indexOf(CapturedPage page) =>
      _pages.indexWhere((p) => p.path == page.path);

  void _showSavedThumbnail(String path) {
    final thumbnail = ScanSession.thumbnailOf(path);
    final index = _pages.indexWhere((page) => page.path == path);
    if (index < 0 || thumbnail == null) return;
    _update(() => _pages[index] = _pages[index].withThumbnail(thumbnail));
  }

  Future<void> _addMissingThumbnails() async {
    for (final page in widget.pages.where((page) => page.thumbnail == null)) {
      await _refreshThumbnail(page.path);
      if (!mounted) return;
    }
  }

  Future<void> _refreshThumbnail(String path) async {
    try {
      final thumbnail = await _imaging.renderPagePreview(
        PageEditRecipeExt.defaultsForSource(path),
        maxDimension: 480,
        jpegQuality: 80,
      );
      ScanSession.setThumbnail(path, thumbnail);
      _showSavedThumbnail(path);
    } catch (e) {
      // The page itself is fine; only its small picture is missing or old.
      debugPrint('ReviewScreen: $e');
    }
  }

  Future<void> _adjust(CapturedPage page) async {
    final known = ScanSession.cropOf(page.path);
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
    ScanSession.remember(
      page.path,
      corners: result.cropQuad,
      quarterTurns: result.rotationQuarters,
    );
    final index = _indexOf(page);
    if (index >= 0) {
      _update(() => _pages[index] = _pages[index].withOutlineChecked());
    }
    await _refreshThumbnail(page.path);
  }

  Future<void> _turn(CapturedPage page) async {
    final known = ScanSession.cropOf(page.path);
    ScanSession.remember(
      page.path,
      corners: known?.corners ?? const [],
      quarterTurns: (known?.quarterTurns ?? 0) + 1,
      thumbnail: page.thumbnail,
    );
    _update(() {});
    await _refreshThumbnail(page.path);
  }

  Future<void> _turnAll() async {
    for (final page in List.of(_pages)) {
      await _turn(page);
      if (!mounted) return;
    }
  }

  Future<void> _open(CapturedPage page) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PageViewerScreen(
          initialIndex: _indexOf(page),
          pages: () => _pages,
          changes: _changes,
          imaging: _imaging,
          onAdjust: _adjust,
          onTurn: _turn,
          onRetake: _retake,
          onRemove: _remove,
        ),
      ),
    );
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    // The editor takes over the direction, so it has to be known by then. A page that takes
    // this long to read is left as it is.
    await PageDirection.settled.timeout(
      const Duration(seconds: 4),
      onTimeout: () {},
    );
    if (!mounted) return;
    // Something was opened meanwhile, such as the question before discarding; that goes first.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
      setState(() => _finishing = false);
      return;
    }
    _leave(_pages);
  }

  /// Opens the camera for more pages; empty when the user comes back without any.
  Future<List<CapturedPage>> _scan({int? limit}) async {
    final result = await Navigator.of(context).push<CameraResult>(
      MaterialPageRoute(
        builder: (_) => CameraScreen(channel: widget.channel, pageLimit: limit),
      ),
    );
    if (!mounted) return const [];
    switch (result) {
      case CameraPages(:final pages):
        return pages;
      case CameraUnavailable(:final reason):
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(reason)));
        return const [];
      case null:
        return const [];
    }
  }

  bool get _canAdd =>
      widget.pageLimit == null || _pages.length < widget.pageLimit!;

  Future<void> _addPages() async {
    final limit = widget.pageLimit;
    final pages = await _scan(
      limit: limit == null ? null : limit - _pages.length,
    );
    if (pages.isNotEmpty) _update(() => _pages.addAll(pages));
  }

  Future<void> _retake(CapturedPage page) async {
    final pages = await _scan(limit: 1);
    final index = _indexOf(page);
    if (!mounted || pages.isEmpty || index < 0) return;
    _update(() {
      _pages[index] = pages.first;
      // The camera may have caught one more before it closed.
      _dropped
        ..add(page)
        ..addAll(pages.skip(1));
    });
  }

  Future<void> _remove(CapturedPage page) async {
    if (_pages.length == 1) return _confirmLeave();
    final index = _indexOf(page);
    if (index < 0) return;
    _update(() {
      _pages.removeAt(index);
      _dropped.add(page);
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Halaman ${index + 1} dihapus'),
          persist: false,
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () {
              if (!mounted || _leaving || !_canAdd) return;
              if (!_dropped.remove(page)) return;
              _update(() => _pages.insert(index.clamp(0, _pages.length), page));
            },
          ),
        ),
      );
  }

  Future<void> _showActions(CapturedPage page) async {
    final pal = AppPalette.of(context);
    ListTile option(_PageAction action, IconData icon, String label) =>
        ListTile(
          leading: Icon(icon, size: 20, color: pal.ink),
          title: Text(
            label,
            style: AppTheme.jakarta(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: pal.ink,
            ),
          ),
          onTap: () => Navigator.pop(context, action),
        );
    final action = await showModalBottomSheet<_PageAction>(
      context: context,
      backgroundColor: pal.sheet,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              option(_PageAction.outline, LucideIcons.crop, 'Atur tepi'),
              option(_PageAction.turn, LucideIcons.rotateCw, 'Putar'),
              option(_PageAction.retake, LucideIcons.camera, 'Foto ulang'),
              option(_PageAction.remove, LucideIcons.trash2, 'Hapus halaman'),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _PageAction.outline:
        await _adjust(page);
      case _PageAction.turn:
        await _turn(page);
      case _PageAction.retake:
        await _retake(page);
      case _PageAction.remove:
        await _remove(page);
      case null:
    }
  }

  void _leave(List<CapturedPage>? result) {
    if (_leaving) return;
    setState(() => _leaving = true);
    ScanSession.release([
      for (final page in _dropped) page.path,
      if (result == null)
        for (final page in _pages) page.path,
    ]);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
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
    final marked = _pages.where((page) => page.issue != null).length;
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
              Row(
                children: [
                  IconButton(
                    tooltip: 'Tutup',
                    color: pal.ink,
                    icon: const Icon(LucideIcons.x),
                    onPressed: _confirmLeave,
                  ),
                  const Spacer(),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: pal.ink),
                    onPressed: _turnAll,
                    child: const Text('Putar semua'),
                  ),
                  const SizedBox(width: 8),
                ],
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
                      marked == 0
                          ? 'Ketuk halaman untuk melihatnya lebih besar.'
                          : '$marked halaman perlu dicek lagi.',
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
                    onTap: () => _open(_pages[index]),
                    onMore: () => _showActions(_pages[index]),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Row(
                  children: [
                    if (_canAdd) ...[
                      SizedBox(
                        height: 52,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            backgroundColor: pal.track,
                            foregroundColor: pal.ink,
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                          ),
                          onPressed: _addPages,
                          child: const Text('Tambah halaman'),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: SizedBox(
                        height: 52,
                        child: FilledButton(
                          onPressed: _finishing ? null : _finish,
                          child: Text(_finishing ? 'Merapikan arah' : 'Lanjut'),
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
    );
  }
}

class _PageTile extends StatelessWidget {
  final int number;
  final CapturedPage page;
  final VoidCallback onTap;
  final VoidCallback onMore;

  const _PageTile({
    required this.number,
    required this.page,
    required this.onTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final issue = page.issue;
    final thumbnail = page.thumbnail;
    return Column(
      children: [
        Expanded(
          child: Center(
            child: Semantics(
              button: true,
              label: 'Halaman $number, lihat',
              excludeSemantics: true,
              child: GestureDetector(
                onTap: onTap,
                // The border keeps white paper apart from the light background.
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                    border: Border.all(
                      color: issue != null ? pal.amber : pal.handle,
                      width: issue != null ? 2 : 1,
                    ),
                  ),
                  child: thumbnail != null
                      ? Image.memory(
                          thumbnail,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                        )
                      : const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: onTap,
                excludeFromSemantics: true,
                child: Text(
                  issue != null ? '$number. ${issue.label}' : '$number',
                  style: AppTheme.jakarta(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: issue != null ? pal.ink : pal.body,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Pilihan halaman $number',
              constraints: const BoxConstraints(minWidth: 40, minHeight: 44),
              icon: Icon(LucideIcons.ellipsis, size: 18, color: pal.body),
              onPressed: onMore,
            ),
          ],
        ),
      ],
    );
  }
}
