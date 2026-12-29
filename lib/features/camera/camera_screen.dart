import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/page_direction.dart';
import '../../services/rust_imaging_service.dart';
import '../../src/rust/pipeline/recipe.dart';
import '../../widgets/unlock_document.dart';
import '../groups/people_scan.dart';
import '../groups/people_sheet.dart';
import 'camera_controller.dart';
import 'captured_page.dart';
import 'discard_dialog.dart';
import 'outline_layer.dart';
import 'page_viewer_screen.dart';

/// What the camera screen returns; null when the user leaves without pages.
sealed class CameraResult {
  const CameraResult();
}

class CameraPages extends CameraResult {
  final List<CapturedPage> pages;

  const CameraPages(this.pages);
}

/// The camera cannot run on this phone right now.
class CameraUnavailable extends CameraResult {
  final String reason;

  const CameraUnavailable(this.reason);
}

/// Scans several pages in a row with the Rust camera.
class CameraScreen extends StatefulWidget {
  final NativeScannerChannel channel;

  /// Closes by itself after this many pages, for example 1 to take a page again.
  final int? pageLimit;

  /// Scans one person after another. Everyone is saved from here, so no pages are returned.
  final PeopleScan? people;

  const CameraScreen({
    super.key,
    required this.channel,
    this.pageLimit,
    this.people,
  });

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _pal = AppPalette.dark;

  PeopleScan? get _people => widget.people;
  late final CameraController _camera;
  late final AnimationController _flash;
  int _shotsSeen = 0;
  Offset? _focusMark;
  bool _finishing = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _flash = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _camera = CameraController(widget.channel, pageLimit: widget.pageLimit)
      ..addListener(_onCameraChanged)
      ..onShotFailed = _showMessage
      ..open();
    _onPeopleChanged();
    _people?.addListener(_onPeopleChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _people?.removeListener(_onPeopleChanged);
    SystemChrome.setPreferredOrientations(const []);
    _camera
      ..removeListener(_onCameraChanged)
      ..dispose();
    _flash.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The permission dialog only makes the app inactive, so the camera stays open for it.
    if (state == AppLifecycleState.paused) {
      _camera.close();
    } else if (state == AppLifecycleState.resumed && !_leaving) {
      _camera.open();
    }
  }

  int _failuresSeen = 0;

  void _onPeopleChanged() {
    final people = _people;
    if (people == null) return;
    _camera.owner = people.owner;
    if (people.failed.length != _failuresSeen) {
      _failuresSeen = people.failed.length;
      _showMessage(
        '${people.failed.last} gagal disimpan. Fotonya tetap ada dan '
        'ditawarkan lagi saat aplikasi dibuka.',
      );
    }
  }

  /// Hands the pages of this person over, or only those before [before], and goes on.
  void _nextPerson({int? before}) {
    if (_finishing) return;
    HapticFeedback.heavyImpact();
    _people!.finishCurrent(_camera.takePages(before: before));
  }

  void _skipPerson() {
    HapticFeedback.selectionClick();
    _people!.markAbsent();
  }

  Future<void> _choosePerson() async {
    unawaited(_camera.setPaused(true));
    await showPeopleSheet(
      context,
      _people!,
      hasPages: _camera.pages.isNotEmpty || _camera.savingHere > 0,
      unlock: (person) async =>
          mounted && await unlockNamed(context, widget.channel, [person.name]),
    );
    if (mounted) unawaited(_camera.setPaused(false));
  }

  void _onCameraChanged() {
    if (_camera.shotsTaken != _shotsSeen) {
      _shotsSeen = _camera.shotsTaken;
      HapticFeedback.mediumImpact();
      _flash.reverse(from: 1);
    }
    if (_camera.isFull) _finish();
    final reason = _camera.unavailable;
    if (reason != null && !_leaving) {
      // Pages already taken are worth more than an error message.
      if (_camera.pages.isEmpty && !(_people?.hasWork ?? false)) {
        _leave(CameraUnavailable(reason));
      } else {
        _finish();
      }
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _leave(CameraResult? result) {
    if (_leaving || !mounted) return;
    setState(() => _leaving = true);
    Navigator.of(context).pop(result);
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    final pages = await _camera.finish();
    if (_people case final people?) {
      if (pages.isNotEmpty) people.finishCurrent(Future.value(pages));
      await people.done;
      return _leave(null);
    }
    _leave(pages.isEmpty ? null : CameraPages(pages));
  }

  Future<void> _confirmLeave() async {
    if (_finishing) return;
    if (_camera.pages.isEmpty && _camera.savingHere == 0) {
      return _people == null ? _leave(null) : _finish();
    }
    final discard = await confirmDiscardPages(
      context,
      count: _camera.pages.length,
      stayLabel: 'Lanjut memindai',
    );
    if (!discard || !mounted) return;
    setState(() => _finishing = true);
    final discarding = _camera.discard();
    if (_people case final people?) {
      await discarding;
      await people.done;
    }
    _leave(null);
  }

  void _focus(TapUpDetails tap, Size area) {
    setState(() => _focusMark = tap.localPosition);
    _camera.focusAt(
      Point2D(
        x: tap.localPosition.dx / area.width,
        y: tap.localPosition.dy / area.height,
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _focusMark = null);
    });
  }

  Future<void> _showPages() async {
    unawaited(_camera.setPaused(true));
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _pal.sheet,
      isScrollControlled: true,
      builder: (_) => _PagesSheet(
        camera: _camera,
        onSplit: _people == null ? null : (index) => _nextPerson(before: index),
      ),
    );
    if (mounted) unawaited(_camera.setPaused(false));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _leaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: _pal.systemOverlay,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: ListenableBuilder(
              listenable: Listenable.merge([_camera, _people]),
              builder: (context, _) => Column(
                children: [
                  _buildTopBar(),
                  if (_people case final people?) _buildPerson(people),
                  Expanded(child: Center(child: _buildPreview())),
                  _buildBottomBar(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Tutup',
            color: _pal.ink,
            icon: const Icon(LucideIcons.x),
            onPressed: _confirmLeave,
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_camera.hasTorch)
                  IconButton(
                    tooltip: _camera.torchOn
                        ? 'Matikan lampu'
                        : 'Nyalakan lampu',
                    color: _camera.torchOn ? AppColors.amber : _pal.ink,
                    icon: Icon(
                      _camera.torchOn ? LucideIcons.zap : LucideIcons.zapOff,
                    ),
                    onPressed: _camera.toggleTorch,
                  ),
                Flexible(
                  child: _Pill(
                    label: _camera.autoCapture ? 'Otomatis' : 'Manual',
                    background: _camera.autoCapture ? _pal.ink : _pal.track,
                    foreground: _camera.autoCapture ? _pal.canvas : _pal.ink,
                    onTap: _camera.toggleAutoCapture,
                  ),
                ),
                if (_people != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: _Pill(
                      label: _finishing ? 'Menyimpan' : 'Selesai',
                      background: _pal.track,
                      foreground: _pal.ink,
                      onTap: _finishing ? null : _finish,
                    ),
                  ),
                ],
                const SizedBox(width: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPerson(PeopleScan people) {
    final count = _camera.pages.length + _camera.savingHere;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: _finishing ? null : _choosePerson,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            people.current.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.jakarta(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: _pal.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          LucideIcons.chevronDown,
                          size: 18,
                          color: _pal.body,
                        ),
                      ],
                    ),
                    Text(
                      '${people.groupName} · ${people.scanned} orang '
                      'sudah discan',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.jakarta(
                        fontSize: 12.5,
                        color: _pal.body,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (count > 0)
            Text(
              '$count lembar',
              style: AppTheme.jakarta(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: _pal.ink,
                tabular: true,
              ),
            )
          else if (people.current.isListed && !people.current.isScanned)
            TextButton(
              onPressed: _finishing ? null : _skipPerson,
              style: TextButton.styleFrom(foregroundColor: _pal.ink),
              child: const Text('Tidak hadir'),
            ),
        ],
      ),
    );
  }

  Widget _buildPreview() {
    final preview = _camera.preview;
    if (preview == null) return const SizedBox.expand();
    return AspectRatio(
      aspectRatio: preview.aspectRatio,
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          onTapUp: (tap) => _focus(tap, box.biggest),
          child: Stack(
            fit: StackFit.expand,
            children: [
              RotatedBox(
                quarterTurns: preview.quarterTurns,
                child: Texture(textureId: preview.textureId),
              ),
              OutlineLayer(outline: _camera.outline),
              if (_focusMark case final mark?)
                Positioned(
                  left: mark.dx - 28,
                  top: mark.dy - 28,
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: Center(child: _buildNotice()),
              ),
              IgnorePointer(
                child: FadeTransition(
                  opacity: _flash,
                  child: const ColoredBox(color: Colors.black),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Sits on the preview, because the shutter must stay reachable.
  Widget _buildNotice() {
    if (_camera.flagged case final page?) {
      return _Pill(
        label: page.issue == PageIssue.blurry
            ? 'Foto buram. Hapus'
            : 'Mirip halaman sebelumnya. Hapus',
        background: _pal.ink,
        foreground: _pal.canvas,
        onTap: () => _camera.removePage(page),
      );
    }
    return ValueListenableBuilder(
      valueListenable: _camera.tooClose,
      builder: (_, tooClose, _) => tooClose
          ? _Pill(
              label: 'Tepi kertas belum terlihat, mundurkan sedikit',
              background: _pal.canvas,
              foreground: _pal.ink,
              onTap: null,
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _buildBottomBar() {
    final count = _camera.pages.length + _camera.savingHere;
    final people = _people;
    return SizedBox(
      height: 124,
      child: Row(
        children: [
          Expanded(child: Center(child: _buildLastPage(count))),
          Semantics(
            button: true,
            label: 'Ambil foto',
            child: GestureDetector(
              onTap: _camera.preview == null || _finishing
                  ? null
                  : _camera.capture,
              child: Container(
                width: 74,
                height: 74,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 3),
                ),
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
          if (people != null)
            Expanded(
              flex: 2,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _buildNextButton(people, isEnabled: count > 0),
              ),
            )
          else
            Expanded(
              child: Center(
                child: count == 0
                    ? null
                    : _Pill(
                        label: _finishing ? 'Menyimpan' : 'Selesai',
                        background: _pal.accent,
                        foreground: Colors.white,
                        onTap: _finishing ? null : _finish,
                      ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNextButton(PeopleScan people, {required bool isEnabled}) {
    return FilledButton(
      onPressed: isEnabled && !_finishing ? _nextPerson : null,
      style: FilledButton.styleFrom(
        backgroundColor: _pal.accent,
        foregroundColor: Colors.white,
        disabledBackgroundColor: _pal.track,
        disabledForegroundColor: _pal.body,
        minimumSize: const Size.fromHeight(74),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Orang berikutnya',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.jakarta(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          Text(
            people.nextName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.jakarta(fontSize: 12.5),
          ),
        ],
      ),
    );
  }

  Widget? _buildLastPage(int count) {
    if (count == 0) return null;
    final last = _camera.pages.isEmpty ? null : _camera.pages.last;
    return Semantics(
      button: true,
      label: '$count halaman, lihat',
      child: GestureDetector(
        onTap: _camera.pages.isEmpty ? null : _showPages,
        child: SizedBox(
          width: 60,
          height: 72,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (last != null) _PageImage(page: last, width: 52, height: 66),
              Align(
                alignment: Alignment.topRight,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 22),
                  height: 22,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: _pal.ink,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Center(
                    widthFactor: 1,
                    child: Text(
                      '$count',
                      style: AppTheme.jakarta(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _pal.canvas,
                      ),
                    ),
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

class _Pill extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback? onTap;

  const _Pill({
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 88),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.jakarta(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageImage extends StatelessWidget {
  final CapturedPage page;
  final double width;
  final double height;

  const _PageImage({
    required this.page,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final thumbnail = page.thumbnail;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.xs),
      child: thumbnail != null
          ? Image.memory(
              thumbnail,
              width: width,
              height: height,
              fit: BoxFit.cover,
              gaplessPlayback: true,
            )
          : Image.file(
              File(page.path),
              width: width,
              height: height,
              fit: BoxFit.cover,
              cacheWidth: 320,
            ),
    );
  }
}

/// Every page of this scan, to look at in full and to drop the bad ones.
class _PagesSheet extends StatelessWidget {
  final CameraController camera;

  /// Ends the current person before this page; null when no people are scanned.
  final void Function(int index)? onSplit;

  const _PagesSheet({required this.camera, required this.onSplit});

  void _remove(BuildContext context, CapturedPage page) {
    camera.removePage(page);
    if (camera.pages.isEmpty) Navigator.pop(context);
  }

  Future<void> _open(BuildContext context, int index) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PageViewerScreen(
          initialIndex: index,
          pages: () => camera.pages,
          changes: camera,
          imaging: RustImagingService(),
          onTurn: (page) => PageDirection.turn(page.path),
          onRemove: (page) async {
            if (context.mounted) _remove(context, page);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const pal = AppPalette.dark;
    return SafeArea(
      child: ListenableBuilder(
        listenable: camera,
        builder: (context, _) => SizedBox(
          height: onSplit == null ? 250 : 300,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(20),
            itemCount: camera.pages.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, index) {
              final page = camera.pages[index];
              return Column(
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Lihat halaman ${index + 1}',
                      child: GestureDetector(
                        onTap: () => _open(context, index),
                        child: _PageImage(page: page, width: 116, height: 150),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _remove(context, page),
                    child: Text(
                      'Hapus ${index + 1}',
                      style: AppTheme.jakarta(fontSize: 13, color: pal.danger),
                    ),
                  ),
                  if (onSplit case final split?)
                    TextButton(
                      onPressed: index == 0
                          ? null
                          : () {
                              split(index);
                              Navigator.pop(context);
                            },
                      child: Text(
                        index == 0 ? '' : 'Orang baru',
                        style: AppTheme.jakarta(fontSize: 13, color: pal.ink),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
