import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/ocr_service.dart';
import '../../services/rust_imaging_service.dart';
import '../../src/rust/pipeline/recipe.dart';
import '../signature/signature_actions_sheet.dart';
import '../signature/signature_screen.dart';

enum InspectorTab { ocr, sign }

class InspectorResult {
  final OcrResult? updatedOcr;
  final List<SignaturePlacement> updatedSignatures;

  const InspectorResult({
    required this.updatedOcr,
    required this.updatedSignatures,
  });
}

/// Screen 05: Inspektur OCR & Tanda Tangan — respects Light & Dark theme with crisp contrast.
class InspectorScreen extends StatefulWidget {
  final PageEditRecipe recipe;
  final OcrResult? initialOcr;
  final InspectorTab initialTab;
  final RustImagingService? imagingService;
  final OcrService? ocrService;
  final FileService? fileService;

  const InspectorScreen({
    super.key,
    required this.recipe,
    this.initialOcr,
    this.initialTab = InspectorTab.ocr,
    this.imagingService,
    this.ocrService,
    this.fileService,
  });

  @override
  State<InspectorScreen> createState() => _InspectorScreenState();
}

class _InspectorScreenState extends State<InspectorScreen> {
  static const List<Color> _inkColors = [
    AppColors.penBlack,
    AppColors.penBlue,
    AppColors.penSage,
    AppColors.penBrown,
  ];

  late final RustImagingService _imaging;
  late final OcrService _ocrService;
  late final FileService _fileService;

  late InspectorTab _activeTab;
  Uint8List? _cleanPageBytes;
  Size _pageIntrinsicSize = const Size(240, 340);
  bool _isLoadingPage = true;

  // OCR state
  OcrResult? _ocrResult;
  bool _isRunningOcr = false;
  int? _selectedBlockIndex;
  bool _showOcrSearch = false;
  String _ocrQuery = '';
  bool _copiedFeedback = false;
  final TextEditingController _ocrSearchController = TextEditingController();
  final ScrollController _ocrScrollController = ScrollController();

  // Signature state
  List<File> _savedSignatures = [];
  late List<SignaturePlacement> _placements;
  SignaturePlacement? _draftPlacement;
  Color _selectedInkColor = AppColors.penBlack;
  double _strokeWidthPx = 2.4;

  @override
  void initState() {
    super.initState();
    _imaging = widget.imagingService ?? RustImagingService();
    _ocrService = widget.ocrService ?? OcrService();
    _fileService = widget.fileService ?? FileService();

    _activeTab = widget.initialTab;
    _ocrResult = widget.initialOcr;
    _placements = List<SignaturePlacement>.from(widget.recipe.signatures);
    if (_placements.isNotEmpty) {
      _draftPlacement = _placements.last;
      if (_draftPlacement!.tintArgb != null) {
        _selectedInkColor = Color(_draftPlacement!.tintArgb!);
      }
    }

    _loadCleanPagePreview();
    _loadSavedSignatures();
    if (_activeTab == InspectorTab.ocr && _ocrResult == null) {
      _runOcr();
    }
  }

  @override
  void dispose() {
    _ocrSearchController.dispose();
    _ocrScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadCleanPagePreview() async {
    setState(() => _isLoadingPage = true);
    try {
      final cleanRecipe = widget.recipe.copyWith(signatures: const []);
      final bytes = await _imaging.renderPagePreview(
        cleanRecipe,
        maxDimension: 1080,
        jpegQuality: 84,
      );
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final size = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();

      if (!mounted) return;
      setState(() {
        _cleanPageBytes = bytes;
        _pageIntrinsicSize = size;
        _isLoadingPage = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoadingPage = false);
    }
  }

  Future<void> _loadSavedSignatures() async {
    final files = await _fileService.listSignatures();

    if (!mounted) return;
    setState(() {
      _savedSignatures = files;
      if (_draftPlacement == null && files.isNotEmpty) {
        _selectSignatureFile(files.first.path);
      }
    });
  }

  void _selectSignatureFile(String pngPath) {
    setState(() {
      _draftPlacement = SignaturePlacement(
        id: _draftPlacement?.id ?? const Uuid().v4(),
        signaturePngPath: pngPath,
        centerX: _draftPlacement?.centerX ?? 0.65,
        centerY: _draftPlacement?.centerY ?? 0.78,
        widthRatio: _draftPlacement?.widthRatio ?? 0.34,
        rotationDeg: _draftPlacement?.rotationDeg ?? 0.0,
        tintArgb: _selectedInkColor.toARGB32(),
        opacity: 1.0,
      );
    });
  }

  Future<void> _runOcr() async {
    if (_isRunningOcr) return;
    setState(() => _isRunningOcr = true);
    try {
      final result = await _ocrService.recognizeRecipe(widget.recipe);
      if (!mounted) return;
      setState(() {
        _ocrResult = result;
        _selectedBlockIndex = result.blocks.isNotEmpty ? 0 : null;
        _isRunningOcr = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isRunningOcr = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal mengekstrak teks OCR: $e'),
          backgroundColor: AppColors.crimson,
        ),
      );
    }
  }

  Future<void> _openDrawingPad() async {
    final newPath = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => SignatureScreen(
          initialColor: _selectedInkColor,
          initialStrokeWidth: _strokeWidthPx,
          fileService: _fileService,
        ),
      ),
    );
    if (newPath != null && mounted) {
      await _loadSavedSignatures();
      _selectSignatureFile(newPath);
    }
  }

  Future<void> _openSignatureActions(String pngPath) async {
    final deleted = await showSignatureActionsSheet(
      context,
      file: File(pngPath),
      fileService: _fileService,
      usedOnCurrentPage: _placements.any((s) => s.signaturePngPath == pngPath),
    );
    if (!deleted || !mounted) return;
    if (_draftPlacement?.signaturePngPath == pngPath) {
      setState(() => _draftPlacement = null);
    }
    await _loadSavedSignatures();
  }

  void _commitAndPop({List<SignaturePlacement>? overrideSignatures}) {
    Navigator.pop(
      context,
      InspectorResult(
        updatedOcr: _ocrResult,
        updatedSignatures: overrideSignatures ?? _placements,
      ),
    );
  }

  void _handlePlaceSignature() {
    if (_draftPlacement == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pilih atau buat tanda tangan terlebih dahulu'),
        ),
      );
      return;
    }
    final nextList = List<SignaturePlacement>.from(_placements);
    final existingIdx = nextList.indexWhere((s) => s.id == _draftPlacement!.id);
    if (existingIdx >= 0) {
      nextList[existingIdx] = _draftPlacement!;
    } else {
      nextList.add(_draftPlacement!);
    }
    _commitAndPop(overrideSignatures: nextList);
  }

  Future<void> _copyAllOcr() async {
    final text = _ocrResult?.fullText.trim() ?? '';
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copiedFeedback = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedFeedback = false);
    });
  }

  Future<void> _editOcrBlock(int blockIdx, OcrBlock block) async {
    final pal = AppPalette.of(context);
    final ctrl = TextEditingController(text: block.text);
    final edited = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: Text(
          'Edit Blok ${blockIdx + 1}',
          style: AppTheme.jakarta(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            color: pal.ink,
          ),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          minLines: 2,
          maxLines: 8,
          style: AppTheme.jakarta(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: pal.ink,
            height: 1.45,
          ),
          decoration: const InputDecoration(
            hintText: 'Koreksi teks hasil OCR...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            style: FilledButton.styleFrom(backgroundColor: pal.sage),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );

    if (edited != null && mounted && _ocrResult != null) {
      setState(() {
        _ocrResult = _ocrResult!.withUpdatedBlockText(blockIdx, edited);
      });
    }
  }

  Future<void> _exportOcrTxt() async {
    final text = _ocrResult?.fullText.trim() ?? '';
    if (text.isEmpty) return;
    try {
      final tmpDir = await getTemporaryDirectory();
      final fileName =
          'OCR_${DateFormat('ddMMM_HHmmss').format(DateTime.now())}.txt';
      final tmpFile = File(p.join(tmpDir.path, fileName));
      await tmpFile.writeAsString(text, flush: true);

      final dest = await NativeScannerChannel().saveToDownloads(
        sourcePath: tmpFile.path,
        fileName: fileName,
        mimeType: 'text/plain',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.sage,
          persist: false,
          action: SnackBarAction(
            label: 'Bagikan',
            textColor: Colors.white,
            onPressed: () {
              SharePlus.instance.share(
                ShareParams(files: [XFile(tmpFile.path)]),
              );
            },
          ),
          content: Text(
            'Teks OCR disimpan ke $dest',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text('Gagal ekspor .txt: $e'),
        ),
      );
    }
  }

  Rect _computePreviewRect(Size box) {
    final aspect =
        _pageIntrinsicSize.width / math.max(1.0, _pageIntrinsicSize.height);
    final boxAspect = box.width / math.max(1.0, box.height);
    double w;
    double h;
    if (aspect > boxAspect) {
      w = box.width;
      h = w / aspect;
    } else {
      h = box.height;
      w = h * aspect;
    }
    return Rect.fromLTWH(
      (box.width - w) * 0.5,
      (box.height - h) * 0.5,
      w,
      h,
    );
  }

  void _showTopMenu() {
    final pal = AppPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: pal.handle,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              ListTile(
                leading: Icon(LucideIcons.refreshCw, size: 20, color: pal.ink),
                title: Text(
                  'Jalankan Ulang OCR',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _activeTab = InspectorTab.ocr);
                  _runOcr();
                },
              ),
              if ((_ocrResult?.fullText.trim().isNotEmpty ?? false)) ...[
                ListTile(
                  leading: Icon(LucideIcons.copy, size: 20, color: pal.sage),
                  title: Text(
                    'Salin Semua Teks OCR',
                    style: AppTheme.jakarta(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: pal.ink,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _copyAllOcr();
                  },
                ),
                ListTile(
                  leading: Icon(
                    LucideIcons.fileDown,
                    size: 20,
                    color: pal.accent,
                  ),
                  title: Text(
                    'Simpan sebagai File .TXT',
                    style: AppTheme.jakarta(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: pal.ink,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _exportOcrTxt();
                  },
                ),
              ],
              if (_placements.isNotEmpty || _draftPlacement != null)
                ListTile(
                  leading: Icon(
                    LucideIcons.trash2,
                    size: 20,
                    color: pal.danger,
                  ),
                  title: Text(
                    'Hapus Semua Tanda Tangan di Halaman Ini',
                    style: AppTheme.jakarta(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: pal.danger,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _placements.clear();
                      _draftPlacement = null;
                    });
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _commitAndPop();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: pal.systemOverlay,
        child: Scaffold(
          backgroundColor: pal.previewBackdrop,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                // Top Bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: _commitAndPop,
                        tooltip: 'Kembali ke Editor',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        icon: Icon(
                          LucideIcons.arrowLeft,
                          color: pal.ink,
                          size: 21,
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Container(
                              height: 42,
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: pal.track,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildTabSegment(
                                    pal: pal,
                                    tab: InspectorTab.ocr,
                                    label: 'Teks OCR',
                                  ),
                                  _buildTabSegment(
                                    pal: pal,
                                    tab: InspectorTab.sign,
                                    label: 'Tanda Tangan',
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _showTopMenu,
                        tooltip: 'Opsi Inspektur',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        icon: Icon(
                          LucideIcons.ellipsis,
                          color: pal.ink,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                ),

                // Document Preview Backdrop
                Expanded(
                  flex: 44,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 8,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final box = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        final pageRect = _computePreviewRect(box);

                        return Stack(
                          children: [
                            if (_isLoadingPage)
                              Center(
                                child: CircularProgressIndicator(
                                  color: pal.sage,
                                ),
                              )
                            else
                              Positioned.fromRect(
                                rect: pageRect,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: pal.border),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: pal.isDark ? 0.45 : 0.14,
                                        ),
                                        blurRadius: 18,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: _cleanPageBytes != null
                                      ? Image.memory(
                                          _cleanPageBytes!,
                                          fit: BoxFit.fill,
                                          gaplessPlayback: true,
                                        )
                                      : const SizedBox.expand(),
                                ),
                              ),
                            if (!_isLoadingPage &&
                                _activeTab == InspectorTab.ocr &&
                                _ocrResult != null)
                              ..._buildOcrBoundingBoxes(pageRect, pal),
                            if (!_isLoadingPage &&
                                _activeTab == InspectorTab.sign &&
                                _draftPlacement != null)
                              _buildInteractiveSignatureOverlay(pageRect, pal),
                          ],
                        );
                      },
                    ),
                  ),
                ),

                // Bottom Sheet Panel (rTop=28)
                Expanded(
                  flex: 56,
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: pal.sheet,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(28),
                      ),
                      border: Border(
                        top: BorderSide(color: pal.border),
                      ),
                    ),
                    child: _activeTab == InspectorTab.ocr
                        ? _buildOcrBottomSheet(pal)
                        : _buildSignatureBottomSheet(pal),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabSegment({
    required AppPalette pal,
    required InspectorTab tab,
    required String label,
  }) {
    final active = _activeTab == tab;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        setState(() => _activeTab = tab);
        if (tab == InspectorTab.ocr && _ocrResult == null) {
          _runOcr();
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? pal.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: AppTheme.jakarta(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? pal.ink : pal.body,
          ),
        ),
      ),
    );
  }

  List<Widget> _buildOcrBoundingBoxes(Rect pageRect, AppPalette pal) {
    final ocr = _ocrResult!;
    if (ocr.imageWidth <= 0 || ocr.imageHeight <= 0 || ocr.blocks.isEmpty) {
      return const [];
    }

    final sx = pageRect.width / ocr.imageWidth;
    final sy = pageRect.height / ocr.imageHeight;

    return List<Widget>.generate(ocr.blocks.length, (i) {
      final block = ocr.blocks[i];
      final left = pageRect.left + block.left * sx;
      final top = pageRect.top + block.top * sy;
      final width = math.max(18.0, block.width * sx);
      final height = math.max(14.0, block.height * sy);
      final selected = _selectedBlockIndex == i;

      return Positioned(
        left: left,
        top: top,
        width: width,
        height: height,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            setState(() => _selectedBlockIndex = i);
            if (_ocrScrollController.hasClients) {
              _ocrScrollController.animateTo(
                (i * 68.0).clamp(
                  0.0,
                  _ocrScrollController.position.maxScrollExtent,
                ),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
              );
            }
          },
          child: Container(
            decoration: BoxDecoration(
              color: pal.sage.withValues(alpha: selected ? 0.26 : 0.12),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: pal.sage,
                width: selected ? 2.0 : 1.1,
              ),
            ),
            alignment: Alignment.topLeft,
            child: selected
                ? Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: pal.sage,
                      borderRadius: const BorderRadius.only(
                        bottomRight: Radius.circular(4),
                      ),
                    ),
                    child: Text(
                      'Blok ${i + 1}',
                      style: AppTheme.jakarta(
                        fontSize: 8,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        tabular: true,
                      ),
                    ),
                  )
                : null,
          ),
        ),
      );
    });
  }

  Widget _buildInteractiveSignatureOverlay(Rect pageRect, AppPalette pal) {
    final draft = _draftPlacement!;
    final sigW =
        (draft.widthRatio * pageRect.width).clamp(36.0, pageRect.width);
    final sigH = sigW * 0.50;
    final cx = pageRect.left + draft.centerX * pageRect.width;
    final cy = pageRect.top + draft.centerY * pageRect.height;

    return Positioned(
      left: cx - sigW * 0.5 - 20,
      top: cy - sigH * 0.5 - 32,
      width: sigW + 40,
      height: sigH + 52,
      child: Transform.rotate(
        angle: draft.rotationDeg * math.pi / 180.0,
        alignment: Alignment(
          0.0,
          12.0 / ((sigH + 52) * 0.5),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            // Top circular rotation stem
            Positioned(
              top: 0,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) {
                  setState(() {
                    final nextDeg = (draft.rotationDeg + details.delta.dx * 0.7)
                        .clamp(-180.0, 180.0);
                    _draftPlacement = draft.copyWith(rotationDeg: nextDeg);
                  });
                },
                child: SizedBox(
                  width: 40,
                  height: 32,
                  child: Column(
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: pal.sage,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(
                          LucideIcons.rotateCw,
                          size: 10,
                          color: Colors.white,
                        ),
                      ),
                      Container(width: 2, height: 10, color: pal.sage),
                    ],
                  ),
                ),
              ),
            ),

            // Draggable main signature box
            Positioned(
              left: 20,
              top: 32,
              width: sigW,
              height: sigH,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) {
                  if (pageRect.width <= 0 || pageRect.height <= 0) return;
                  final nx = (draft.centerX + details.delta.dx / pageRect.width)
                      .clamp(0.08, 0.92);
                  final ny =
                      (draft.centerY + details.delta.dy / pageRect.height)
                          .clamp(0.08, 0.92);
                  setState(() {
                    _draftPlacement = draft.copyWith(centerX: nx, centerY: ny);
                  });
                },
                child: CustomPaint(
                  painter: _DashedSignatureBoxPainter(color: pal.sage),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: File(draft.signaturePngPath).existsSync()
                        ? ColorFiltered(
                            colorFilter: ColorFilter.mode(
                              _selectedInkColor,
                              BlendMode.srcIn,
                            ),
                            child: Image.file(
                              File(draft.signaturePngPath),
                              fit: BoxFit.contain,
                            ),
                          )
                        : const SizedBox.expand(),
                  ),
                ),
              ),
            ),

            // Bottom-right corner resize handle
            Positioned(
              right: 0,
              bottom: 0,
              width: 40,
              height: 40,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) {
                  if (pageRect.width <= 0) return;
                  final nextRatio = (draft.widthRatio +
                          (details.delta.dx + details.delta.dy * 0.5) /
                              pageRect.width)
                      .clamp(0.12, 0.85);
                  setState(() {
                    _draftPlacement = draft.copyWith(widthRatio: nextRatio);
                  });
                },
                child: Center(
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: pal.sage, width: 2.5),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOcrBottomSheet(AppPalette pal) {
    final blocks = _ocrResult?.blocks ?? const <OcrBlock>[];
    final wordCount = _ocrResult?.wordCount ?? 0;
    final queryLower = _ocrQuery.trim().toLowerCase();

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: pal.handle,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Teks Terdeteksi',
                        style: AppTheme.jakarta(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: pal.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${blocks.length} blok · $wordCount kata · Bahasa Indonesia',
                        style: AppTheme.jakarta(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: pal.body,
                          tabular: true,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: pal.sage.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.check,
                        size: 13,
                        color: pal.sageSoftText,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Siap disalin',
                        style: AppTheme.jakarta(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: pal.sageSoftText,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_showOcrSearch) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 44,
                child: TextField(
                  controller: _ocrSearchController,
                  autofocus: true,
                  style: AppTheme.jakarta(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: pal.ink,
                  ),
                  onChanged: (v) => setState(() => _ocrQuery = v),
                  decoration: InputDecoration(
                    hintText: 'Filter kata di dalam teks OCR...',
                    prefixIcon:
                        Icon(LucideIcons.search, size: 17, color: pal.mute),
                    suffixIcon: IconButton(
                      icon: Icon(LucideIcons.x, size: 16, color: pal.mute),
                      tooltip: 'Tutup pencarian',
                      onPressed: () {
                        setState(() {
                          _ocrSearchController.clear();
                          _ocrQuery = '';
                          _showOcrSearch = false;
                        });
                      },
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: pal.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: pal.border),
                ),
                child: _isRunningOcr
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: pal.sage),
                            const SizedBox(height: 12),
                            Text(
                              'Mengekstrak teks di perangkat...',
                              style: AppTheme.jakarta(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: pal.body,
                              ),
                            ),
                          ],
                        ),
                      )
                    : blocks.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      LucideIcons.scanText,
                                      size: 28,
                                      color: pal.mute,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Belum ada teks terdeteksi pada halaman ini.',
                                      textAlign: TextAlign.center,
                                      style: AppTheme.jakarta(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: pal.body,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    TextButton.icon(
                                      onPressed: _runOcr,
                                      icon: Icon(
                                        LucideIcons.refreshCw,
                                        size: 15,
                                        color: pal.accent,
                                      ),
                                      label: Text(
                                        'Pindai Ulang',
                                        style: AppTheme.jakarta(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: pal.accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : ListView.separated(
                            controller: _ocrScrollController,
                            padding: const EdgeInsets.all(14),
                            itemCount: blocks.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, idx) {
                              final blk = blocks[idx];
                              if (queryLower.isNotEmpty &&
                                  !blk.text
                                      .toLowerCase()
                                      .contains(queryLower)) {
                                return const SizedBox.shrink();
                              }
                              final selected = _selectedBlockIndex == idx;
                              return GestureDetector(
                                onTap: () =>
                                    setState(() => _selectedBlockIndex = idx),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 150),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? pal.sage.withValues(alpha: 0.14)
                                        : pal.tray,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: selected
                                          ? pal.sage
                                          : pal.subtleBorder,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              'Blok ${idx + 1}',
                                              style: AppTheme.jakarta(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: selected
                                                    ? pal.sageSoftText
                                                    : pal.body,
                                                tabular: true,
                                              ),
                                            ),
                                          ),
                                          InkWell(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            onTap: () =>
                                                _editOcrBlock(idx, blk),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    LucideIcons.pencil,
                                                    size: 12,
                                                    color: pal.body,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    'Edit',
                                                    style: AppTheme.jakarta(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: pal.body,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      SelectableText(
                                        blk.text,
                                        style: AppTheme.jakarta(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          color: pal.ink,
                                          height: 1.45,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox(
                  height: 50,
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        setState(() => _showOcrSearch = !_showOcrSearch),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: pal.ink,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    icon: Icon(LucideIcons.search, size: 17, color: pal.ink),
                    label: Text(
                      'Cari',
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
                    onPressed: (_ocrResult?.fullText.trim().isEmpty ?? true)
                        ? null
                        : _exportOcrTxt,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: pal.ink,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    icon: Icon(LucideIcons.fileDown, size: 17, color: pal.ink),
                    label: Text(
                      '.TXT',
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
                      onPressed: (_ocrResult?.fullText.trim().isEmpty ?? true)
                          ? null
                          : _copyAllOcr,
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            _copiedFeedback ? pal.sage : pal.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: Text(
                        _copiedFeedback ? 'Tersalin' : 'Salin Semua',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.jakarta(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSignatureBottomSheet(AppPalette pal) {
    final widthLabel = _strokeWidthPx.toStringAsFixed(1).replaceAll('.', ',');

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: pal.handle,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Tanda Tangan',
                            style: AppTheme.jakarta(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: pal.ink,
                            ),
                          ),
                        ),
                        if (_draftPlacement != null)
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => _openSignatureActions(
                              _draftPlacement!.signaturePngPath,
                            ),
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              child: Row(
                                children: [
                                  Icon(LucideIcons.share2,
                                      size: 15, color: pal.sage),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Bagikan PNG',
                                    style: AppTheme.jakarta(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: pal.sage,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Seret untuk memindah, tarik sudut untuk ubah ukuran',
                      style: AppTheme.jakarta(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: pal.body,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Horizontal Saved Signatures Tray (116x72, r=16) + "+ Buat baru"
                    SizedBox(
                      height: 74,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          GestureDetector(
                            onTap: _openDrawingPad,
                            child: Container(
                              width: 116,
                              height: 72,
                              margin: const EdgeInsets.only(right: 10),
                              decoration: BoxDecoration(
                                color: pal.track,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    LucideIcons.plus,
                                    size: 18,
                                    color: pal.ink,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Buat baru',
                                    style: AppTheme.jakarta(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: pal.ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          ..._savedSignatures.map((file) {
                            final selected =
                                _draftPlacement?.signaturePngPath == file.path;
                            return GestureDetector(
                              onTap: () => _selectSignatureFile(file.path),
                              onLongPress: () =>
                                  _openSignatureActions(file.path),
                              child: Container(
                                width: 116,
                                height: 72,
                                margin: const EdgeInsets.only(right: 10),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: selected ? pal.sage : pal.border,
                                    width: selected ? 2.2 : 1.0,
                                  ),
                                ),
                                child: Image.file(file, fit: BoxFit.contain),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),

                    const Spacer(),

                    // Pen color & thickness controls card
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: pal.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: pal.border),
                      ),
                      child: Column(
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  'Warna pena',
                                  style: AppTheme.jakarta(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: pal.ink,
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ..._inkColors.map((c) {
                                      final active = c.toARGB32() ==
                                          _selectedInkColor.toARGB32();
                                      return GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          setState(() {
                                            _selectedInkColor = c;
                                            if (_draftPlacement != null) {
                                              _draftPlacement =
                                                  _draftPlacement!.copyWith(
                                                tintArgb: c.toARGB32(),
                                              );
                                            }
                                          });
                                        },
                                        child: SizedBox(
                                          width: 48,
                                          height: 44,
                                          child: Center(
                                            child: Container(
                                              width: 26,
                                              height: 26,
                                              decoration: BoxDecoration(
                                                color: c,
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: active
                                                      ? pal.ink
                                                      : Colors.white.withValues(
                                                          alpha: 0.45),
                                                  width: active ? 2.4 : 1.2,
                                                ),
                                                boxShadow: active
                                                    ? [
                                                        BoxShadow(
                                                          color: c.withValues(
                                                              alpha: 0.40),
                                                          blurRadius: 0,
                                                          spreadRadius: 2,
                                                        ),
                                                      ]
                                                    : null,
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Row(
                            children: [
                              Text(
                                'Ketebalan',
                                style: AppTheme.jakarta(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: pal.ink,
                                ),
                              ),
                              Expanded(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    activeTrackColor: pal.accent,
                                    thumbColor: pal.accent,
                                    inactiveTrackColor: pal.track,
                                  ),
                                  child: Slider(
                                    value: _strokeWidthPx,
                                    min: 1.0,
                                    max: 4.0,
                                    divisions: 30,
                                    onChanged: (v) {
                                      setState(() {
                                        _strokeWidthPx =
                                            double.parse(v.toStringAsFixed(1));
                                      });
                                    },
                                  ),
                                ),
                              ),
                              ConstrainedBox(
                                constraints: const BoxConstraints(minWidth: 48),
                                child: Text(
                                  '$widthLabel px',
                                  textAlign: TextAlign.right,
                                  style: AppTheme.jakarta(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: pal.body,
                                    tabular: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: FilledButton(
                        onPressed: _handlePlaceSignature,
                        style: FilledButton.styleFrom(
                          backgroundColor: pal.accent,
                          foregroundColor: Colors.white,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Tempatkan Tanda Tangan',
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
          ),
        ),
      ),
    );
  }
}

class _DashedSignatureBoxPainter extends CustomPainter {
  final Color color;

  const _DashedSignatureBoxPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;

    const dash = 5.0;
    const gap = 4.0;
    final rect = Offset.zero & size;

    void drawDashedLine(Offset a, Offset b) {
      final total = (b - a).distance;
      if (total <= 0) return;
      final dir = (b - a) / total;
      double dist = 0;
      while (dist < total) {
        final end = math.min(dist + dash, total);
        canvas.drawLine(a + dir * dist, a + dir * end, paint);
        dist += dash + gap;
      }
    }

    drawDashedLine(rect.topLeft, rect.topRight);
    drawDashedLine(rect.topRight, rect.bottomRight);
    drawDashedLine(rect.bottomRight, rect.bottomLeft);
    drawDashedLine(rect.bottomLeft, rect.topLeft);

    final cornerFill = Paint()..color = Colors.white;
    final cornerStroke = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;
    for (final c in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
    ]) {
      final sq = Rect.fromCenter(center: c, width: 8, height: 8);
      canvas.drawRect(sq, cornerFill);
      canvas.drawRect(sq, cornerStroke);
    }
  }

  @override
  bool shouldRepaint(covariant _DashedSignatureBoxPainter oldDelegate) =>
      oldDelegate.color != color;
}
