import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../config/app_routes.dart';
import '../../config/app_theme.dart';
import '../../models/doc_group.dart';
import '../../models/scan_document.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/pdf_service.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/scan_session.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/doc_card.dart';
import '../../widgets/notice.dart';
import '../../widgets/scan_progress.dart';
import '../../widgets/unlock_document.dart';
import '../camera/scan_pages.dart';
import '../export/export_sheet.dart';
import '../groups/group_dialogs.dart';
import '../groups/group_screen.dart';
import '../inspector/inspector_screen.dart';
import '../pdf_gallery/merge_pdf_sheet.dart';
import 'document_actions_sheet.dart';
import 'document_cards.dart';
import 'draggable_document.dart';
import 'empty_library.dart';
import 'files_tab.dart';
import 'group_section.dart';
import 'home_dock.dart';
import 'home_header.dart';
import 'home_sheets.dart';
import 'library_filter.dart';
import 'library_filter_bars.dart';
import 'library_operations.dart';
import 'library_search.dart';
import 'quick_tools.dart';
import 'signature_tool.dart';
import 'tag_sheet.dart';

/// Screen 01: Beranda & Pustaka + Alat & File.
/// Features 100% consistent Light/Dark contrast, Drag-and-Drop page grouping between document cards,
/// Move-to-Group action menu, and 120Hz blur-free floating dock.
class HomeScreen extends StatefulWidget {
  final FileService? fileService;
  final NativeScannerChannel? scannerChannel;
  final PdfService? pdfService;
  final RustImagingService? imagingService;
  final bool enablePlatformChecks;

  const HomeScreen({
    super.key,
    this.fileService,
    this.scannerChannel,
    this.pdfService,
    this.imagingService,
    this.enablePlatformChecks = true,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late final FileService _fileService;
  late final NativeScannerChannel _scannerChannel;
  late final LibraryOperations _library;
  final ImagePicker _imagePicker = ImagePicker();

  final TextEditingController _searchController = TextEditingController();

  List<ScanDocument> _allDocuments = [];
  GroupTree _groups = GroupTree(const [], const []);
  bool _isLoading = true;
  bool _isGridView = true;

  // 0 = Beranda & Pustaka, 1 = Alat & File
  int _activeDockTab = 0;
  // Inside Alat & File: 0 = File PDF, 1 = File Gambar
  int _activeFilesSubTab = 0;
  int _galleryRefreshNonce = 0;

  /// Only the first check after a start may look for unsaved pages: later on, the same folder
  /// holds the scan in progress.
  bool _checkedUnsavedScan = false;

  final LibraryFilter _filter = LibraryFilter();

  // Multi-select state for Beranda library
  bool _isSelectMode = false;
  final Set<String> _selectedDocIds = {};

  /// What is picked in the gallery inside Alat & File; null while nothing is.
  GallerySelection? _gallerySelection;

  @override
  void initState() {
    super.initState();
    _fileService = widget.fileService ?? FileService();
    _scannerChannel = widget.scannerChannel ?? NativeScannerChannel();
    _library = LibraryOperations(
      files: _fileService,
      channel: _scannerChannel,
      pdfs: widget.pdfService ?? PdfService(),
      imaging: widget.imagingService ?? RustImagingService(),
    );

    WidgetsBinding.instance.addObserver(this);
    _loadDocuments();

    if (widget.enablePlatformChecks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkIncomingIntentsAndQuickScan();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.enablePlatformChecks) {
      _checkIncomingIntentsAndQuickScan();
    }
  }

  Future<void> _loadDocuments() async {
    final List<ScanDocument> docs;
    final List<DocGroup> groups;
    try {
      groups = await _fileService.loadGroups();
      docs = await _fileService.loadDocuments();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showLibraryNotice('Daftar dokumen gagal dibaca.', error: e);
      return;
    }
    if (!mounted) return;
    final notice = FileService.takeRecoveryNotice();
    if (notice != null) _showLibraryNotice(notice);
    setState(() {
      _allDocuments = docs;
      _groups = GroupTree(groups, docs);
      _isLoading = false;
      _selectedDocIds.removeWhere(
        (id) => !_allDocuments.any((d) => d.id == id),
      );
      if (_selectedDocIds.isEmpty) {
        _isSelectMode = false;
      }
    });
  }

  void _showLibraryNotice(String message, {Object? error}) => showFailure(
    context,
    message,
    error: error,
    duration: const Duration(seconds: 8),
  );

  void _stopSelecting() => setState(() {
    _isSelectMode = false;
    _selectedDocIds.clear();
  });

  /// Opens the list of PDFs and reads it again.
  void _showPdfFiles() => setState(() {
    _activeDockTab = 1;
    _activeFilesSubTab = 0;
    _galleryRefreshNonce++;
  });

  Future<void> _checkIncomingIntentsAndQuickScan() async {
    final firstCheck = !_checkedUnsavedScan;
    _checkedUnsavedScan = true;
    try {
      final quickScan = await _scannerChannel.consumeQuickScanFlag();
      if (quickScan && mounted) {
        await _startNewScan();
        return;
      }

      if (await _openSharedFiles()) return;

      // Asked at every check: this waits until the pages are copied, and Google's scanner may
      // deliver them only after the first one.
      final recovered = await _scannerChannel.getRecoveredScan();
      if ((firstCheck || recovered.isNotEmpty) && mounted) {
        final paths = await resumeUnsavedScan(
          context,
          _scannerChannel,
          _fileService,
          recovered: firstCheck ? null : recovered,
        );
        await _loadDocuments();
        await _editScannedPages(paths);
      }
    } catch (e) {
      // Pages that are not saved yet are offered again at the next start.
      debugPrint('HomeScreen._checkIncomingIntentsAndQuickScan: $e');
    }
  }

  /// Takes in what another app shared with this one. Returns whether there was anything.
  Future<bool> _openSharedFiles() async {
    try {
      final images = await _scannerChannel.getSharedImages();
      if (images.isNotEmpty && mounted) {
        await _openEditorWithImages(images);
        return true;
      }
      final pdfs = await _scannerChannel.getSharedPdfs();
      if (pdfs.isEmpty || !mounted) return false;
      final count = await _importPdfs(pdfs);
      if (count == pdfs.length && mounted) {
        showDone(context, '$count PDF berhasil diimpor ke Alat & File');
      }
    } catch (e) {
      if (mounted) {
        showFailure(context, 'File dari aplikasi lain gagal dibuka.', error: e);
      }
    }
    return true;
  }

  /// Copies PDFs into the app and shows them. Says so when some of them could not be read.
  Future<int> _importPdfs(List<String> paths) async {
    final count = await _library.importPdfs(paths);
    if (!mounted) return count;
    if (count > 0) _showPdfFiles();
    if (count < paths.length) {
      showFailure(
        context,
        '${paths.length - count} dari ${paths.length} PDF gagal diimpor.',
      );
    }
    return count;
  }

  Future<void> _startNewScan({InspectorTab? autoOpenInspectorTab}) async {
    try {
      final scannedPaths = await scanPages(context, _scannerChannel);
      await _editScannedPages(
        scannedPaths,
        autoOpenInspectorTab: autoOpenInspectorTab,
      );
    } catch (e) {
      if (!mounted) return;
      showFailure(context, 'Pemindai tidak dapat dibuka.', error: e);
    }
  }

  Future<void> _editScannedPages(
    List<String> paths, {
    InspectorTab? autoOpenInspectorTab,
  }) async {
    if (paths.isEmpty || !mounted) return;
    await _openEditorWithImages(
      paths,
      fromScan: true,
      autoOpenInspectorTab: autoOpenInspectorTab,
    );
    // The editor is closed, so the pages are either saved or thrown away.
    await ScanSession.release(paths);
  }

  Future<void> _importFromGallery({InspectorTab? autoOpenInspectorTab}) async {
    try {
      final picked = await _imagePicker.pickMultiImage();
      if (picked.isEmpty || !mounted) return;
      await _openEditorWithImages(
        picked.map((x) => x.path).toList(),
        autoOpenInspectorTab: autoOpenInspectorTab,
      );
    } catch (e) {
      if (!mounted) return;
      showFailure(context, 'Gagal memilih foto.', error: e);
    }
  }

  Future<void> _openEditorWithImages(
    List<String> paths, {
    bool fromScan = false,
    InspectorTab? autoOpenInspectorTab,
  }) async {
    await Navigator.push<dynamic>(
      context,
      AppRoutes.generateRoute(
        RouteSettings(
          name: AppRoutes.editor,
          arguments: <String, dynamic>{
            'imagePaths': paths,
            'fromScan': fromScan,
            'category': DocumentCategories.document,
            'autoOpenInspectorTab': autoOpenInspectorTab,
          },
        ),
      ),
    );
    await _loadDocuments();
  }

  Future<bool> _unlockIfLocked(ScanDocument doc) =>
      unlockDocument(context, _scannerChannel, doc);

  Future<bool> _unlockAll(Iterable<ScanDocument> docs) =>
      unlockDocuments(context, _scannerChannel, docs);

  List<ScanDocument> _documentsOf(Set<String> ids) => [
    for (final doc in _allDocuments)
      if (ids.contains(doc.id)) doc,
  ];

  Future<void> _openGroup(String id) async {
    await Navigator.push<dynamic>(
      context,
      AppRoutes.page(
        GroupScreen(
          groupId: id,
          fileService: _fileService,
          scannerChannel: _scannerChannel,
        ),
      ),
    );
    await _loadDocuments();
  }

  Future<void> _createGroup() async {
    final name = await askName(
      context,
      title: 'Grup baru',
      hint: 'Misalnya Asdos',
      action: 'Buat',
    );
    if (name == null) return;
    final group = await _fileService.createGroup(name);
    if (mounted) await _openGroup(group.id);
  }

  Future<void> _moveToGroup(Set<String> documentIds) async {
    if (!await _unlockAll(_documentsOf(documentIds)) || !mounted) return;
    final target = await pickGroup(context, _fileService, _groups);
    if (target == null) return;
    await _fileService.moveToGroup(documentIds, target.id);
    if (!mounted) return;
    _stopSelecting();
    await _loadDocuments();
  }

  Future<void> _openDocumentInEditor(ScanDocument doc) async {
    if (!await _unlockIfLocked(doc) || !mounted) return;
    final saved = await Navigator.push<dynamic>(
      context,
      AppRoutes.generateRoute(
        RouteSettings(name: AppRoutes.editor, arguments: doc),
      ),
    );
    // A person's name is also on the list of their class.
    if (saved is ScanDocument && saved.name != doc.name) {
      await _fileService.renamePerson(saved, from: doc.name, to: saved.name);
    }
    await _loadDocuments();
  }

  Future<void> _openDocumentInInspector(
    ScanDocument doc,
    InspectorTab tab,
  ) async {
    if (doc.pages.isEmpty) return;
    if (!await _unlockIfLocked(doc) || !mounted) return;
    final page = doc.pages.first;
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
    if (result == null) return;
    await _library.saveInspection(doc, page, result);
    await _loadDocuments();
  }

  /// Merges the pages of [source] into [target], on whose card it was dropped.
  Future<void> _confirmAndMerge(
    ScanDocument source,
    ScanDocument target,
  ) async {
    final confirmed = await confirmAction(
      context,
      title: 'Gabungkan ke "${target.name}"?',
      message:
          '${source.pageCount} halaman dari "${source.name}" akan ditambahkan sebagai halaman baru di "${target.name}".',
      messageSize: 13.5,
      action: 'Gabungkan',
      color: AppPalette.of(context).sage,
    );
    if (!confirmed || !mounted) return;
    if (!await _unlockAll([source, target]) || !mounted) return;
    await _mergeInto(target, [source]);
  }

  Future<void> _mergeInto(
    ScanDocument target,
    List<ScanDocument> sources,
  ) async {
    try {
      final merged = await _library.mergeInto(target, sources);
      await _loadDocuments();
      if (!mounted) return;
      showDone(
        context,
        'Halaman digabungkan ke "${merged.name}" (${merged.pageCount} halaman)'
        '${merged.isLocked && !target.isLocked ? '. Dokumen itu sekarang terkunci' : ''}',
        action: (label: 'Buka', onPressed: () => _openDocumentInEditor(merged)),
      );
    } catch (e) {
      if (!mounted) return;
      showFailure(context, 'Gagal menggabungkan dokumen.', error: e);
    }
  }

  Future<void> _pickTargetAndMerge(List<ScanDocument> sources) async {
    final sourceIds = sources.map((d) => d.id).toSet();
    final candidates = _allDocuments
        .where((d) => !sourceIds.contains(d.id))
        .toList();
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Belum ada dokumen lain sebagai tujuan.')),
      );
      return;
    }

    final target = await pickMergeTarget(context, candidates);
    if (target == null || !mounted) return;
    if (!await _unlockAll([...sources, target]) || !mounted) return;
    _stopSelecting();
    await _mergeInto(target, sources);
  }

  Future<void> _handleQuickOcrTool() async {
    final source = await askOcrSource(
      context,
      documentCount: _allDocuments.length,
    );
    if (!mounted) return;
    switch (source) {
      case OcrSource.scan:
        await _startNewScan(autoOpenInspectorTab: InspectorTab.ocr);
      case OcrSource.gallery:
        await _importFromGallery(autoOpenInspectorTab: InspectorTab.ocr);
      case OcrSource.library:
        await _pickLibraryDocAndInspect(InspectorTab.ocr);
      case null:
    }
  }

  Future<void> _handleQuickSignatureTool() async {
    final wantsToSign = await openSignatureTool(
      context,
      _fileService,
      hasDocuments: _allDocuments.isNotEmpty,
    );
    if (wantsToSign && mounted) {
      await _pickLibraryDocAndInspect(InspectorTab.sign);
    }
  }

  Future<void> _pickLibraryDocAndInspect(InspectorTab tab) async {
    final picked = await pickDocument(context, _allDocuments);
    if (picked != null && mounted) await _openDocumentInInspector(picked, tab);
  }

  Future<void> _handleQuickMergePdfTool() async {
    final paths = await showMergePdfSheet(context, _fileService);
    if (paths == null || !mounted) return;
    try {
      final merged = await runWithProgress(
        context,
        'Menggabungkan PDF',
        () => _library.mergePdfs(paths),
      );
      if (!mounted) return;
      _showPdfFiles();
      showDone(
        context,
        'PDF digabung ke ${merged.location}',
        action: (
          label: 'Bagikan',
          onPressed: () => SharePlus.instance.share(
            ShareParams(files: [XFile(merged.path)]),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showFailure(context, 'Gagal menggabungkan PDF.', error: e);
    }
  }

  Future<void> _importPdfFromDevice() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (picked.isEmpty) return;
    await _importPdfs([for (final file in picked) ?file.path]);
  }

  Future<void> _exportSelected() async {
    final selectedDocs = _documentsOf(_selectedDocIds);
    if (selectedDocs.isEmpty) return;
    final combinedPages = [for (final d in selectedDocs) ...d.pages];
    if (combinedPages.isEmpty) return;
    if (!await _unlockAll(selectedDocs) || !mounted) return;

    final initialTitle =
        'Gabungan_${DateFormat('ddMMM_HHmm').format(DateTime.now())}';
    _stopSelecting();
    await showExportDocumentSheet(
      context,
      pages: combinedPages,
      initialTitle: initialTitle,
    );
  }

  Future<void> _deleteSelected() async {
    // What was confirmed is deleted, whatever is selected by then.
    final ids = {..._selectedDocIds};
    if (ids.isEmpty) return;
    if (!await _unlockAll(_documentsOf(ids)) || !mounted) return;
    final confirmed = await confirmAction(
      context,
      title: 'Hapus ${ids.length} dokumen?',
      isTitleTabular: true,
      message: 'Dokumen yang dihapus tidak dapat dikembalikan.',
      action: 'Hapus',
    );
    if (!confirmed) return;
    await _fileService.removeDocuments(ids);
    if (!mounted) return;
    _stopSelecting();
    await _loadDocuments();
  }

  Future<void> _showDocumentActionsSheet(ScanDocument doc) async {
    final action = await showDocumentActions(
      context,
      doc,
      hasOtherDocuments: _allDocuments.any((d) => d.id != doc.id),
    );
    if (!mounted) return;
    switch (action) {
      case DocumentAction.edit:
        await _openDocumentInEditor(doc);
      case DocumentAction.moveToGroup:
        await _moveToGroup({doc.id});
      case DocumentAction.mergeInto:
        await _pickTargetAndMerge([doc]);
      case DocumentAction.export:
        if (!await _unlockIfLocked(doc) || !mounted) return;
        await showExportDocumentSheet(
          context,
          pages: doc.pages,
          initialTitle: doc.name,
          persistedDocument: doc,
        );
        await _loadDocuments();
      case DocumentAction.recognizeText:
        await _openDocumentInInspector(doc, InspectorTab.ocr);
      case DocumentAction.sign:
        await _openDocumentInInspector(doc, InspectorTab.sign);
      case DocumentAction.editTags:
        await _editTags(doc);
      case DocumentAction.toggleLock:
        await _toggleDocumentLock(doc);
      case DocumentAction.rename:
        await _renameDocument(doc);
      case DocumentAction.delete:
        await _deleteDocument(doc);
      case null:
    }
  }

  Future<void> _renameDocument(ScanDocument doc) async {
    if (!await _unlockIfLocked(doc) || !mounted) return;
    final newName = await askDocumentName(
      context,
      title: 'Ganti Nama Dokumen',
      initial: doc.name,
      action: 'Simpan',
      decoration: const InputDecoration(hintText: 'Masukkan nama dokumen'),
    );
    if (newName == null) return;
    await _fileService.renamePerson(doc, from: doc.name, to: newName);
    await _loadDocuments();
  }

  Future<void> _toggleDocumentLock(ScanDocument doc) async {
    final authed = await _scannerChannel.authenticateBiometric(
      title: doc.isLocked ? 'Buka Kunci Dokumen' : 'Kunci Dokumen',
      subtitle: doc.isLocked
          ? 'Verifikasi identitas untuk menonaktifkan kunci pada "${doc.name}"'
          : 'Verifikasi sidik jari untuk mengunci "${doc.name}"',
    );
    if (!authed || !mounted) return;
    final isLocked = !doc.isLocked;
    await _library.setLocked(doc, isLocked);
    await _loadDocuments();
    if (!mounted) return;
    showDone(
      context,
      isLocked
          ? '"${doc.name}" sekarang dikunci dengan biometrik'
          : 'Kunci biometrik pada "${doc.name}" dinonaktifkan',
    );
  }

  Future<void> _editTags(ScanDocument doc) async {
    if (!await _unlockIfLocked(doc) || !mounted) return;
    await showTagSheet(
      context,
      _fileService,
      doc,
      tagsInUse: _fileService.collectAllTags(_allDocuments),
      onSaved: () {
        if (!mounted) return;
        setState(() {
          final tag = _filter.tag;
          if (tag != null && !_allDocuments.any((d) => d.hasTag(tag))) {
            _filter.tag = null;
          }
        });
      },
    );
    await _loadDocuments();
  }

  Future<void> _deleteDocument(ScanDocument doc) async {
    if (!await _unlockIfLocked(doc) || !mounted) return;
    final confirmed = await confirmAction(
      context,
      title: 'Hapus "${doc.name}"?',
      message: 'Seluruh halaman dokumen ini akan dihapus dari pustaka.',
      action: 'Hapus',
    );
    if (!confirmed) return;
    await _fileService.removeDocument(doc.id);
    await _loadDocuments();
  }

  String get _totalSize {
    final bytes = _allDocuments.fold(
      0,
      (total, doc) => total + doc.computeApproxBytes(),
    );
    return bytes <= 0 ? '0.0 MB' : DocCard.formatBytes(bytes);
  }

  void _openTab(int tab) {
    if (tab == _activeDockTab) return;
    setState(() {
      _activeDockTab = tab;
      if (tab == 0) {
        _gallerySelection = null;
      } else {
        _isSelectMode = false;
        _selectedDocIds.clear();
      }
    });
    if (tab == 0) _loadDocuments();
  }

  void _handleSubGallerySelection(
    bool isSelectMode,
    int count,
    VoidCallback onSelectAll,
    VoidCallback onDelete,
    VoidCallback onShare,
    VoidCallback onCancel, [
    VoidCallback? onCombinePdf,
  ]) {
    if (!mounted) return;
    setState(() {
      _gallerySelection = isSelectMode
          ? GallerySelection(
              count: count,
              onSelectAll: onSelectAll,
              onDelete: onDelete,
              onShare: onShare,
              onCancel: onCancel,
              onCombinePdf: onCombinePdf,
            )
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pal.systemOverlay,
      // Back from Alat & File goes to Beranda first instead of closing the app.
      child: PopScope(
        canPop: _activeDockTab == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _activeDockTab = 0);
        },
        child: Scaffold(
          backgroundColor: pal.canvas,
          body: SafeArea(
            bottom: false,
            child: Stack(
              children: [
                Positioned.fill(
                  child: _activeDockTab == 0
                      ? _buildLibraryTab(pal)
                      : FilesTab(
                          header: _buildHeader(),
                          activePart: _activeFilesSubTab,
                          onPart: (part) => setState(() {
                            _activeFilesSubTab = part;
                            _gallerySelection = null;
                          }),
                          isGrid: _isGridView,
                          onToggleView: _toggleView,
                          refreshCount: _galleryRefreshNonce,
                          onSelectionChange: _handleSubGallerySelection,
                          onImportPdf: _importPdfFromDevice,
                          onMerge: _handleQuickMergePdfTool,
                          onSign: _handleQuickSignatureTool,
                        ),
                ),
                HomeDock(
                  activeTab: _activeDockTab,
                  onTab: _openTab,
                  onScan: _startNewScan,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _toggleView() => setState(() => _isGridView = !_isGridView);

  Widget _buildHeader() {
    if (_activeDockTab == 0 && _isSelectMode) {
      final selectedDocs = _documentsOf(_selectedDocIds);
      return LibrarySelectionBar(
        count: _selectedDocIds.length,
        canMergeInto:
            selectedDocs.isNotEmpty &&
            _allDocuments.length > selectedDocs.length,
        onCancel: _stopSelecting,
        onMoveToGroup: () => _moveToGroup({..._selectedDocIds}),
        onMergeInto: () => _pickTargetAndMerge(selectedDocs),
        onExport: _exportSelected,
        onDelete: _deleteSelected,
      );
    }
    if (_gallerySelection case final selection? when _activeDockTab == 1) {
      return GallerySelectionBar(selection);
    }
    return HomeTitleBar(
      onSettings: () async {
        await Navigator.pushNamed(context, AppRoutes.settings);
        if (mounted) setState(() {});
      },
    );
  }

  Widget _buildLibraryTab(AppPalette pal) {
    final found = _fileService.searchDocuments(_allDocuments, _filter.query);
    final tags = _fileService.collectAllTags(_allDocuments);
    final visibleDocs = _filter.visibleOf(found, _groups);
    final groups = _groups.inside(null);
    // With everything in groups there is nothing to say about the documents outside them.
    final onlyGroups =
        !_filter.isActive && visibleDocs.isEmpty && groups.isNotEmpty;

    return RefreshIndicator(
      color: pal.accent,
      onRefresh: _loadDocuments,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeader(),
                  const SizedBox(height: 12),
                  LibrarySearchRow(
                    controller: _searchController,
                    query: _filter.query,
                    onChanged: (text) => setState(() => _filter.query = text),
                    onClear: () {
                      _searchController.clear();
                      setState(() => _filter.query = '');
                    },
                    isGrid: _isGridView,
                    onToggleView: _toggleView,
                  ),
                  const SizedBox(height: 10),
                  LibraryStatusRow(
                    documentCount: _allDocuments.length,
                    totalSize: _totalSize,
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: QuickTools(
              onScan: _startNewScan,
              onIdCard: () async {
                await Navigator.pushNamed(context, AppRoutes.idCardMode);
                await _loadDocuments();
              },
              onImport: _importFromGallery,
              onOcr: _handleQuickOcrTool,
              onMerge: _handleQuickMergePdfTool,
              onSign: _handleQuickSignatureTool,
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 18),
              child: CategoryPills(
                selected: _filter.category,
                countOf: (category) => found
                    .where((d) => LibraryFilter.isInCategory(d, category))
                    .length,
                onSelected: (category) =>
                    setState(() => _filter.category = category),
              ),
            ),
          ),
          if (tags.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: TagStrip(
                  tags: tags,
                  selected: _filter.tag,
                  countOf: (tag) =>
                      _allDocuments.where((d) => d.hasTag(tag)).length,
                  onSelected: (tag) => setState(() => _filter.tag = tag),
                ),
              ),
            ),
          if (!_filter.isActive && !_isSelectMode && !_isLoading)
            GroupSection(
              groups: groups,
              tree: _groups,
              onCreate: _createGroup,
              onOpen: _openGroup,
            ),
          if (!onlyGroups)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                child: SortBar(
                  visibleCount: visibleDocs.length,
                  isSelecting: _isSelectMode,
                  onToggleSelecting: _isSelectMode
                      ? _stopSelecting
                      : () => setState(() => _isSelectMode = true),
                  sortBy: _filter.sortBy,
                  onSort: (sortBy) => setState(() => _filter.sortBy = sortBy),
                ),
              ),
            ),
          if (onlyGroups)
            const SliverToBoxAdapter(child: SizedBox(height: 140))
          else if (_isLoading)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: CircularProgressIndicator(color: pal.accent),
              ),
            )
          else if (visibleDocs.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 148),
                child: EmptyLibrary(
                  isFiltered: _filter.isActive,
                  onResetFilter: () {
                    _searchController.clear();
                    setState(_filter.reset);
                  },
                  onScan: _startNewScan,
                ),
              ),
            )
          else
            DocumentCards(
              documents: visibleDocs,
              isGrid: _isGridView,
              buildCard: _buildDocument,
            ),
        ],
      ),
    );
  }

  /// A card that can also be dropped on another one, unless several documents are being picked.
  Widget _buildDocument(ScanDocument doc) {
    final isSelected = _selectedDocIds.contains(doc.id);
    final canDrag = !_isSelectMode && _allDocuments.length >= 2;

    Widget buildCard(bool isHovered) => DocCard(
      document: doc,
      isGridView: _isGridView,
      isSelectMode: _isSelectMode,
      isSelected: isSelected,
      isDropTargetHighlighted: isHovered,
      onTap: () {
        if (!_isSelectMode) {
          _openDocumentInEditor(doc);
          return;
        }
        setState(() {
          if (isSelected) {
            _selectedDocIds.remove(doc.id);
            if (_selectedDocIds.isEmpty) _isSelectMode = false;
          } else {
            _selectedDocIds.add(doc.id);
          }
        });
      },
      onLongPress: canDrag
          ? null
          : () => setState(() {
              _isSelectMode = true;
              _selectedDocIds.add(doc.id);
            }),
      onMoreTap: () => _showDocumentActionsSheet(doc),
    );

    if (!canDrag) return buildCard(false);
    return DraggableDocument(
      document: doc,
      buildCard: buildCard,
      onDropped: (source) => _confirmAndMerge(source, doc),
    );
  }
}
