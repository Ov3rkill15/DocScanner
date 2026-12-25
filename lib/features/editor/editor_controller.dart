import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../models/recipe_extensions.dart';
import '../../models/scan_document.dart';
import '../../models/scan_page.dart';
import '../../services/file_service.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/scan_session.dart';
import '../../src/rust/pipeline/recipe.dart';
import '../camera/captured_page.dart';
import '../crop/crop_screen.dart';
import '../inspector/inspector_screen.dart';

class _EditorSnapshot {
  final List<ScanPage> pages;
  final int currentIndex;
  final bool applyFilterToAll;

  const _EditorSnapshot({
    required this.pages,
    required this.currentIndex,
    required this.applyFilterToAll,
  });
}

/// Non-destructive state controller for Screen 03 (Editor Pro).
/// Optimized for 120Hz responsiveness: defers heavy FFI renders until route transition settles,
/// renders single preview by default (rendering "Before" only when Compare Mode is active),
/// and reuses on-disk thumbnails to avoid N-page FFI bursts when opening a photo group.
class EditorController extends ChangeNotifier {
  static const int _maxUndoDepth = 40;

  final RustImagingService _imagingService;
  final FileService _fileService;
  final bool autoRenderPreviews;

  String? _documentId;
  String _documentName;
  String _category;
  final String? _groupId;
  List<String> _tags;
  bool _isLocked;
  final DateTime _createdAt;
  final String? _existingPdfPath;
  bool _isNewScanSession;

  List<ScanPage> _pages;
  int _currentIndex;
  bool _applyFilterToAll = false;
  bool _compareModeEnabled = false;
  bool _hasUnsavedChanges;
  bool _initialPreviewStarted = false;

  final List<_EditorSnapshot> _undoStack = [];
  final List<_EditorSnapshot> _redoStack = [];
  _EditorSnapshot? _gestureBaseSnapshot;

  Uint8List? _filteredPreviewBytes;
  Uint8List? _originalPreviewBytes;
  bool _isRenderingPreview = false;
  String? _lastRenderError;

  String? _filterThumbsGeometryKey;
  Map<DocumentFilter, Uint8List> _filterThumbnails = const {};
  final Map<String, Uint8List> _filmstripCache = {};

  int _previewSeq = 0;
  Timer? _debounceTimer;
  bool _disposed = false;
  bool _viewsStored = false;

  /// Pages added while this document was open.
  final Set<String> _addedPageIds = {};

  EditorController._({
    required List<ScanPage> pages,
    required String documentName,
    String? documentId,
    String category = DocumentCategories.document,
    String? groupId,
    List<String>? tags,
    String? smartTag,
    bool isLocked = false,
    DateTime? createdAt,
    String? existingPdfPath,
    required bool isNewScanSession,
    int initialIndex = 0,
    bool initialHasUnsavedChanges = false,
    RustImagingService? imagingService,
    FileService? fileService,
    this.autoRenderPreviews = true,
    bool deferInitialRender = false,
  })  : assert(pages.isNotEmpty, 'EditorController requires at least 1 page'),
        _pages = pages,
        _documentId = documentId,
        _documentName = documentName,
        _category = category,
        _groupId = groupId,
        _tags = tags != null
            ? List<String>.from(tags)
            : (smartTag != null && smartTag.trim().isNotEmpty
                ? [smartTag.trim()]
                : <String>[]),
        _isLocked = isLocked,
        _createdAt = createdAt ?? DateTime.now(),
        _existingPdfPath = existingPdfPath,
        _isNewScanSession = isNewScanSession,
        _currentIndex = initialIndex.clamp(0, pages.length - 1),
        _hasUnsavedChanges = initialHasUnsavedChanges,
        _imagingService = imagingService ?? RustImagingService(),
        _fileService = fileService ?? FileService() {
    _reindexPages();
    if (autoRenderPreviews && !deferInitialRender) {
      _initialPreviewStarted = true;
      schedulePreviewRefresh(immediate: true);
    }
  }

  /// Creates an [EditorController] for an existing persisted [ScanDocument].
  factory EditorController.fromDocument(
    ScanDocument document, {
    int initialIndex = 0,
    RustImagingService? imagingService,
    FileService? fileService,
    bool autoRenderPreviews = true,
    bool deferInitialRender = false,
  }) {
    final clonedPages = document.pages.map(_clonePage).toList();
    return EditorController._(
      pages: clonedPages,
      documentId: document.id,
      documentName: document.name,
      category: document.category,
      groupId: document.groupId,
      tags: document.tags,
      isLocked: document.isLocked,
      createdAt: document.createdAt,
      existingPdfPath: document.pdfPath,
      isNewScanSession: false,
      initialIndex: initialIndex,
      initialHasUnsavedChanges: false,
      imagingService: imagingService,
      fileService: fileService,
      autoRenderPreviews: autoRenderPreviews,
      deferInitialRender: deferInitialRender,
    );
  }

  /// Creates an [EditorController] from newly captured or imported raw image paths.
  factory EditorController.fromImagePaths(
    List<String> imagePaths, {
    String? documentId,
    List<String>? pageIds,
    String? documentName,
    String category = DocumentCategories.document,
    String? groupId,
    String? smartTag,
    DocumentFilter initialFilter = DocumentFilter.original,
    bool isNewScanSession = true,
    RustImagingService? imagingService,
    FileService? fileService,
    bool autoRenderPreviews = true,
    bool deferInitialRender = false,
  }) {
    const uuid = Uuid();
    final pages = <ScanPage>[];
    for (int i = 0; i < imagePaths.length; i++) {
      final path = imagePaths[i];
      final id =
          (pageIds != null && i < pageIds.length && pageIds[i].isNotEmpty)
              ? FileService.sanitizeIdentifier(pageIds[i])
              : 'p_${uuid.v4().replaceAll('-', '').substring(0, 12)}';
      pages.add(
        ScanPage(
          id: id,
          imagePath: path,
          orderIndex: i,
          issue: ScanSession.issueOf(path),
          recipe: PageEditRecipeExt.defaultsForSource(
            path,
            filter: initialFilter,
          ),
        ),
      );
    }

    final defaultTitle = documentName?.trim().isNotEmpty == true
        ? documentName!.trim()
        : 'Scan_${DateFormat('ddMMM_HHmm').format(DateTime.now())}';

    return EditorController._(
      pages: pages,
      documentId: documentId,
      documentName: defaultTitle,
      category: category,
      groupId: groupId,
      smartTag: smartTag,
      isNewScanSession: isNewScanSession,
      initialHasUnsavedChanges: isNewScanSession,
      imagingService: imagingService,
      fileService: fileService,
      autoRenderPreviews: autoRenderPreviews,
      deferInitialRender: deferInitialRender,
    );
  }

  String? get groupId => _groupId;
  List<ScanPage> get pages => List<ScanPage>.unmodifiable(_pages);
  int get pageCount => _pages.length;
  int get currentIndex => _currentIndex;
  ScanPage get currentPage => _pages[_currentIndex];
  PageEditRecipe get currentRecipe => currentPage.recipe;

  String? get documentId => _documentId;
  String get documentName => _documentName;
  String get category => _category;
  List<String> get tags => List<String>.unmodifiable(_tags);
  String? get smartTag => _tags.isEmpty ? null : _tags.first;
  bool get isLocked => _isLocked;
  bool get isNewScanSession => _isNewScanSession;
  bool get applyFilterToAll => _applyFilterToAll;
  bool get compareModeEnabled => _compareModeEnabled;
  bool get hasUnsavedChanges => _hasUnsavedChanges;

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  Uint8List? get filteredPreviewBytes => _filteredPreviewBytes;
  Uint8List? get originalPreviewBytes => _originalPreviewBytes;
  bool get isRenderingPreview => _isRenderingPreview;
  String? get lastRenderError => _lastRenderError;
  Map<DocumentFilter, Uint8List> get filterThumbnails => _filterThumbnails;

  Uint8List? filmstripBytesFor(ScanPage page) {
    return _filmstripCache['${page.id}_${page.recipe.shortHash}'] ??
        _scanPictureFor(page);
  }

  /// Best picture of the page as it is now that needs no work: the camera's own for a fresh
  /// scan, otherwise the filmstrip's when the page has no thumbnail on disk.
  Uint8List? quickPictureFor(ScanPage page) =>
      _scanPictureFor(page) ??
      (page.thumbnailPath == null ? filmstripBytesFor(page) : null);

  /// The camera's picture, as long as the page still has the crop it was made with.
  static Uint8List? _scanPictureFor(ScanPage page) {
    final crop = ScanSession.cropOf(page.imagePath);
    final recipe = page.recipe;
    final unchanged = crop != null &&
        listEquals(crop.corners, recipe.cropQuad) &&
        crop.quarterTurns == recipe.rotationQuarters &&
        recipe.fineAngleDeg == 0;
    return unchanged ? ScanSession.thumbnailOf(page.imagePath) : null;
  }

  /// Called by EditorScreen once the route entrance transition completes so 120Hz slide/fade stays silky.
  void startInitialPreviewIfNeeded() {
    if (_initialPreviewStarted || !autoRenderPreviews || _disposed) return;
    _initialPreviewStarted = true;
    schedulePreviewRefresh(immediate: true);
  }

  /// Gallery photos and older documents have no small copy yet, so their pages open slowly.
  Future<void> _storeMissingViews() async {
    if (_viewsStored) return;
    _viewsStored = true;
    try {
      final blurred = await _imagingService.storeMissingViews(
        [for (final page in _pages) page.recipe.sourcePath],
      );
      _markBlurred(blurred.toSet());
    } catch (e) {
      // Pages only stay slower to open.
      debugPrint('EditorController: $e');
    }
  }

  /// Photos from the gallery or Google's scanner get the mark that our camera gives its own.
  /// Pages that were in the library before are left alone.
  void _markBlurred(Set<String> photos) {
    var changed = false;
    for (final page in _pages) {
      final isNew = _isNewScanSession ||
          _addedPageIds.contains(page.id) && _hasUnsavedChanges;
      if (isNew &&
          page.issue == null &&
          photos.contains(page.recipe.sourcePath)) {
        page.issue = PageIssue.blurry.label;
        changed = true;
      }
    }
    if (changed) _notifySafely();
  }

  void setCompareMode(bool enabled) {
    if (_compareModeEnabled == enabled) return;
    _compareModeEnabled = enabled;
    _notifySafely();
    if (enabled && _originalPreviewBytes == null && autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    super.dispose();
  }

  static ScanPage _clonePage(ScanPage page) {
    return page.copyWith(
      recipe: page.recipe.copyWith(
        signatures: page.recipe.signatures.map((s) => s.copyWith()).toList(),
      ),
    );
  }

  _EditorSnapshot _captureSnapshot() {
    return _EditorSnapshot(
      pages: _pages.map(_clonePage).toList(),
      currentIndex: _currentIndex,
      applyFilterToAll: _applyFilterToAll,
    );
  }

  void _pushUndoSnapshot([_EditorSnapshot? explicit]) {
    _undoStack.add(explicit ?? _captureSnapshot());
    if (_undoStack.length > _maxUndoDepth) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _hasUnsavedChanges = true;
  }

  void _restoreSnapshot(_EditorSnapshot snapshot) {
    _pages = snapshot.pages.map(_clonePage).toList();
    _currentIndex = snapshot.currentIndex.clamp(0, _pages.length - 1);
    _applyFilterToAll = snapshot.applyFilterToAll;
    _reindexPages();
    _filterThumbsGeometryKey = null;
  }

  void _reindexPages() {
    for (int i = 0; i < _pages.length; i++) {
      _pages[i].orderIndex = i;
    }
  }

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void setDocumentMetadata({
    String? name,
    String? category,
    String? smartTag,
    bool clearSmartTag = false,
  }) {
    bool changed = false;
    if (name != null &&
        name.trim().isNotEmpty &&
        name.trim() != _documentName) {
      _documentName = name.trim();
      changed = true;
    }
    if (category != null && category != _category) {
      _category = category;
      changed = true;
    }
    if (clearSmartTag && _tags.isNotEmpty) {
      _tags = <String>[];
      changed = true;
    } else if (smartTag != null) {
      final trimmed = smartTag.trim();
      final nextTags = trimmed.isEmpty ? <String>[] : <String>[trimmed];
      if (!listEquals(nextTags, _tags)) {
        _tags = nextTags;
        changed = true;
      }
    }
    if (changed) {
      _hasUnsavedChanges = true;
      _notifySafely();
    }
  }

  void selectPage(int index) {
    final clamped = index.clamp(0, _pages.length - 1);
    if (clamped == _currentIndex) return;
    _currentIndex = clamped;
    _filteredPreviewBytes = null;
    _originalPreviewBytes = null;
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  void undo() {
    if (!canUndo) return;
    _redoStack.add(_captureSnapshot());
    final previous = _undoStack.removeLast();
    _restoreSnapshot(previous);
    _hasUnsavedChanges = _undoStack.isNotEmpty || _isNewScanSession;
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  void redo() {
    if (!canRedo) return;
    _undoStack.add(_captureSnapshot());
    final next = _redoStack.removeLast();
    _restoreSnapshot(next);
    _hasUnsavedChanges = true;
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  void setFilter(DocumentFilter filter) {
    if (!_applyFilterToAll && currentRecipe.filter == filter) return;
    if (_applyFilterToAll && _pages.every((p) => p.recipe.filter == filter)) {
      return;
    }
    _pushUndoSnapshot();
    if (_applyFilterToAll) {
      for (int i = 0; i < _pages.length; i++) {
        _pages[i] = _pages[i].copyWith(
          recipe: _pages[i].recipe.copyWith(filter: filter),
          clearThumbnail: true,
        );
      }
    } else {
      _pages[_currentIndex] = currentPage.copyWith(
        recipe: currentRecipe.copyWith(filter: filter),
        clearThumbnail: true,
      );
    }
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  void setApplyFilterToAll(bool enabled) {
    if (_applyFilterToAll == enabled) return;
    final activeFilter = currentRecipe.filter;
    final needsBatchSync =
        enabled && _pages.any((p) => p.recipe.filter != activeFilter);
    if (needsBatchSync) {
      _pushUndoSnapshot();
      _applyFilterToAll = true;
      for (int i = 0; i < _pages.length; i++) {
        _pages[i] = _pages[i].copyWith(
          recipe: _pages[i].recipe.copyWith(filter: activeFilter),
          clearThumbnail: true,
        );
      }
    } else {
      _applyFilterToAll = enabled;
    }
    _notifySafely();
    if (autoRenderPreviews && needsBatchSync) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  /// Increments [rotationQuarters] clockwise without touching [imagePath], [filter], or [cropQuad].
  void rotateClockwise() {
    _pushUndoSnapshot();
    final nextQuarters = (currentRecipe.rotationQuarters + 1) % 4;
    _pages[_currentIndex] = currentPage.copyWith(
      recipe: currentRecipe.copyWith(rotationQuarters: nextQuarters),
      clearOcr: true,
      clearThumbnail: true,
    );
    _filterThumbsGeometryKey = null;
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  void applyCropResult(CropScreenResult result) {
    _pushUndoSnapshot();
    _pages[_currentIndex] = currentPage.copyWith(
      recipe: currentRecipe.copyWith(
        cropQuad: result.cropQuad,
        rotationQuarters: result.rotationQuarters % 4,
      ),
      clearOcr: true,
      clearThumbnail: true,
      clearIssue: currentPage.issue == PageIssue.outline.label,
    );
    _filterThumbsGeometryKey = null;
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  /// The user looked at the current page and it is fine. Kept right away, without saving the rest.
  Future<void> acceptCurrentPage() async {
    final page = currentPage..issue = null;
    _notifySafely();
    if (_documentId case final id?) {
      await _fileService.clearPageIssue(id, page.id);
    }
  }

  void beginContinuousAdjustment() {
    _gestureBaseSnapshot ??= _captureSnapshot();
  }

  void updateBrightnessContrast({
    double? brightness,
    double? contrast,
  }) {
    final nextB = (brightness ?? currentRecipe.brightness).clamp(-1.0, 1.0);
    final nextC = (contrast ?? currentRecipe.contrast).clamp(0.5, 2.0);
    if (nextB == currentRecipe.brightness && nextC == currentRecipe.contrast) {
      return;
    }
    if (_gestureBaseSnapshot == null) {
      _pushUndoSnapshot();
    } else {
      _hasUnsavedChanges = true;
    }
    _pages[_currentIndex] = currentPage.copyWith(
      recipe: currentRecipe.copyWith(
        brightness: nextB,
        contrast: nextC,
      ),
      clearThumbnail: true,
    );
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: false);
    }
  }

  void endContinuousAdjustment() {
    final base = _gestureBaseSnapshot;
    _gestureBaseSnapshot = null;
    if (base == null) return;
    final prevPage = base.pages[base.currentIndex];
    final curPage = _pages[_currentIndex];
    if (prevPage.recipe.brightness != curPage.recipe.brightness ||
        prevPage.recipe.contrast != curPage.recipe.contrast) {
      _pushUndoSnapshot(base);
      _notifySafely();
    }
  }

  void resetBrightnessContrast() {
    if (currentRecipe.brightness == 0.0 && currentRecipe.contrast == 1.0) {
      return;
    }
    _pushUndoSnapshot();
    _pages[_currentIndex] = currentPage.copyWith(
      recipe: currentRecipe.copyWith(brightness: 0.0, contrast: 1.0),
      clearThumbnail: true,
    );
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  void applyInspectorResult(InspectorResult result) {
    final prevSigs = currentRecipe.signatures;
    final nextSigs = result.updatedSignatures;
    final sigChanged = prevSigs.length != nextSigs.length ||
        !_sameSignatures(prevSigs, nextSigs);
    final ocrChanged = result.updatedOcr != currentPage.cachedOcr;

    if (!sigChanged && !ocrChanged) return;

    if (sigChanged) {
      _pushUndoSnapshot();
    } else {
      _hasUnsavedChanges = true;
    }

    _pages[_currentIndex] = currentPage.copyWith(
      recipe: sigChanged
          ? currentRecipe.copyWith(
              signatures: nextSigs.map((s) => s.copyWith()).toList(),
            )
          : currentRecipe,
      cachedOcr: result.updatedOcr,
      clearThumbnail: sigChanged,
    );
    _notifySafely();
    if (autoRenderPreviews && sigChanged) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  bool _sameSignatures(
    List<SignaturePlacement> a,
    List<SignaturePlacement> b,
  ) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].signaturePngPath != b[i].signaturePngPath ||
          a[i].centerX != b[i].centerX ||
          a[i].centerY != b[i].centerY ||
          a[i].widthRatio != b[i].widthRatio ||
          a[i].rotationDeg != b[i].rotationDeg ||
          a[i].tintArgb != b[i].tintArgb ||
          a[i].opacity != b[i].opacity) {
        return false;
      }
    }
    return true;
  }

  void reorderPages(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _pages.length) return;
    int target = newIndex;
    if (target > oldIndex) target--;
    reorderPagesTarget(oldIndex, target);
  }

  void reorderPagesTarget(int oldIndex, int targetIndex) {
    if (oldIndex < 0 || oldIndex >= _pages.length) return;
    final target = targetIndex.clamp(0, _pages.length - 1);
    if (oldIndex == target) return;

    _pushUndoSnapshot();
    final activeId = currentPage.id;
    final moved = _pages.removeAt(oldIndex);
    _pages.insert(target, moved);
    _reindexPages();
    final updatedActive = _pages.indexWhere((p) => p.id == activeId);
    if (updatedActive >= 0) {
      _currentIndex = updatedActive;
    }
    _notifySafely();
  }

  bool deletePageAt(int index) {
    if (_pages.length <= 1 || index < 0 || index >= _pages.length) {
      return false;
    }
    _pushUndoSnapshot();
    _pages.removeAt(index);
    _reindexPages();
    if (_currentIndex >= _pages.length) {
      _currentIndex = _pages.length - 1;
    } else if (index < _currentIndex) {
      _currentIndex = (_currentIndex - 1).clamp(0, _pages.length - 1);
    }
    _filteredPreviewBytes = null;
    _originalPreviewBytes = null;
    _filterThumbsGeometryKey = null;
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
    return true;
  }

  void appendImagePaths(List<String> newPaths) {
    final valid = newPaths.where((p) => p.trim().isNotEmpty).toList();
    if (valid.isEmpty) return;

    _pushUndoSnapshot();
    const uuid = Uuid();
    final defaultFilter =
        _applyFilterToAll ? currentRecipe.filter : DocumentFilter.original;

    for (final path in valid) {
      final id = 'p_${uuid.v4().replaceAll('-', '').substring(0, 12)}';
      _addedPageIds.add(id);
      _pages.add(
        ScanPage(
          id: id,
          imagePath: path,
          orderIndex: _pages.length,
          issue: ScanSession.issueOf(path),
          recipe: PageEditRecipeExt.defaultsForSource(
            path,
            filter: defaultFilter,
          ),
        ),
      );
    }
    _viewsStored = false;
    _reindexPages();
    _currentIndex = _pages.length - 1;
    _filteredPreviewBytes = null;
    _originalPreviewBytes = null;
    _filterThumbsGeometryKey = null;
    _notifySafely();
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
  }

  void schedulePreviewRefresh({bool immediate = false}) {
    _debounceTimer?.cancel();
    if (immediate) {
      unawaited(_refreshPreviewsNow());
    } else {
      _debounceTimer = Timer(
        const Duration(milliseconds: 45),
        () => unawaited(_refreshPreviewsNow()),
      );
    }
  }

  String _geometryKeyFor(PageEditRecipe r) {
    final quadPart = r.cropQuad
            ?.map(
                (pt) => '${pt.x.toStringAsFixed(4)},${pt.y.toStringAsFixed(4)}')
            .join('|') ??
        'full';
    return '${r.sourcePath}|q:${r.rotationQuarters}|a:${r.fineAngleDeg.toStringAsFixed(2)}|$quadPart';
  }

  Future<void> _refreshPreviewsNow() async {
    if (_disposed || _pages.isEmpty) return;
    final seq = ++_previewSeq;
    final page = currentPage;
    final recipe = page.recipe;

    _isRenderingPreview = true;
    _lastRenderError = null;
    _notifySafely();

    try {
      // 1. Primary 1080px preview (crisp on FHD+ AMOLED while ~40% lighter than 1280px)
      final filtered = await _imagingService.renderPagePreview(
        recipe,
        maxDimension: 1080,
        jpegQuality: 83,
      );
      if (_disposed || seq != _previewSeq) return;

      final isUnfiltered = recipe.filter == DocumentFilter.original &&
          recipe.brightness == 0.0 &&
          recipe.contrast == 1.0;

      Uint8List? beforeBytes;
      if (isUnfiltered) {
        beforeBytes = filtered;
      } else if (_compareModeEnabled) {
        final baseRecipe = recipe.copyWith(
          filter: DocumentFilter.original,
          brightness: 0.0,
          contrast: 1.0,
        );
        beforeBytes = await _imagingService.renderPagePreview(
          baseRecipe,
          maxDimension: 1080,
          jpegQuality: 80,
        );
        if (_disposed || seq != _previewSeq) return;
      }

      _filteredPreviewBytes = filtered;
      _originalPreviewBytes = beforeBytes;
      _isRenderingPreview = false;
      _notifySafely();

      // 2. Render 5 filter tiles in one parallel Rust call if geometry/source changed.
      final geomKey = _geometryKeyFor(recipe);
      if (_filterThumbsGeometryKey != geomKey || _filterThumbnails.isEmpty) {
        final tiles = await _imagingService.renderFilterThumbnails(
          recipe,
          thumbWidth: 144,
        );
        if (_disposed || seq != _previewSeq) return;
        _filterThumbsGeometryKey = geomKey;
        _filterThumbnails = {
          for (final item in tiles) item.filter: item.jpegBytes,
        };
        _notifySafely();
      }

      // 3. Refresh missing filmstrip thumbnails (skips pages that already have on-disk thumbnails).
      await _warmMissingFilmstripThumbnails(seq);
      if (!_disposed) await _storeMissingViews();
    } catch (e) {
      if (_disposed || seq != _previewSeq) return;
      _isRenderingPreview = false;
      _lastRenderError = e.toString();
      _notifySafely();
    }
  }

  Future<void> _warmMissingFilmstripThumbnails(int seq) async {
    bool addedAny = false;
    for (final page in List<ScanPage>.from(_pages)) {
      if (_disposed || seq != _previewSeq) return;
      // If an up-to-date on-disk thumbnail already exists, use Image.file directly (zero FFI work).
      if (page.thumbnailPath != null &&
          File(page.thumbnailPath!).existsSync()) {
        continue;
      }
      final key = '${page.id}_${page.recipe.shortHash}';
      if (_filmstripCache.containsKey(key)) continue;
      if (!File(page.recipe.sourcePath).existsSync()) continue;
      try {
        final thumb = await _imagingService.renderPagePreview(
          page.recipe,
          maxDimension: 160,
          jpegQuality: 72,
        );
        if (_disposed) return;
        _filmstripCache[key] = thumb;
        addedAny = true;
      } catch (_) {}
    }
    if (addedAny) {
      _notifySafely();
    }
  }

  /// Saves raw original captures into `<appDocs>/DocScanner/<docId>/orig_<pageId>.<ext>`,
  /// generates recipe-hashed thumbnails via Rust, and atomically persists `documents.json`.
  Future<ScanDocument> persistToLibrary() async {
    const uuid = Uuid();
    final docId = (_documentId != null && _documentId!.trim().isNotEmpty)
        ? FileService.sanitizeIdentifier(_documentId!)
        : 'doc_${uuid.v4().replaceAll('-', '').substring(0, 12)}';
    _documentId = docId;

    final folderPath = await _fileService.createDocumentFolder(docId);
    final persistedPages = <ScanPage>[];
    final copiedFrom = <String>[];

    for (int i = 0; i < _pages.length; i++) {
      final page = _pages[i];
      final safePageId = FileService.sanitizeIdentifier(page.id);
      String permanentSource = page.imagePath;

      final alreadyInsideDocFolder =
          p.equals(p.dirname(permanentSource), folderPath) &&
              File(permanentSource).existsSync();

      if (!alreadyInsideDocFolder && File(page.imagePath).existsSync()) {
        permanentSource = await _fileService.saveImageToDocument(
          docId,
          page.imagePath,
          safePageId,
        );
        copiedFrom.add(page.imagePath);
      }

      final updatedRecipe = (page.recipe.sourcePath == page.imagePath ||
              !File(page.recipe.sourcePath).existsSync())
          ? page.recipe.copyWith(sourcePath: permanentSource)
          : page.recipe;

      persistedPages.add(
        page.copyWith(
          id: safePageId,
          imagePath: permanentSource,
          orderIndex: i,
          recipe: updatedRecipe,
        ),
      );
    }

    _pages = persistedPages;

    final doc = ScanDocument(
      id: docId,
      name: _documentName,
      folderPath: folderPath,
      category: _category,
      groupId: _groupId,
      tags: _tags,
      isLocked: _isLocked,
      pdfPath: _existingPdfPath,
      createdAt: _createdAt,
      updatedAt: DateTime.now(),
      pages: _pages.map(_clonePage).toList(),
    );

    try {
      await _imagingService.refreshDocumentThumbnails(doc);
      for (int i = 0; i < _pages.length && i < doc.pages.length; i++) {
        _pages[i].thumbnailPath = doc.pages[i].thumbnailPath;
      }
    } catch (_) {}

    final allDocs = await _fileService.loadDocuments();
    final existingIdx = allDocs.indexWhere((d) => d.id == docId);
    if (existingIdx >= 0) {
      allDocs[existingIdx] = doc;
    } else {
      allDocs.insert(0, doc);
    }
    await _fileService.saveDocuments(allDocs);
    await ScanSession.markSaved(copiedFrom);

    _isNewScanSession = false;
    _hasUnsavedChanges = false;
    _notifySafely();
    return doc;
  }

  /// Appends either all pages or only [currentPage] as new pages into an existing document group [targetDocumentId].
  Future<ScanDocument> savePagesIntoExistingGroup({
    required String targetDocumentId,
    bool onlyCurrentPage = false,
  }) async {
    final movingSingleFromMulti = onlyCurrentPage && _pages.length > 1;
    final pagesToMove = movingSingleFromMulti
        ? <ScanPage>[_clonePage(currentPage)]
        : _pages.map(_clonePage).toList();

    final shouldRemoveEntireSourceDoc =
        !movingSingleFromMulti && !_isNewScanSession && _documentId != null;

    final updatedTarget = await _fileService.appendPagesToDocument(
      targetDocumentId: targetDocumentId,
      sourcePages: pagesToMove,
      removeSourceDocumentId: shouldRemoveEntireSourceDoc ? _documentId : null,
    );
    await ScanSession.markSaved(pagesToMove.map((page) => page.imagePath));

    try {
      await _imagingService.refreshDocumentThumbnails(updatedTarget);
      final allDocs = await _fileService.loadDocuments();
      final idx = allDocs.indexWhere((d) => d.id == updatedTarget.id);
      if (idx >= 0) {
        allDocs[idx] = updatedTarget;
        await _fileService.saveDocuments(allDocs);
      }
    } catch (_) {}

    if (movingSingleFromMulti) {
      // Remove the moved page from this session and persist remaining pages if already a library doc
      _pages.removeAt(_currentIndex);
      _reindexPages();
      if (_currentIndex >= _pages.length) {
        _currentIndex = _pages.length - 1;
      }
      if (!_isNewScanSession && _documentId != null) {
        await persistToLibrary();
      } else {
        _hasUnsavedChanges = true;
        _notifySafely();
      }
      if (autoRenderPreviews) {
        schedulePreviewRefresh(immediate: true);
      }
    } else {
      _hasUnsavedChanges = false;
      _notifySafely();
    }

    return updatedTarget;
  }

  /// Extracts [currentPage] into its own standalone document group and removes it from this session.
  /// Returns `null` when this session only has 1 remaining page.
  Future<ScanDocument?> extractCurrentPageToNewGroup(
      String newGroupName) async {
    if (_pages.length <= 1) return null;

    final extracted = await _fileService.extractPageToNewDocument(
      page: _clonePage(currentPage),
      newName: newGroupName,
      category: _category,
      groupId: _groupId,
    );
    await ScanSession.markSaved([currentPage.imagePath]);

    try {
      await _imagingService.refreshDocumentThumbnails(extracted);
      final allDocs = await _fileService.loadDocuments();
      final idx = allDocs.indexWhere((d) => d.id == extracted.id);
      if (idx >= 0) {
        allDocs[idx] = extracted;
        await _fileService.saveDocuments(allDocs);
      }
    } catch (_) {}

    _pages.removeAt(_currentIndex);
    _reindexPages();
    if (_currentIndex >= _pages.length) {
      _currentIndex = _pages.length - 1;
    }
    _filteredPreviewBytes = null;
    _originalPreviewBytes = null;
    _filterThumbsGeometryKey = null;

    if (!_isNewScanSession && _documentId != null) {
      await persistToLibrary();
    } else {
      _hasUnsavedChanges = true;
      _notifySafely();
    }
    if (autoRenderPreviews) {
      schedulePreviewRefresh(immediate: true);
    }
    return extracted;
  }
}
