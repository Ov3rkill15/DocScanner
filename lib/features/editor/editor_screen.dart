import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../config/app_theme.dart';
import '../../models/scan_document.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/scan_session.dart';
import '../../services/settings_service.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/motion.dart';
import '../../widgets/notice.dart';
import '../../widgets/unlock_document.dart';
import '../crop/crop_screen.dart';
import '../export/export_sheet.dart';
import '../groups/group_dialogs.dart';
import '../inspector/inspector_screen.dart';
import '../camera/scan_pages.dart';
import 'editor_controller.dart';
import 'editor_dialogs.dart';
import 'editor_tool_dock.dart';
import 'editor_top_bar.dart';
import 'filter_panel.dart';
import 'page_filmstrip.dart';
import 'page_issue_row.dart';
import 'page_overview_sheet.dart';
import 'preview_canvas.dart';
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
  late final EditorController _controller;
  late final bool _ownsController;
  final NativeScannerChannel _scannerChannel = NativeScannerChannel();
  final FileService _fileService = FileService();
  final ImagePicker _imagePicker = ImagePicker();

  bool _showFilterPanel = true;
  bool _showFineAdjustments = false;
  bool _isSaving = false;

  /// Pages scanned from inside the editor; whoever opened it takes care of the others.
  final List<String> _scannedPaths = [];
  bool _routeListenerAttached = false;

  final PreviewZoom _zoom = PreviewZoom();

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

  @override
  void dispose() {
    _zoom.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    ScanSession.release(_scannedPaths);
    super.dispose();
  }

  /// Shows another page, and all of it.
  void _selectPage(int index) {
    _zoom.reset();
    _controller.selectPage(index);
  }

  /// Whether the editor may close now, after asking about what is not saved.
  Future<bool> _confirmExitIfNeeded() async {
    if (!_controller.hasUnsavedChanges) return true;
    if (_controller.isNewScanSession) return confirmDiscardScan(context);
    final choice = await askToSaveChanges(context);
    if (choice == LeaveChoice.save) {
      final saved = await _controller.persistToLibrary();
      if (mounted) Navigator.pop(context, saved);
      return false;
    }
    return choice == LeaveChoice.discard;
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
  Future<T?> _whileSaving<T>(
    Future<T> Function() action, {
    String failure = 'Gagal menyimpan.',
  }) async {
    setState(() => _isSaving = true);
    try {
      return await action();
    } catch (e) {
      if (mounted) showFailure(context, failure, error: e);
      return null;
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<ScanDocument?> _save() async {
    final saved = await _whileSaving(_controller.persistToLibrary);
    if (saved != null && mounted) {
      showDone(context, '"${saved.name}" tersimpan');
    }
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
    showDone(
      context,
      'Masuk ke "${target.name}", sekarang ${target.pageCount} halaman'
      '${target.isLocked && !picked.target.isLocked ? ' dan terkunci' : ''}',
    );
    if (movesAll) Navigator.pop(context, target);
  }

  Future<void> _promptExtractCurrentPage() async {
    if (_controller.pageCount <= 1) return;
    final page = _controller.currentIndex + 1;
    final name = await askDocumentName(
      context,
      title: 'Pisahkan halaman $page',
      titleSize: 16.5,
      initial: '${_controller.documentName}_Hal$page',
      action: 'Pisahkan',
      decoration: const InputDecoration(labelText: 'Nama dokumen baru'),
    );
    if (name == null || !mounted) return;
    final document = await _whileSaving(
      () => _controller.extractCurrentPageToNewGroup(name),
      failure: 'Gagal memisahkan halaman.',
    );
    if (document != null && mounted) {
      showDone(context, 'Halaman jadi dokumen sendiri: "${document.name}"');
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
        showFailure(context, 'Dokumen gagal dihapus.', error: e);
        return;
      }
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _addPages() async {
    final source = await askPageSource(context);
    if (!mounted || source == null) return;
    try {
      final List<String> paths;
      switch (source) {
        case PageSource.scan:
          paths = await scanPages(context, _scannerChannel);
          _scannedPaths.addAll(paths);
        case PageSource.gallery:
          final picked = await _imagePicker.pickMultiImage();
          paths = [for (final photo in picked) photo.path];
      }
      if (paths.isNotEmpty && mounted) _controller.appendImagePaths(paths);
    } catch (e) {
      if (!mounted) return;
      showFailure(context, switch (source) {
        PageSource.scan => 'Gagal memindai halaman tambahan.',
        PageSource.gallery => 'Gagal mengimpor foto.',
      }, error: e);
    }
  }

  Future<void> _showAllPages() async {
    final action = await showPageOverview(
      context,
      _controller,
      onSelect: _selectPage,
    );
    if (!mounted) return;
    switch (action) {
      case PageOverviewAction.separate:
        await _promptExtractCurrentPage();
      case PageOverviewAction.add:
        await _addPages();
      case null:
    }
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
                    EditorTopBar(
                      controller: _controller,
                      isSaving: _isSaving,
                      onBack: _handleBackTap,
                      onShowPages: _showAllPages,
                      onShowActions: _showActions,
                      onSave: _handleSaveTap,
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                        child: RepaintBoundary(
                          child: PreviewCanvas(
                            controller: _controller,
                            zoom: _zoom,
                          ),
                        ),
                      ),
                    ),
                    if (_controller.currentPage.issue case final issue?)
                      PageIssueRow(
                        issue,
                        onCrop: _openCropScreen,
                        onAccept: _controller.acceptCurrentPage,
                      ),
                    PageFilmstrip(
                      controller: _controller,
                      onSelect: _selectPage,
                      onAdd: _addPages,
                    ),
                    AnimatedSize(
                      duration: motionTime(context, 180),
                      curve: Curves.easeOutCubic,
                      child: _showFilterPanel
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                              child: FilterPanel(
                                controller: _controller,
                                showsLight: _showFineAdjustments,
                                onToggleLight: () => setState(
                                  () => _showFineAdjustments =
                                      !_showFineAdjustments,
                                ),
                              ),
                            )
                          : const SizedBox(height: 8),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.2,
                        child: EditorToolDock(
                          controller: _controller,
                          isFilterOpen: _showFilterPanel,
                          onFilter: () => setState(
                            () => _showFilterPanel = !_showFilterPanel,
                          ),
                          onCrop: _openCropScreen,
                          onInspect: _openInspector,
                          onDelete: _handleDeleteCurrentPage,
                        ),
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
}
