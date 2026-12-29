import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../models/scan_document.dart';
import '../../models/scan_page.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/scan_session.dart';
import '../../services/settings_service.dart';
import '../../widgets/unlock_document.dart';
import '../../src/rust/pipeline/recipe.dart';
import '../crop/crop_screen.dart';
import '../export/export_sheet.dart';
import '../groups/group_dialogs.dart';
import '../inspector/inspector_screen.dart';
import '../camera/captured_page.dart';
import '../camera/scan_pages.dart';
import 'editor_controller.dart';
import 'save_sheets.dart';

/// Screen 03: Editor Pro — consistent Light/Dark theme, 120Hz transition-safe preview loading,
/// on-demand Before/After Split Compare, and flexible Save (New Group, Export, or Append to Another Group).
class EditorScreen extends StatefulWidget {
  final ScanDocument? document;
  final List<String>? imagePaths;
  final String? documentId;
  final List<String>? pageIds;
  final String? initialDocumentName;
  final String initialCategory;

  /// The group a new document is saved in.
  final String? groupId;
  final bool fromScan;

  /// Null opens the first page that should be looked at, or else the first page.
  final int? initialPageIndex;
  final InspectorTab? autoOpenInspectorTab;
  final EditorController? controllerOverride;

  const EditorScreen({
    super.key,
    this.document,
    this.imagePaths,
    this.documentId,
    this.pageIds,
    this.initialDocumentName,
    this.initialCategory = DocumentCategories.document,
    this.groupId,
    this.fromScan = false,
    this.initialPageIndex,
    this.autoOpenInspectorTab,
    this.controllerOverride,
  }) : assert(
         document != null || imagePaths != null || controllerOverride != null,
         'EditorScreen requires document, imagePaths, or controllerOverride',
       );

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  static const List<DocumentFilter> _filterOrder = [
    DocumentFilter.original,
    DocumentFilter.bwPro,
    DocumentFilter.magicColor,
    DocumentFilter.shadowRemoval,
    DocumentFilter.grayscale,
  ];

  late final EditorController _controller;
  late final bool _ownsController;
  final NativeScannerChannel _scannerChannel = NativeScannerChannel();
  final FileService _fileService = FileService();
  final ImagePicker _imagePicker = ImagePicker();

  bool _showFilterPanel = true;
  bool _showFineAdjustments = false;
  double _splitRatio = 0.5;
  bool _isSaving = false;

  /// Pages scanned from inside the editor; whoever opened it takes care of the others.
  final List<String> _scannedPaths = [];
  bool _routeListenerAttached = false;

  /// Page whose sharp picture is on screen, so that later edits keep showing it while they decode.
  String? _sharpPageId;
  final TransformationController _zoomController = TransformationController();
  double _currentZoom = 1.0;

  void _resetZoom() {
    if (_currentZoom <= 1.01) return;
    _zoomController.value = Matrix4.identity();
    if (mounted) {
      setState(() => _currentZoom = 1.0);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.controllerOverride != null) {
      _controller = widget.controllerOverride!;
      _ownsController = false;
    } else if (widget.document != null) {
      _controller = EditorController.fromDocument(
        widget.document!,
        initialIndex:
            widget.initialPageIndex ??
            math.max(
              0,
              widget.document!.pages.indexWhere((page) => page.issue != null),
            ),
        deferInitialRender: true,
      );
      _ownsController = true;
    } else {
      final defaultFilter = SettingsService.notifier.value.defaultFilter;
      _controller = EditorController.fromImagePaths(
        widget.imagePaths!,
        documentId: widget.documentId,
        pageIds: widget.pageIds,
        documentName: widget.initialDocumentName,
        category: widget.initialCategory,
        groupId: widget.groupId,
        initialFilter: defaultFilter,
        isNewScanSession: widget.documentId == null,
        deferInitialRender: true,
      );
      _ownsController = true;
    }

    if (_controller.currentIndex > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_stripScroll.hasClients) return;
        _stripScroll.jumpTo(
          math.min(
            (_controller.currentIndex - 1) * _stripStep,
            _stripScroll.position.maxScrollExtent,
          ),
        );
      });
    }
    if (widget.autoOpenInspectorTab != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _openInspector(widget.autoOpenInspectorTab!);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_routeListenerAttached) {
      _routeListenerAttached = true;
      final anim = ModalRoute.of(context)?.animation;
      if (anim == null || anim.isCompleted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _controller.startInitialPreviewIfNeeded();
        });
      } else {
        void listener(AnimationStatus status) {
          if (status == AnimationStatus.completed) {
            anim.removeStatusListener(listener);
            if (mounted) _controller.startInitialPreviewIfNeeded();
          }
        }

        anim.addStatusListener(listener);
      }
    }
  }

  final ScrollController _stripScroll = ScrollController();
  double _stripFinger = 0;
  double _stripStart = 0;

  /// Where the held page came from; null while none is held.
  int? _stripFrom;
  int _stripPlace = 0;

  @override
  void dispose() {
    _stripScroll.dispose();
    _zoomController.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    ScanSession.release(_scannedPaths);
    super.dispose();
  }

  Duration _animDuration(BuildContext context, int ms) {
    final disable = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return disable ? Duration.zero : Duration(milliseconds: ms);
  }

  Future<bool> _confirmExitIfNeeded() async {
    if (!_controller.hasUnsavedChanges) {
      return true;
    }

    final pal = AppPalette.of(context);
    if (!_controller.isNewScanSession) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: pal.sheet,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
          title: Text(
            'Simpan perubahan?',
            style: AppTheme.jakarta(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: pal.ink,
            ),
          ),
          content: Text(
            'Perubahan pada halaman ini belum disimpan ke pustaka.',
            style: AppTheme.jakarta(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: pal.body,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'discard'),
              child: Text(
                'Buang',
                style: AppTheme.jakarta(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: pal.danger,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: Text(
                'Batal',
                style: AppTheme.jakarta(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: pal.body,
                ),
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              style: FilledButton.styleFrom(backgroundColor: pal.accent),
              child: const Text('Simpan'),
            ),
          ],
        ),
      );
      if (choice == 'save') {
        final saved = await _controller.persistToLibrary();
        if (mounted) {
          Navigator.pop(context, saved);
        }
        return false;
      }
      return choice == 'discard';
    }

    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: Text(
          'Keluar tanpa menyimpan?',
          style: AppTheme.jakarta(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: pal.ink,
          ),
        ),
        content: Text(
          'Hasil scan ini belum disimpan.',
          style: AppTheme.jakarta(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: pal.body,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Lanjut Edit',
              style: AppTheme.jakarta(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: pal.ink,
              ),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.crimson),
            child: const Text('Buang'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  Future<void> _handleBackTap() async {
    final allow = await _confirmExitIfNeeded();
    if (allow && mounted) {
      Navigator.pop(context, _exported);
    }
  }

  /// A document that is already in the library is simply saved. Only new pages need a name first.
  Future<void> _handleSaveTap() async {
    if (_isSaving) return;
    if (!_controller.isNewScanSession) {
      if (!_controller.hasUnsavedChanges) {
        return Navigator.pop(context, _exported);
      }
      final saved = await _save();
      if (saved != null && mounted) Navigator.pop(context, saved);
      return;
    }
    final others = await _otherDocuments();
    if (!mounted) return;
    final answer = await askHowToSave(
      context,
      name: _controller.documentName,
      pageCount: _controller.pageCount,
      canAddToDocument: others.isNotEmpty,
    );
    if (answer == null || !mounted) return;
    if (answer.choice == SaveChoice.addToDocument) {
      return _moveToDocument(others);
    }
    if (answer.name.isNotEmpty) {
      _controller.setDocumentMetadata(name: answer.name);
    }
    if (answer.choice == SaveChoice.saveAndExport) return _export();
    final saved = await _save();
    if (saved != null && mounted) Navigator.pop(context, saved);
  }

  Future<void> _showActions() async {
    if (_isSaving) return;
    final others = await _otherDocuments();
    if (!mounted) return;
    final action = await showEditorActions(
      context,
      name: _controller.documentName,
      page: _controller.currentIndex + 1,
      hasMorePages: _controller.pageCount > 1,
      hasOtherDocuments: others.isNotEmpty,
    );
    if (!mounted) return;
    switch (action) {
      case EditorAction.export:
        await _export();
      case EditorAction.rename:
        final name = await askName(
          context,
          title: 'Ganti nama',
          initial: _controller.documentName,
        );
        if (name != null) _controller.setDocumentMetadata(name: name);
      case EditorAction.separatePage:
        await _promptExtractCurrentPage();
      case EditorAction.moveToDocument:
        await _moveToDocument(others);
      case null:
    }
  }

  /// The same person can be in several groups, so those from this group come first.
  Future<List<ScanDocument>> _otherDocuments() async {
    final others = (await _fileService.loadDocuments()).where(
      (d) => d.id != _controller.documentId,
    );
    return [
      ...others.where((d) => d.groupId == _controller.groupId),
      ...others.where((d) => d.groupId != _controller.groupId),
    ];
  }

  /// Runs something that writes to the library. Null when it failed, which the user is told.
  Future<T?> _whileSaving<T>(Future<T> Function() action) async {
    setState(() => _isSaving = true);
    try {
      return await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.crimson,
            content: Text(
              'Gagal menyimpan: $e',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
      }
      return null;
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showDone(String text) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      backgroundColor: AppColors.sage,
      content: Text(text, style: const TextStyle(color: Colors.white)),
    ),
  );

  Future<ScanDocument?> _save() async {
    final saved = await _whileSaving(_controller.persistToLibrary);
    if (saved != null && mounted) _showDone('"${saved.name}" tersimpan');
    return saved;
  }

  /// As saved for the last export; whoever opened the editor wants to know its new name.
  ScanDocument? _exported;

  /// The library has to hold what is exported, so changes are saved first.
  Future<void> _export() async {
    final saved = await _whileSaving(_controller.persistToLibrary);
    if (saved == null || !mounted) return;
    _exported = saved;
    final exported = await showExportDocumentSheet(
      context,
      pages: _controller.pages,
      initialTitle: saved.name,
      persistedDocument: saved,
    );
    if (exported == true && mounted) Navigator.pop(context, saved);
  }

  Future<void> _moveToDocument(List<ScanDocument> documents) async {
    final picked = await pickTargetDocument(
      context,
      documents,
      page: _controller.currentIndex + 1,
      pageCount: _controller.pageCount,
    );
    if (picked == null || !mounted) return;
    // This document was already unlocked to open it.
    if (!await unlockDocument(context, _scannerChannel, picked.target) ||
        !mounted) {
      return;
    }
    final movesAll = !picked.onlyThisPage || _controller.pageCount == 1;
    final target = await _whileSaving(
      () => _controller.savePagesIntoExistingGroup(
        targetDocumentId: picked.target.id,
        onlyCurrentPage: picked.onlyThisPage,
      ),
    );
    if (target == null || !mounted) return;
    _showDone(
      'Masuk ke "${target.name}", sekarang ${target.pageCount} halaman'
      '${target.isLocked && !picked.target.isLocked ? ' dan terkunci' : ''}',
    );
    if (movesAll) Navigator.pop(context, target);
  }

  Future<void> _promptExtractCurrentPage() async {
    if (_controller.pageCount <= 1) return;
    final pal = AppPalette.of(context);
    final pageNo = _controller.currentIndex + 1;
    final ctrl = TextEditingController(
      text: '${_controller.documentName}_Hal$pageNo',
    );
    final confirmedName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: Text(
          'Pisahkan halaman $pageNo',
          style: AppTheme.jakarta(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            color: pal.ink,
          ),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: AppTheme.jakarta(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: pal.ink,
          ),
          decoration: const InputDecoration(labelText: 'Nama dokumen baru'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: pal.accent),
            child: const Text('Pisahkan'),
          ),
        ],
      ),
    );

    if (confirmedName == null || confirmedName.isEmpty || !mounted) return;
    setState(() => _isSaving = true);
    try {
      final newDoc = await _controller.extractCurrentPageToNewGroup(
        confirmedName,
      );
      if (!mounted) return;
      setState(() => _isSaving = false);
      if (newDoc != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.sage,
            content: Text(
              'Halaman jadi dokumen sendiri: "${newDoc.name}"',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text(
            'Gagal memisahkan halaman: $e',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _openCropScreen() async {
    final page = _controller.currentPage;
    final result = await Navigator.push<CropScreenResult>(
      context,
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: page.recipe.sourcePath,
          initialQuad: page.recipe.cropQuad,
          initialRotationQuarters: page.recipe.rotationQuarters,
        ),
      ),
    );
    if (result != null && mounted) {
      _controller.applyCropResult(result);
    }
  }

  Future<void> _openInspector(InspectorTab tab) async {
    final page = _controller.currentPage;
    final result = await Navigator.push<InspectorResult>(
      context,
      MaterialPageRoute(
        builder: (_) => InspectorScreen(
          recipe: page.recipe,
          initialOcr: page.cachedOcr,
          initialTab: tab,
        ),
      ),
    );
    if (result != null && mounted) {
      _controller.applyInspectorResult(result);
    }
  }

  Future<void> _handleDeleteCurrentPage() async {
    if (_isSaving) return;
    if (_controller.pageCount > 1) {
      _controller.deletePageAt(_controller.currentIndex);
      return;
    }

    // Without its last page there is no document left. In a group the person stays.
    final savedId = _controller.isNewScanSession
        ? null
        : _controller.documentId;
    final isInGroup =
        savedId != null &&
        (await _fileService.loadGroups()).any(
          (group) => group.id == _controller.groupId,
        );
    if (!mounted) return;
    final confirmed = await confirmDelete(
      context,
      title: savedId == null
          ? 'Hapus hasil scan ini?'
          : 'Hapus "${_controller.documentName}"?',
      message: savedId == null
          ? 'Ini satu-satunya halaman, jadi tidak ada yang disimpan.'
          : isInGroup
          ? 'Ini satu-satunya halaman, jadi hasil scannya terhapus. '
                'Namanya tetap ada di grup.'
          : 'Ini satu-satunya halaman, jadi dokumen dan fotonya ikut '
                'terhapus.',
    );
    if (!confirmed || !mounted) return;
    if (savedId != null) {
      setState(() => _isSaving = true);
      try {
        await _fileService.removeDocument(savedId);
      } catch (e) {
        if (!mounted) return;
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.crimson,
            content: Text(
              'Dokumen gagal dihapus: $e',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
        return;
      }
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _showAppendPagesSheet() async {
    final pal = AppPalette.of(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: pal.sheet,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: pal.handle,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Tambah halaman',
                style: AppTheme.jakarta(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                ),
              ),
              const SizedBox(height: 12),
              _EditorSheetTile(
                pal: pal,
                icon: LucideIcons.scanLine,
                iconColor: pal.accent,
                title: 'Scan Kamera Baru',
                subtitle: 'Deteksi tepi dokumen otomatis',
                onTap: () => Navigator.pop(ctx, 'scan'),
              ),
              const SizedBox(height: 8),
              _EditorSheetTile(
                pal: pal,
                icon: LucideIcons.imagePlus,
                iconColor: pal.sage,
                title: 'Impor dari Galeri Foto',
                subtitle: 'Pilih satu atau beberapa foto',
                onTap: () => Navigator.pop(ctx, 'gallery'),
              ),
            ],
          ),
        ),
      ),
    );

    if (!mounted || action == null) return;
    if (action == 'scan') {
      try {
        final paths = await scanPages(context, _scannerChannel);
        _scannedPaths.addAll(paths);
        if (paths.isNotEmpty && mounted) {
          _controller.appendImagePaths(paths);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppColors.crimson,
              content: Text('Gagal memindai halaman tambahan: $e'),
            ),
          );
        }
      }
    } else if (action == 'gallery') {
      try {
        final picked = await _imagePicker.pickMultiImage();
        if (picked.isNotEmpty && mounted) {
          _controller.appendImagePaths(picked.map((x) => x.path).toList());
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppColors.crimson,
              content: Text('Gagal mengimpor foto: $e'),
            ),
          );
        }
      }
    }
  }

  Future<void> _showPageGridOverview() async {
    final pal = AppPalette.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: pal.sheet,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.62,
        minChildSize: 0.4,
        maxChildSize: 0.88,
        expand: false,
        builder: (_, scrollCtrl) => AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final pages = _controller.pages;
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(
                children: [
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: pal.handle,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Semua Halaman (${pages.length})',
                          style: AppTheme.jakarta(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: pal.ink,
                            tabular: true,
                          ),
                        ),
                      ),
                      if (pages.length > 1)
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _promptExtractCurrentPage();
                          },
                          icon: Icon(
                            LucideIcons.folderOutput,
                            size: 15,
                            color: pal.sageSoftText,
                          ),
                          label: Text(
                            'Pisahkan Hal ${_controller.currentIndex + 1}',
                            style: AppTheme.jakarta(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: pal.sageSoftText,
                              tabular: true,
                            ),
                          ),
                        ),
                      TextButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _showAppendPagesSheet();
                        },
                        icon: Icon(
                          LucideIcons.plus,
                          size: 16,
                          color: pal.accent,
                        ),
                        label: Text(
                          'Tambah',
                          style: AppTheme.jakarta(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: pal.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: GridView.builder(
                      controller: scrollCtrl,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.72,
                          ),
                      itemCount: pages.length,
                      itemBuilder: (_, idx) {
                        final page = pages[idx];
                        final isSelected = idx == _controller.currentIndex;
                        final memThumb = _controller.filmstripBytesFor(page);
                        return GestureDetector(
                          onTap: () {
                            _resetZoom();
                            _controller.selectPage(idx);
                            Navigator.pop(ctx);
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: pal.tray,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isSelected
                                    ? pal.accent
                                    : page.issue != null
                                    ? pal.amber
                                    : pal.border,
                                width: isSelected || page.issue != null
                                    ? 2.2
                                    : 1,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _buildThumbWidget(page, memThumb, pal),
                                Positioned(
                                  left: 8,
                                  bottom: 8,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.72,
                                      ),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      page.issue == null
                                          ? 'Hal ${idx + 1}'
                                          : 'Hal ${idx + 1}, ${page.issue!.toLowerCase()}',
                                      style: AppTheme.jakarta(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        tabular: true,
                                      ),
                                    ),
                                  ),
                                ),
                                if (pages.length > 1)
                                  Positioned(
                                    top: 4,
                                    right: 4,
                                    child: IconButton(
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          _controller.deletePageAt(idx),
                                      icon: Container(
                                        padding: const EdgeInsets.all(5),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.65,
                                          ),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          LucideIcons.trash2,
                                          size: 13,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _handleBackTap();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: pal.systemOverlay,
        child: Scaffold(
          backgroundColor: pal.canvas,
          body: SafeArea(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                return Column(
                  children: [
                    _buildTopBar(pal),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                        child: RepaintBoundary(child: _buildPreviewCanvas(pal)),
                      ),
                    ),
                    if (_controller.currentPage.issue case final issue?)
                      _buildIssueRow(pal, issue),
                    _buildPageFilmstrip(pal),
                    AnimatedSize(
                      duration: _animDuration(context, 180),
                      curve: Curves.easeOutCubic,
                      child: _showFilterPanel
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                              child: _buildFilterPanel(pal),
                            )
                          : const SizedBox(height: 8),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.2,
                        child: _buildBottomToolDock(pal),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(AppPalette pal) {
    final index = _controller.currentIndex;
    final total = _controller.pageCount;
    final width = MediaQuery.sizeOf(context).width;
    final isNarrow = MediaQuery.textScalerOf(context).scale(410) > width;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: IconButton(
                  tooltip: 'Kembali',
                  onPressed: _handleBackTap,
                  icon: Icon(LucideIcons.arrowLeft, color: pal.ink, size: 21),
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    button: true,
                    label: 'Halaman ${index + 1} dari $total',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: _showPageGridOverview,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: 1.0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: pal.track,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    isNarrow
                                        ? '${index + 1}/$total'
                                        : 'Hal ${index + 1} dari $total',
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.jakarta(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: pal.ink,
                                      tabular: true,
                                    ),
                                  ),
                                ),
                                if (!isNarrow) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    LucideIcons.chevronDown,
                                    size: 14,
                                    color: pal.body,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: isNarrow ? 36 : 44,
                height: 48,
                child: IconButton(
                  tooltip: 'Urungkan',
                  onPressed: _controller.canUndo ? _controller.undo : null,
                  icon: Opacity(
                    opacity: _controller.canUndo ? 1.0 : 0.32,
                    child: Icon(LucideIcons.undo2, color: pal.ink, size: 19),
                  ),
                ),
              ),
              SizedBox(
                width: isNarrow ? 36 : 44,
                height: 48,
                child: IconButton(
                  tooltip: 'Ulangi',
                  onPressed: _controller.canRedo ? _controller.redo : null,
                  icon: Opacity(
                    opacity: _controller.canRedo ? 1.0 : 0.32,
                    child: Icon(LucideIcons.redo2, color: pal.ink, size: 19),
                  ),
                ),
              ),
              SizedBox(
                width: isNarrow ? 36 : 44,
                height: 48,
                child: IconButton(
                  tooltip: 'Opsi dokumen',
                  onPressed: _showActions,
                  icon: Icon(LucideIcons.ellipsis, color: pal.ink, size: 19),
                ),
              ),
              const SizedBox(width: 4),
              Semantics(
                button: true,
                label: 'Simpan',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _isSaving ? null : _handleSaveTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    child: Center(
                      child: Container(
                        height: 44,
                        padding: EdgeInsets.symmetric(
                          horizontal: isNarrow ? 16 : 22,
                        ),
                        decoration: BoxDecoration(
                          color: pal.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: _isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                'Simpan',
                                style: AppTheme.jakarta(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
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
    );
  }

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

  Widget _buildPreviewCanvas(AppPalette pal) {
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
    if (showSplit && _currentZoom > 1.01) {
      _zoomController.value = Matrix4.identity();
      _currentZoom = 1.0;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.maxHeight;
        final splitX = (maxW * _splitRatio).clamp(0.0, maxW);

        return GestureDetector(
          onDoubleTap: () {
            if (_currentZoom > 1.05) {
              _resetZoom();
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
                    transformationController: _zoomController,
                    minScale: 1.0,
                    maxScale: 4.0,
                    panEnabled: _currentZoom > 1.02,
                    onInteractionUpdate: (_) {
                      final scale = _zoomController.value.getMaxScaleOnAxis();
                      if ((scale - _currentZoom).abs() > 0.04) {
                        setState(() => _currentZoom = scale);
                      }
                    },
                    onInteractionEnd: (_) {
                      final scale = _zoomController.value.getMaxScaleOnAxis();
                      if (scale <= 1.03 && _currentZoom != 1.0) {
                        _resetZoom();
                      } else if (scale != _currentZoom) {
                        setState(() => _currentZoom = scale);
                      }
                    },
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
                else if (_currentZoom > 1.05)
                  Positioned(
                    top: 10,
                    left: 10,
                    child: GestureDetector(
                      onTap: _resetZoom,
                      child: _CanvasBadgePill(
                        pal: pal,
                        label: '${_currentZoom.toStringAsFixed(1)}x · Reset',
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
                        setState(() {
                          _splitRatio = next;
                        });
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

  /// Width of a page in the filmstrip with the gap after it.
  static const _stripStep = 54.0;

  void _pickUpStripPage(int index) {
    HapticFeedback.mediumImpact();
    _stripFrom = index;
    _stripPlace = index;
    _stripStart = _stripFinger + _stripScroll.offset;
  }

  /// One tick for every place the held page passes.
  void _feelStripPlaces(double finger) {
    _stripFinger = finger;
    final from = _stripFrom;
    if (from == null) return;
    final moved = finger + _stripScroll.offset - _stripStart;
    final place = (from + (moved / _stripStep).round()).clamp(
      0,
      _controller.pages.length - 1,
    );
    if (place == _stripPlace) return;
    _stripPlace = place;
    HapticFeedback.selectionClick();
  }

  void _dropStripPage() {
    _stripFrom = null;
    HapticFeedback.lightImpact();
  }

  /// Says why this page was marked while scanning, and what can be done about it.
  Widget _buildIssueRow(AppPalette pal, String issue) {
    final isOutline = issue == PageIssue.outline.label;
    final buttonStyle = TextButton.styleFrom(
      backgroundColor: pal.track,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      minimumSize: const Size(0, 36),
      shape: const StadiumBorder(),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              isOutline
                  ? 'Tepi belum pasti'
                  : issue == PageIssue.blurry.label
                  ? 'Foto ini buram'
                  : 'Mirip halaman lain',
              style: AppTheme.jakarta(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: pal.amberLabel,
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                if (isOutline)
                  TextButton(
                    style: buttonStyle,
                    onPressed: _openCropScreen,
                    child: const Text('Atur tepi'),
                  ),
                TextButton(
                  style: buttonStyle,
                  onPressed: _controller.acceptCurrentPage,
                  child: const Text('Sudah benar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPageFilmstrip(AppPalette pal) {
    final pages = _controller.pages;
    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Listener(
                onPointerDown: (event) => _stripFinger = event.position.dx,
                onPointerMove: (event) => _feelStripPlaces(event.position.dx),
                child: ReorderableListView.builder(
                  scrollController: _stripScroll,
                  scrollDirection: Axis.horizontal,
                  buildDefaultDragHandles: true,
                  proxyDecorator: (child, _, _) =>
                      Material(color: Colors.transparent, child: child),
                  onReorderStart: _pickUpStripPage,
                  onReorderEnd: (_) => _dropStripPage(),
                  onReorderItem: _controller.reorderPagesTarget,
                  itemCount: pages.length,
                  itemBuilder: (context, idx) {
                    final page = pages[idx];
                    final isActive = idx == _controller.currentIndex;
                    final memThumb = _controller.filmstripBytesFor(page);
                    return Padding(
                      key: ValueKey('filmstrip_${page.id}'),
                      padding: const EdgeInsets.only(
                        right: 8,
                        top: 4,
                        bottom: 4,
                      ),
                      child: GestureDetector(
                        onTap: () {
                          _resetZoom();
                          _controller.selectPage(idx);
                        },
                        child: AnimatedOpacity(
                          duration: _animDuration(context, 140),
                          opacity: isActive || page.issue != null ? 1 : 0.62,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: pal.canvas,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: isActive
                                    ? pal.accent
                                    : page.issue != null
                                    ? pal.amber
                                    : pal.border,
                                width: isActive || page.issue != null ? 2 : 1,
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: SizedBox(
                                width: 40,
                                height: 52,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    _buildThumbWidget(page, memThumb, pal),
                                    if (page.issue != null)
                                      Positioned(
                                        left: 3,
                                        top: 3,
                                        child: Icon(
                                          LucideIcons.triangleAlert,
                                          size: 13,
                                          color: pal.amberLabel,
                                          shadows: [
                                            Shadow(
                                              color: pal.canvas,
                                              blurRadius: 3,
                                            ),
                                          ],
                                          semanticLabel: page.issue,
                                        ),
                                      ),
                                    Positioned(
                                      right: 2,
                                      bottom: 2,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.75,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          '${idx + 1}',
                                          style: AppTheme.jakarta(
                                            fontSize: 9.5,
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
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 6),
            Semantics(
              button: true,
              label: 'Tambah halaman baru',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _showAppendPagesSheet,
                child: SizedBox(
                  width: 48,
                  height: 60,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: pal.track,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: SizedBox(
                        width: 40,
                        height: 54,
                        child: Center(
                          child: Icon(
                            LucideIcons.plus,
                            size: 18,
                            color: pal.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // The marked pages need the room more than the hint does.
            if (pages.length > 1 &&
                pages.every((page) => page.issue == null) &&
                MediaQuery.textScalerOf(context).scale(120) + 250 <
                    MediaQuery.sizeOf(context).width) ...[
              const SizedBox(width: 8),
              Text(
                'Seret untuk urutkan',
                style: AppTheme.jakarta(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: pal.mute,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildThumbWidget(ScanPage page, Uint8List? memThumb, AppPalette pal) {
    if (memThumb != null) {
      return Image.memory(memThumb, fit: BoxFit.cover, gaplessPlayback: true);
    }
    // An edited page must not show up as the whole photo first.
    final displayFile = File(page.displayPath);
    if ((page.thumbnailPath != null || page.recipe.showsWholePhoto) &&
        displayFile.existsSync()) {
      return Image.file(
        displayFile,
        fit: BoxFit.cover,
        cacheWidth: 140,
        filterQuality: FilterQuality.low,
      );
    }
    return Container(
      color: pal.tray,
      alignment: Alignment.center,
      child: Icon(LucideIcons.fileText, size: 16, color: pal.mute),
    );
  }

  Widget _buildFilterPanel(AppPalette pal) {
    final activeFilter = _controller.currentRecipe.filter;
    final thumbs = _controller.filterThumbnails;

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
                      onTap: () => setState(
                        () => _showFineAdjustments = !_showFineAdjustments,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _showFineAdjustments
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
                              color: _showFineAdjustments
                                  ? pal.accent
                                  : pal.body,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Cahaya',
                              style: AppTheme.jakarta(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _showFineAdjustments
                                    ? pal.accent
                                    : pal.body,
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
                        value: _controller.applyFilterToAll,
                        activeThumbColor: Colors.white,
                        activeTrackColor: pal.sage,
                        onChanged: _controller.setApplyFilterToAll,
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
                  onTap: () => _controller.setFilter(filter),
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
          if (_showFineAdjustments) ...[
            const SizedBox(height: 10),
            _buildFineAdjustmentSliders(pal),
          ],
        ],
      ),
    );
  }

  IconData _iconForFilter(DocumentFilter filter) {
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

  Widget _buildFineAdjustmentSliders(AppPalette pal) {
    final recipe = _controller.currentRecipe;
    final hasDelta = recipe.brightness != 0.0 || recipe.contrast != 1.0;

    return Column(
      children: [
        Row(
          children: [
            Icon(LucideIcons.sun, size: 14, color: pal.body),
            const SizedBox(width: 8),
            SizedBox(
              width: 68,
              child: Text(
                'Kecerahan',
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
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  activeTrackColor: pal.sage,
                  inactiveTrackColor: pal.track,
                  thumbColor: pal.sage,
                ),
                child: Slider(
                  value: recipe.brightness.clamp(-0.6, 0.6),
                  min: -0.6,
                  max: 0.6,
                  onChangeStart: (_) => _controller.beginContinuousAdjustment(),
                  onChanged: (v) =>
                      _controller.updateBrightnessContrast(brightness: v),
                  onChangeEnd: (_) => _controller.endContinuousAdjustment(),
                ),
              ),
            ),
          ],
        ),
        Row(
          children: [
            Icon(LucideIcons.contrast, size: 14, color: pal.body),
            const SizedBox(width: 8),
            SizedBox(
              width: 68,
              child: Text(
                'Kontras',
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
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  activeTrackColor: pal.sage,
                  inactiveTrackColor: pal.track,
                  thumbColor: pal.sage,
                ),
                child: Slider(
                  value: recipe.contrast.clamp(0.6, 1.6),
                  min: 0.6,
                  max: 1.6,
                  onChangeStart: (_) => _controller.beginContinuousAdjustment(),
                  onChanged: (v) =>
                      _controller.updateBrightnessContrast(contrast: v),
                  onChangeEnd: (_) => _controller.endContinuousAdjustment(),
                ),
              ),
            ),
            if (hasDelta)
              TextButton(
                onPressed: _controller.resetBrightnessContrast,
                child: Text(
                  'Reset',
                  style: AppTheme.jakarta(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: pal.amberLabel,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildBottomToolDock(AppPalette pal) {
    final hasSig = _controller.currentPage.hasSignatures;
    final hasOcr =
        _controller.currentPage.cachedOcr != null &&
        _controller.currentPage.cachedOcr!.fullText.trim().isNotEmpty;

    return Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _DockToolItem(
            pal: pal,
            icon: LucideIcons.slidersHorizontal,
            label: 'Filter',
            isActive: _showFilterPanel,
            onTap: () => setState(() => _showFilterPanel = !_showFilterPanel),
          ),
          _DockToolItem(
            pal: pal,
            icon: LucideIcons.crop,
            label: 'Potong',
            isActive: _controller.currentRecipe.cropQuad != null,
            onTap: _openCropScreen,
          ),
          _DockToolItem(
            pal: pal,
            icon: LucideIcons.rotateCw,
            label: 'Putar',
            onTap: _controller.rotateClockwise,
          ),
          _DockToolItem(
            pal: pal,
            icon: LucideIcons.penTool,
            label: 'TTD',
            isActive: hasSig,
            onTap: () => _openInspector(InspectorTab.sign),
          ),
          _DockToolItem(
            pal: pal,
            icon: LucideIcons.scanText,
            label: 'OCR Teks',
            isActive: hasOcr,
            onTap: () => _openInspector(InspectorTab.ocr),
          ),
          _DockToolItem(
            pal: pal,
            icon: LucideIcons.trash2,
            label: 'Hapus',
            isDestructive: true,
            onTap: _handleDeleteCurrentPage,
          ),
        ],
      ),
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

class _DockToolItem extends StatelessWidget {
  final AppPalette pal;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isActive;
  final bool isDestructive;

  const _DockToolItem({
    required this.pal,
    required this.icon,
    required this.label,
    required this.onTap,
    this.isActive = false,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final Color fg = isDestructive
        ? pal.danger
        : (isActive ? pal.ink : pal.body);

    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 54),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isActive ? pal.track : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Icon(icon, size: 21, color: fg),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: AppTheme.jakarta(
                      fontSize: 11,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditorSheetTile extends StatelessWidget {
  final AppPalette pal;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _EditorSheetTile({
    required this.pal,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: pal.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Icon(icon, color: iconColor, size: 24),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTheme.jakarta(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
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
              Icon(LucideIcons.chevronRight, size: 18, color: pal.mute),
            ],
          ),
        ),
      ),
    );
  }
}
