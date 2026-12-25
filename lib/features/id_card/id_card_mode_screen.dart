import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../models/scan_document.dart';
import '../../models/scan_page.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/ocr_service.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/scan_session.dart';
import '../../src/rust/pipeline/recipe.dart';
import '../crop/crop_screen.dart';
import '../export/export_sheet.dart';
import '../camera/discard_dialog.dart';
import '../camera/captured_page.dart';
import '../camera/scan_pages.dart';

/// Dedicated workflow for scanning/importing Front & Back sides of an ID card (KTP/SIM/KTM),
/// cropping/adjusting each side, composing onto one 200 DPI A4 sheet in Rust,
/// and adding an anti-misuse verification watermark.
class IdCardModeScreen extends StatefulWidget {
  final FileService? fileService;
  final RustImagingService? imagingService;
  final NativeScannerChannel? scannerChannel;
  final OcrService? ocrService;

  const IdCardModeScreen({
    super.key,
    this.fileService,
    this.imagingService,
    this.scannerChannel,
    this.ocrService,
  });

  @override
  State<IdCardModeScreen> createState() => _IdCardModeScreenState();
}

class _IdCardModeScreenState extends State<IdCardModeScreen> {
  late final FileService _fileService;
  late final RustImagingService _imagingService;
  late final NativeScannerChannel _scannerChannel;
  late final OcrService _ocrService;
  final ImagePicker _imagePicker = ImagePicker();

  PageEditRecipe? _frontRecipe;
  Uint8List? _frontPreviewBytes;
  PageEditRecipe? _backRecipe;
  Uint8List? _backPreviewBytes;

  bool _enableVerificationWatermark = true;
  late final TextEditingController _purposeController;
  late final TextEditingController _watermarkPreviewController;
  bool _isComposing = false;

  /// Photos are being cropped and turned upright.
  bool _isPreparing = false;
  final List<String> _scannedPaths = [];

  /// The sheet in the library, and the sides it was made from.
  ScanDocument? _saved;
  (PageEditRecipe, PageEditRecipe?)? _savedSides;

  @override
  void initState() {
    super.initState();
    _fileService = widget.fileService ?? FileService();
    _imagingService = widget.imagingService ?? RustImagingService();
    _scannerChannel = widget.scannerChannel ?? NativeScannerChannel();
    _ocrService = widget.ocrService ?? OcrService();

    _purposeController = TextEditingController();
    _watermarkPreviewController = TextEditingController(
      text: _buildVerificationWatermark(''),
    );
    _purposeController.addListener(_syncWatermarkFromPurpose);
  }

  @override
  void dispose() {
    ScanSession.release(_scannedPaths);
    _purposeController.removeListener(_syncWatermarkFromPurpose);
    _purposeController.dispose();
    _watermarkPreviewController.dispose();
    super.dispose();
  }

  String _buildVerificationWatermark(String purpose) {
    final dateStr = DateFormat('dd MMM yyyy').format(DateTime.now());
    final cleanPurpose = purpose.trim();
    if (cleanPurpose.isEmpty) {
      return 'HANYA UNTUK VERIFIKASI - $dateStr';
    }
    return 'HANYA UNTUK VERIFIKASI ${cleanPurpose.toUpperCase()} - $dateStr';
  }

  void _syncWatermarkFromPurpose() {
    final formatted = _buildVerificationWatermark(_purposeController.text);
    if (_watermarkPreviewController.text != formatted) {
      _watermarkPreviewController.text = formatted;
    }
  }

  /// The front takes two photos in one go while the back is still empty.
  Future<void> _captureSide(
      {required bool isFront, required bool fromCamera}) async {
    final both = isFront && _backRecipe == null;
    var paths = const <String>[];
    try {
      if (fromCamera) {
        paths = await scanPages(
          context,
          _scannerChannel,
          pageLimit: both ? 2 : 1,
        );
        _scannedPaths.addAll(paths);
      } else if (both) {
        // Some phones ignore the limit.
        final images = await _imagePicker.pickMultiImage(limit: 2);
        paths = [for (final image in images.take(2)) image.path];
      } else {
        final image = await _imagePicker.pickImage(source: ImageSource.gallery);
        paths = [if (image != null) image.path];
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text('Gagal mengambil foto: $e'),
        ),
      );
      return;
    }

    if (!mounted || paths.isEmpty) return;
    setState(() => _isPreparing = true);
    if (!fromCamera) await _markBlurred(paths);
    for (final (index, path) in paths.indexed) {
      final recipe = await _upright(await _recipeFor(path));
      if (!mounted) return;
      await _applyAndRenderSide(
        isFront: isFront && index == 0,
        recipe: recipe,
      );
    }
    if (mounted) setState(() => _isPreparing = false);
  }

  /// Our camera marks blurred photos itself; those from the gallery are checked here.
  Future<void> _markBlurred(List<String> paths) async {
    try {
      for (final path in await _imagingService.storeMissingViews(paths)) {
        ScanSession.setIssue(path, PageIssue.blurry.label);
      }
    } catch (e) {
      debugPrint('IdCardModeScreen: $e');
    }
  }

  /// Turns the card by its text, so a card photographed on its side fills its place on the sheet.
  Future<PageEditRecipe> _upright(PageEditRecipe recipe) async {
    try {
      final turns = await _ocrService.turnsToUpright(recipe);
      if (turns == null || turns == 0) return recipe;
      return recipe.copyWith(
        rotationQuarters: (recipe.rotationQuarters + turns) % 4,
      );
    } catch (e) {
      debugPrint('IdCardModeScreen: $e');
      return recipe;
    }
  }

  Future<PageEditRecipe> _recipeFor(String path) async {
    final recipe = PageEditRecipeExt.defaultsForSource(path);
    // Pages from our own camera keep the outline the user has just seen, or none.
    if (recipe.cropQuad != null || ScanSession.cropOf(path) != null) {
      return recipe;
    }
    try {
      final detected = await _imagingService.detectDocumentQuad(path);
      if (detected.length == 4) {
        return recipe.copyWith(cropQuad: makeQuadFromList(detected));
      }
    } catch (_) {}
    return recipe;
  }

  Future<void> _cropSide({required bool isFront}) async {
    final existing = isFront ? _frontRecipe : _backRecipe;
    if (existing == null) return;

    final res = await Navigator.push<CropScreenResult>(
      context,
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: existing.sourcePath,
          initialQuad: existing.cropQuad,
          initialRotationQuarters: existing.rotationQuarters,
        ),
      ),
    );
    if (res == null || !mounted) return;
    await _applyAndRenderSide(
      isFront: isFront,
      recipe: existing.copyWith(
        cropQuad: res.cropQuad,
        rotationQuarters: res.rotationQuarters,
      ),
    );
  }

  Future<void> _applyAndRenderSide({
    required bool isFront,
    required PageEditRecipe recipe,
  }) async {
    try {
      final preview = await _imagingService.renderPagePreview(
        recipe,
        maxDimension: 800,
        jpegQuality: 84,
      );
      if (!mounted) return;
      setState(() {
        if (isFront) {
          _frontRecipe = recipe;
          _frontPreviewBytes = preview;
        } else {
          _backRecipe = recipe;
          _backPreviewBytes = preview;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (isFront) {
          _frontRecipe = recipe;
        } else {
          _backRecipe = recipe;
        }
      });
    }
  }

  bool get _hasUnsavedSides =>
      (_frontRecipe != null || _backRecipe != null) &&
      _savedSides != (_frontRecipe, _backRecipe);

  /// Puts the sheet in the library. Saving again after a change updates the same document.
  Future<ScanDocument> _saveSheet() async {
    final sides = (_frontRecipe!, _backRecipe);
    final saved = _saved;
    if (saved != null && _savedSides == sides) return saved;

    const uuid = Uuid();
    String newId(String prefix) =>
        '$prefix${uuid.v4().replaceAll('-', '').substring(0, 12)}';
    final docId = saved?.id ?? newId('doc_');
    final pageId = newId('p_');
    final folderPath = await _fileService.createDocumentFolder(docId);
    final composedPath = p.join(folderPath, 'orig_$pageId.jpg');
    await _imagingService.composeIdCardA4(
      frontRecipe: sides.$1,
      backRecipe: sides.$2,
      outputPath: composedPath,
    );

    final doc = ScanDocument(
      id: docId,
      name: saved?.name ??
          'KTP_2Sisi_${DateFormat('ddMMM_HHmm').format(DateTime.now())}',
      folderPath: folderPath,
      category: DocumentCategories.idCard,
      tags: const ['Identitas', DocumentCategories.idCardSheetTag],
      pages: [
        ScanPage(
          id: pageId,
          imagePath: composedPath,
          orderIndex: 0,
          recipe: PageEditRecipeExt.defaultsForSource(composedPath),
          issue: ScanSession.issueOf(sides.$1.sourcePath) ??
              ScanSession.issueOf(sides.$2?.sourcePath ?? ''),
        ),
      ],
    );
    try {
      await _imagingService.refreshDocumentThumbnails(doc);
    } catch (_) {}

    final allDocs = await _fileService.loadDocuments();
    allDocs
      ..removeWhere((known) => known.id == docId)
      ..insert(0, doc);
    await _fileService.saveDocuments(allDocs);
    await ScanSession.markSaved(_scannedPaths);
    if (saved != null) {
      await _fileService.deleteFile(saved.pages.first.imagePath);
    }
    _saved = doc;
    _savedSides = sides;
    return doc;
  }

  Future<void> _save({required bool thenExport}) async {
    if (_frontRecipe == null || _isComposing) return;
    setState(() => _isComposing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final doc = await _saveSheet();
      if (!mounted) return;
      setState(() => _isComposing = false);

      if (thenExport) {
        final exported = await showExportDocumentSheet(
          context,
          pages: doc.pages,
          initialTitle: doc.name,
          persistedDocument: doc,
          initialWatermarkText: _enableVerificationWatermark
              ? _watermarkPreviewController.text.trim()
              : null,
        );
        if (exported != true || !mounted) return;
      } else {
        messenger.showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.sage,
            content: Text(
              'KTP tersimpan di Beranda',
              style: TextStyle(color: Colors.white),
            ),
          ),
        );
      }
      Navigator.pop(context, doc);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isComposing = false);
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text('Gagal menyimpan KTP: $e'),
        ),
      );
    }
  }

  Future<void> _confirmLeave() async {
    if (_isComposing) return;
    final discard = await confirmDiscardPages(
      context,
      count: _backRecipe != null && _frontRecipe != null ? 2 : 1,
      stayLabel: 'Kembali',
    );
    if (discard && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final hasFront = _frontRecipe != null;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pal.systemOverlay,
      child: PopScope(
        canPop: !_hasUnsavedSides && !_isComposing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _confirmLeave();
        },
        child: Scaffold(
          backgroundColor: pal.canvas,
          appBar: AppBar(
            backgroundColor: pal.canvas,
            foregroundColor: pal.ink,
            leading: IconButton(
              icon: Icon(LucideIcons.arrowLeft, color: pal.ink, size: 21),
              tooltip: 'Kembali',
              onPressed: () => Navigator.maybePop(context),
            ),
            title: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Mode KTP 2 Sisi (A4)',
                style: AppTheme.jakarta(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                ),
              ),
            ),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Sisi depan dan belakang KTP, SIM, atau KTM disusun dalam satu halaman A4.',
                    style: AppTheme.jakarta(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: pal.body,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 16),

                  _buildCardSlot(
                    pal: pal,
                    title: 'Sisi Depan (Wajib)',
                    subtitle: 'Bisa langsung foto depan lalu belakang',
                    recipe: _frontRecipe,
                    previewBytes: _frontPreviewBytes,
                    onScan: () => _captureSide(isFront: true, fromCamera: true),
                    onGallery: () =>
                        _captureSide(isFront: true, fromCamera: false),
                    onCrop: () => _cropSide(isFront: true),
                    onClear: () => setState(() {
                      _frontRecipe = null;
                      _frontPreviewBytes = null;
                    }),
                  ),
                  const SizedBox(height: 14),

                  _buildCardSlot(
                    pal: pal,
                    title: 'Sisi Belakang (Opsional)',
                    subtitle: 'Biarkan kosong jika hanya 1 sisi',
                    recipe: _backRecipe,
                    previewBytes: _backPreviewBytes,
                    onScan: () =>
                        _captureSide(isFront: false, fromCamera: true),
                    onGallery: () =>
                        _captureSide(isFront: false, fromCamera: false),
                    onCrop: () => _cropSide(isFront: false),
                    onClear: () => setState(() {
                      _backRecipe = null;
                      _backPreviewBytes = null;
                    }),
                  ),
                  const SizedBox(height: 16),

                  // Verification Watermark Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: pal.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: pal.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              LucideIcons.shieldCheck,
                              size: 18,
                              color: pal.sage,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Watermark Verifikasi Keamanan',
                                style: AppTheme.jakarta(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: pal.ink,
                                ),
                              ),
                            ),
                            Switch.adaptive(
                              value: _enableVerificationWatermark,
                              activeThumbColor: Colors.white,
                              activeTrackColor: pal.sage,
                              onChanged: (v) => setState(
                                () => _enableVerificationWatermark = v,
                              ),
                            ),
                          ],
                        ),
                        if (_enableVerificationWatermark) ...[
                          const SizedBox(height: 10),
                          TextField(
                            controller: _purposeController,
                            style: AppTheme.jakarta(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: pal.ink,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Keperluan Verifikasi (opsional)',
                              hintText: 'Contoh: Bank BCA, Pendaftaran Kampus',
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _watermarkPreviewController,
                            style: AppTheme.jakarta(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: pal.accent,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Teks Watermark Tercetak di PDF',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Always in view: at the end of the page nobody found it.
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: OutlinedButton(
                        onPressed: (!hasFront || _isComposing || _isPreparing)
                            ? null
                            : () => _save(thenExport: true),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: pal.ink,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: const Text('Simpan & ekspor'),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: FilledButton(
                        onPressed: (!hasFront || _isComposing || _isPreparing)
                            ? null
                            : () => _save(thenExport: false),
                        child: _isComposing
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Simpan'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCardSlot({
    required AppPalette pal,
    required String title,
    required String subtitle,
    required PageEditRecipe? recipe,
    required Uint8List? previewBytes,
    required VoidCallback onScan,
    required VoidCallback onGallery,
    required VoidCallback onCrop,
    required VoidCallback onClear,
  }) {
    final hasFile = recipe != null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: hasFile ? pal.sage.withValues(alpha: 0.6) : pal.border,
          width: hasFile ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTheme.jakarta(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: pal.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppTheme.jakarta(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: pal.body,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasFile)
                IconButton(
                  tooltip: 'Hapus sisi',
                  onPressed: onClear,
                  icon: Icon(LucideIcons.trash2, size: 18, color: pal.danger),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 152,
            width: double.infinity,
            decoration: BoxDecoration(
              color: pal.tray,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: pal.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: previewBytes != null
                ? Image.memory(previewBytes, fit: BoxFit.contain)
                : (hasFile && File(recipe.sourcePath).existsSync()
                    ? Image.file(
                        File(recipe.sourcePath),
                        fit: BoxFit.contain,
                        cacheWidth: 640,
                      )
                    : Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_isPreparing)
                              SizedBox.square(
                                dimension: 28,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: pal.accent,
                                ),
                              )
                            else
                              Icon(
                                LucideIcons.creditCard,
                                size: 28,
                                color: pal.mute,
                              ),
                            const SizedBox(height: 6),
                            Text(
                              _isPreparing
                                  ? 'Merapikan foto'
                                  : 'Belum ada foto kartu',
                              style: AppTheme.jakarta(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: pal.mute,
                              ),
                            ),
                          ],
                        ),
                      )),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isPreparing ? null : onScan,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: pal.ink,
                    minimumSize: const Size(0, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon: Icon(LucideIcons.scanLine, size: 15, color: pal.ink),
                  label: Text(
                    'Scan',
                    style: AppTheme.jakarta(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: pal.ink,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isPreparing ? null : onGallery,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: pal.ink,
                    minimumSize: const Size(0, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon: Icon(LucideIcons.imagePlus, size: 15, color: pal.ink),
                  label: Text(
                    'Galeri',
                    style: AppTheme.jakarta(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: pal.ink,
                    ),
                  ),
                ),
              ),
              if (hasFile) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: onCrop,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: pal.ink,
                    minimumSize: const Size(0, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: Icon(
                    LucideIcons.crop,
                    size: 15,
                    color: pal.ink,
                  ),
                  label: Text(
                    'Potong',
                    style: AppTheme.jakarta(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: pal.ink,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
