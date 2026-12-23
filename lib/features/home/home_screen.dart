import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../config/app_routes.dart';
import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../models/scan_document.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/pdf_service.dart';
import '../../services/rust_imaging_service.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/doc_card.dart';
import '../../widgets/scan_progress.dart';
import '../export/export_sheet.dart';
import '../image_gallery/image_gallery_screen.dart';
import '../inspector/inspector_screen.dart';
import '../pdf_gallery/pdf_gallery_screen.dart';
import '../signature/signature_actions_sheet.dart';
import '../signature/signature_library_screen.dart';
import '../signature/signature_screen.dart';

enum DocumentSortBy { date, name, size }

extension DocumentSortByExt on DocumentSortBy {
  String get label {
    switch (this) {
      case DocumentSortBy.date:
        return 'Tanggal';
      case DocumentSortBy.name:
        return 'Nama';
      case DocumentSortBy.size:
        return 'Ukuran';
    }
  }
}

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
  late final PdfService _pdfService;
  late final RustImagingService _imagingService;
  final ImagePicker _imagePicker = ImagePicker();

  final TextEditingController _searchController = TextEditingController();

  List<ScanDocument> _allDocuments = [];
  bool _isLoading = true;
  bool _isGridView = true;

  // 0 = Beranda & Pustaka, 1 = Alat & File
  int _activeDockTab = 0;
  // Inside Alat & File: 0 = File PDF, 1 = File Gambar
  int _activeFilesSubTab = 0;
  int _galleryRefreshNonce = 0;

  String _selectedCategory = DocumentCategories.all;
  String? _selectedTag;
  DocumentSortBy _sortBy = DocumentSortBy.date;
  String _searchQuery = '';

  // Multi-select state for Beranda library
  bool _isSelectMode = false;
  final Set<String> _selectedDocIds = {};

  // Multi-select state forwarded from embedded PdfGallery / ImageGallery
  bool _subGallerySelectMode = false;
  int _subGallerySelectedCount = 0;
  VoidCallback? _subGallerySelectAll;
  VoidCallback? _subGalleryDelete;
  VoidCallback? _subGalleryShare;
  VoidCallback? _subGalleryClear;
  VoidCallback? _subGalleryCombinePdf;

  @override
  void initState() {
    super.initState();
    _fileService = widget.fileService ?? FileService();
    _scannerChannel = widget.scannerChannel ?? NativeScannerChannel();
    _pdfService = widget.pdfService ?? PdfService();
    _imagingService = widget.imagingService ?? RustImagingService();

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
    try {
      docs = await _fileService.loadDocuments();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showLibraryNotice('Daftar dokumen gagal dibaca: $e');
      return;
    }
    if (!mounted) return;
    final notice = FileService.takeRecoveryNotice();
    if (notice != null) _showLibraryNotice(notice);
    setState(() {
      _allDocuments = docs;
      _isLoading = false;
      _selectedDocIds.removeWhere(
        (id) => !_allDocuments.any((d) => d.id == id),
      );
      if (_selectedDocIds.isEmpty) {
        _isSelectMode = false;
      }
    });
  }

  void _showLibraryNotice(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.crimson,
        duration: const Duration(seconds: 8),
        content: Text(message, style: const TextStyle(color: Colors.white)),
      ),
    );
  }

  Future<void> _checkIncomingIntentsAndQuickScan() async {
    try {
      final quickScan = await _scannerChannel.consumeQuickScanFlag();
      if (quickScan && mounted) {
        await _startNewScan();
        return;
      }

      final sharedImages = await _scannerChannel.getSharedImages();
      if (sharedImages.isNotEmpty && mounted) {
        await _openEditorWithImages(sharedImages, fromScan: false);
        return;
      }

      final sharedPdfs = await _scannerChannel.getSharedPdfs();
      if (sharedPdfs.isNotEmpty && mounted) {
        for (final path in sharedPdfs) {
          await _fileService.importExternalPdf(path);
        }
        if (!mounted) return;
        setState(() {
          _activeDockTab = 1;
          _activeFilesSubTab = 0;
          _galleryRefreshNonce++;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.sage,
            content: Text(
              '${sharedPdfs.length} PDF berhasil diimpor ke Alat & File',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _startNewScan({
    String initialCategory = DocumentCategories.document,
    InspectorTab? autoOpenInspectorTab,
  }) async {
    try {
      final scannedPaths =
          await runWithScanProgress(context, _scannerChannel.scanDocument);
      if (scannedPaths.isEmpty || !mounted) return;
      await _openEditorWithImages(
        scannedPaths,
        fromScan: true,
        initialCategory: initialCategory,
        autoOpenInspectorTab: autoOpenInspectorTab,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text(
            'Pemindai tidak dapat dibuka: $e',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _importFromGallery({
    InspectorTab? autoOpenInspectorTab,
  }) async {
    try {
      final picked = await _imagePicker.pickMultiImage();
      if (picked.isEmpty || !mounted) return;
      await _openEditorWithImages(
        picked.map((x) => x.path).toList(),
        fromScan: false,
        autoOpenInspectorTab: autoOpenInspectorTab,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text(
            'Gagal memilih foto: $e',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _openEditorWithImages(
    List<String> paths, {
    bool fromScan = false,
    String initialCategory = DocumentCategories.document,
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
            'category': initialCategory,
            'autoOpenInspectorTab': autoOpenInspectorTab,
          },
        ),
      ),
    );
    if (autoOpenInspectorTab != null && mounted && _allDocuments.isNotEmpty) {
      await _loadDocuments();
    } else {
      await _loadDocuments();
    }
  }

  Future<bool> _unlockIfLocked(ScanDocument doc) async {
    if (!doc.isLocked) return true;
    final ok = await _scannerChannel.authenticateBiometric(
      title: 'Buka "${doc.name}"',
      subtitle: 'Gunakan sidik jari atau kunci layar perangkat',
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text(
            'Verifikasi biometrik gagal atau dibatalkan',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    }
    return ok;
  }

  Future<void> _openDocumentInEditor(ScanDocument doc) async {
    if (!await _unlockIfLocked(doc) || !mounted) return;
    await Navigator.push<dynamic>(
      context,
      AppRoutes.generateRoute(
        RouteSettings(
          name: AppRoutes.editor,
          arguments: doc,
        ),
      ),
    );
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

    doc.pages[0] = page.copyWith(
      recipe: page.recipe.copyWith(signatures: result.updatedSignatures),
      cachedOcr: result.updatedOcr,
    );
    doc.syncMetadataFlags();
    doc.updatedAt = DateTime.now();
    try {
      await _imagingService.refreshDocumentThumbnails(doc);
    } catch (_) {}
    await _fileService.saveDocuments(_allDocuments);
    await _loadDocuments();
  }

  /// Merges [sourceDoc] pages into [targetDoc] (triggered via Drag-and-Drop or Menu).
  Future<void> _confirmAndMergeDocumentIntoTarget({
    required ScanDocument sourceDoc,
    required ScanDocument targetDoc,
  }) async {
    if (sourceDoc.id == targetDoc.id) return;
    final pal = AppPalette.of(context);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: Text(
          'Gabungkan ke "${targetDoc.name}"?',
          style: AppTheme.jakarta(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: pal.ink,
          ),
        ),
        content: Text(
          '${sourceDoc.pageCount} halaman dari "${sourceDoc.name}" akan ditambahkan sebagai halaman baru di kelompok "${targetDoc.name}".',
          style: AppTheme.jakarta(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: pal.body,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: pal.sage),
            icon: const Icon(LucideIcons.folderInput, size: 16),
            label: const Text('Gabungkan'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await _executeDocumentGroupAppend(
      sources: [sourceDoc],
      targetDoc: targetDoc,
    );
  }

  Future<void> _executeDocumentGroupAppend({
    required List<ScanDocument> sources,
    required ScanDocument targetDoc,
  }) async {
    try {
      ScanDocument latestTarget = targetDoc;
      for (final src in sources) {
        if (src.id == targetDoc.id) continue;
        latestTarget = await _fileService.appendPagesToDocument(
          targetDocumentId: targetDoc.id,
          sourcePages: src.pages,
          removeSourceDocumentId: src.id,
        );
      }

      try {
        await _imagingService.refreshDocumentThumbnails(latestTarget);
        final refreshed = await _fileService.loadDocuments();
        final idx = refreshed.indexWhere((d) => d.id == latestTarget.id);
        if (idx >= 0) {
          refreshed[idx] = latestTarget;
          await _fileService.saveDocuments(refreshed);
        }
      } catch (_) {}

      await _loadDocuments();
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.sage,
          action: SnackBarAction(
            label: 'Buka',
            textColor: Colors.white,
            onPressed: () => _openDocumentInEditor(latestTarget),
          ),
          content: Text(
            'Halaman digabungkan ke "${latestTarget.name}" (${latestTarget.pageCount} halaman)',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text(
            'Gagal menggabungkan kelompok: $e',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _showMoveToAnotherGroupPicker(
    List<ScanDocument> sourceDocs,
  ) async {
    final sourceIds = sourceDocs.map((d) => d.id).toSet();
    final candidates =
        _allDocuments.where((d) => !sourceIds.contains(d.id)).toList();
    final pal = AppPalette.of(context);

    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Belum ada kelompok dokumen lain sebagai tujuan.'),
        ),
      );
      return;
    }

    final pickedTarget = await showModalBottomSheet<ScanDocument>(
      context: context,
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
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
              const SizedBox(height: 14),
              Text(
                'Tambahkan ke Kelompok Mana?',
                style: AppTheme.jakarta(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Halaman akan masuk ke urutan akhir kelompok yang dipilih.',
                style: AppTheme.jakarta(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: pal.body,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final target = candidates[idx];
                    final thumb = target.displayThumbnail;
                    return Material(
                      color: pal.surface,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => Navigator.pop(ctx, target),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: pal.border),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 40,
                                  height: 48,
                                  child: thumb != null
                                      ? Image.file(
                                          File(thumb),
                                          fit: BoxFit.cover,
                                          cacheWidth: 120,
                                        )
                                      : Container(
                                          color: pal.tray,
                                          child: Icon(
                                            LucideIcons.fileText,
                                            size: 18,
                                            color: pal.mute,
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      target.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.jakarta(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: pal.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${target.pageCount} halaman',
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
                              Icon(
                                LucideIcons.folderInput,
                                size: 18,
                                color: pal.sage,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (pickedTarget == null || !mounted) return;
    setState(() {
      _isSelectMode = false;
      _selectedDocIds.clear();
    });
    await _executeDocumentGroupAppend(
      sources: sourceDocs,
      targetDoc: pickedTarget,
    );
  }

  Future<void> _handleQuickOcrTool() async {
    final pal = AppPalette.of(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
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
                'Ekstrak Teks (OCR)',
                style: AppTheme.jakarta(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Kenali teks Bahasa Indonesia & Latin langsung di perangkat.',
                style: AppTheme.jakarta(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: pal.body,
                ),
              ),
              const SizedBox(height: 16),
              _ThemedActionTile(
                pal: pal,
                icon: LucideIcons.scanLine,
                accent: pal.accent,
                title: 'Scan Dokumen Baru',
                subtitle: 'Pindai dengan kamera lalu jalankan OCR',
                onTap: () => Navigator.pop(ctx, 'scan'),
              ),
              const SizedBox(height: 8),
              _ThemedActionTile(
                pal: pal,
                icon: LucideIcons.imagePlus,
                accent: pal.sage,
                title: 'Pilih Foto dari Galeri',
                subtitle: 'Ekstrak teks dari foto yang sudah ada',
                onTap: () => Navigator.pop(ctx, 'gallery'),
              ),
              if (_allDocuments.isNotEmpty) ...[
                const SizedBox(height: 8),
                _ThemedActionTile(
                  pal: pal,
                  icon: LucideIcons.fileText,
                  accent: pal.ink,
                  title: 'Pilih dari Pustaka (${_allDocuments.length})',
                  subtitle: 'Buka Inspektur OCR pada dokumen tersimpan',
                  onTap: () => Navigator.pop(ctx, 'library'),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == 'scan') {
      await _startNewScan(autoOpenInspectorTab: InspectorTab.ocr);
    } else if (choice == 'gallery') {
      await _importFromGallery(autoOpenInspectorTab: InspectorTab.ocr);
    } else if (choice == 'library') {
      await _pickLibraryDocAndInspect(InspectorTab.ocr);
    }
  }

  Future<void> _handleQuickSignatureTool() async {
    final pal = AppPalette.of(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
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
                'Tanda Tangan Digital',
                style: AppTheme.jakarta(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Gambar tanda tangan baru atau bubuhkan ke dokumen.',
                style: AppTheme.jakarta(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: pal.body,
                ),
              ),
              const SizedBox(height: 16),
              _ThemedActionTile(
                pal: pal,
                icon: LucideIcons.penTool,
                accent: pal.accent,
                title: 'Buat Tanda Tangan Baru',
                subtitle: 'Kanvas pena vektor transparan dengan pilihan tinta',
                onTap: () => Navigator.pop(ctx, 'create'),
              ),
              const SizedBox(height: 8),
              _ThemedActionTile(
                pal: pal,
                icon: LucideIcons.share2,
                accent: pal.sage,
                title: 'Tanda Tangan Tersimpan',
                subtitle: 'Bagikan atau simpan sebagai PNG',
                onTap: () => Navigator.pop(ctx, 'library'),
              ),
              if (_allDocuments.isNotEmpty) ...[
                const SizedBox(height: 8),
                _ThemedActionTile(
                  pal: pal,
                  icon: LucideIcons.fileCheck,
                  accent: pal.sage,
                  title: 'Bubuhkan ke Dokumen Pustaka',
                  subtitle: 'Pilih dokumen untuk ditempatkan tanda tangan',
                  onTap: () => Navigator.pop(ctx, 'sign_doc'),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == 'create') {
      final createdPath = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (_) => SignatureScreen(fileService: _fileService),
        ),
      );
      if (createdPath != null && mounted) {
        await showSignatureActionsSheet(
          context,
          file: File(createdPath),
          fileService: _fileService,
        );
      }
    } else if (choice == 'library') {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => SignatureLibraryScreen(fileService: _fileService),
        ),
      );
    } else if (choice == 'sign_doc') {
      await _pickLibraryDocAndInspect(InspectorTab.sign);
    }
  }

  Future<void> _pickLibraryDocAndInspect(InspectorTab tab) async {
    final pal = AppPalette.of(context);
    final picked = await showModalBottomSheet<ScanDocument>(
      context: context,
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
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
              const SizedBox(height: 14),
              Text(
                'Pilih Dokumen',
                style: AppTheme.jakarta(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _allDocuments.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final doc = _allDocuments[idx];
                    return Material(
                      color: pal.surface,
                      borderRadius: BorderRadius.circular(16),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(color: pal.border),
                        ),
                        leading: Icon(LucideIcons.fileText, color: pal.ink),
                        title: Text(
                          doc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.jakarta(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: pal.ink,
                          ),
                        ),
                        subtitle: Text(
                          '${doc.pageCount} halaman',
                          style: AppTheme.jakarta(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: pal.body,
                            tabular: true,
                          ),
                        ),
                        onTap: () => Navigator.pop(ctx, doc),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (picked != null && mounted) {
      await _openDocumentInInspector(picked, tab);
    }
  }

  Future<void> _handleQuickMergePdfTool() async {
    final savedPdfs = await _fileService.listSavedPdfs();
    if (!mounted) return;

    final pal = AppPalette.of(context);
    final selectedPaths = <String>[];

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          return SafeArea(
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
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Gabung PDF Lossless',
                              style: AppTheme.jakarta(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: pal.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Pilih minimal 2 file PDF untuk digabungkan ke Download/DocScanner/PDF.',
                              style: AppTheme.jakarta(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: pal.body,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final res = await FilePicker.pickFiles(
                            type: FileType.custom,
                            allowedExtensions: ['pdf'],
                            allowMultiple: true,
                          );
                          if (res == null) return;
                          for (final f in res.files) {
                            if (f.path != null) {
                              final imported =
                                  await _fileService.importExternalPdf(f.path!);
                              if (!savedPdfs.any((x) => x.path == imported.path)) {
                                savedPdfs.insert(0, imported);
                              }
                              if (!selectedPaths.contains(imported.path)) {
                                selectedPaths.add(imported.path);
                              }
                            }
                          }
                          setSheetState(() {});
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: pal.ink,
                          backgroundColor: pal.surface,
                          side: BorderSide(color: pal.border),
                        ),
                        icon: Icon(
                          LucideIcons.folderPlus,
                          size: 16,
                          color: pal.ink,
                        ),
                        label: Text(
                          'Impor',
                          style: AppTheme.jakarta(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: pal.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (savedPdfs.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: pal.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: pal.border),
                      ),
                      child: Text(
                        'Belum ada file PDF di perangkat aplikasi. Ketuk Impor untuk memilih PDF dari penyimpanan.',
                        style: AppTheme.jakarta(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: pal.body,
                        ),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: savedPdfs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final file = savedPdfs[idx];
                          final orderIdx = selectedPaths.indexOf(file.path);
                          final isChecked = orderIdx >= 0;
                          return InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () {
                              setSheetState(() {
                                if (isChecked) {
                                  selectedPaths.remove(file.path);
                                } else {
                                  selectedPaths.add(file.path);
                                }
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: pal.surface,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isChecked ? pal.accent : pal.border,
                                  width: isChecked ? 1.6 : 1.0,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 26,
                                    height: 26,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color:
                                          isChecked ? pal.accent : pal.tray,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Text(
                                      isChecked ? '${orderIdx + 1}' : '',
                                      style: AppTheme.jakarta(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        tabular: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      p.basename(file.path),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.jakarta(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: pal.ink,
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
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton.icon(
                      onPressed: selectedPaths.length < 2
                          ? null
                          : () async {
                              Navigator.pop(ctx);
                              await _executePdfMerge(selectedPaths);
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: pal.accent,
                      ),
                      icon: const Icon(LucideIcons.merge, size: 18),
                      label: Text(
                        'Gabungkan (${selectedPaths.length} PDF)',
                        style: AppTheme.jakarta(
                          fontSize: 14,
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
          );
        },
      ),
    );
  }

  Future<void> _executePdfMerge(List<String> inputPaths) async {
    try {
      final outDir = await _fileService.getExportedPdfsDirectory();
      final stamp = DateFormat('ddMMM_HHmmss').format(DateTime.now());
      final title = 'Gabungan_$stamp';
      final outPath = p.join(outDir.path, '$title.pdf');
      final merged = await _pdfService.mergePdfs(
        inputPdfPaths: inputPaths,
        title: title,
        outputPath: outPath,
      );
      final publicLoc = await _scannerChannel.saveToDownloads(
        sourcePath: merged.outputPath,
        fileName: p.basename(merged.outputPath),
        mimeType: 'application/pdf',
      );
      if (!mounted) return;
      setState(() {
        _activeDockTab = 1;
        _activeFilesSubTab = 0;
        _galleryRefreshNonce++;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.sage,
          action: SnackBarAction(
            label: 'Bagikan',
            textColor: Colors.white,
            onPressed: () {
              SharePlus.instance.share(
                ShareParams(files: [XFile(merged.outputPath)]),
              );
            },
          ),
          content: Text(
            'PDF digabung ke $publicLoc',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.crimson,
          content: Text(
            'Gagal menggabungkan PDF: $e',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _mergeSelectedLibraryDocumentsToExport() async {
    final selectedDocs = _allDocuments
        .where((d) => _selectedDocIds.contains(d.id))
        .toList();
    if (selectedDocs.isEmpty) return;
    final combinedPages = [
      for (final d in selectedDocs) ...d.pages,
    ];
    if (combinedPages.isEmpty) return;

    final initialTitle =
        'Gabungan_${DateFormat('ddMMM_HHmm').format(DateTime.now())}';
    setState(() {
      _isSelectMode = false;
      _selectedDocIds.clear();
    });
    await showExportDocumentSheet(
      context,
      pages: combinedPages,
      initialTitle: initialTitle,
    );
  }

  Future<void> _deleteSelectedLibraryDocuments() async {
    final count = _selectedDocIds.length;
    if (count == 0) return;

    final pal = AppPalette.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: Text(
          'Hapus $count dokumen?',
          style: AppTheme.jakarta(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: pal.ink,
            tabular: true,
          ),
        ),
        content: Text(
          'Dokumen yang dihapus tidak dapat dikembalikan.',
          style: AppTheme.jakarta(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: pal.body,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.crimson),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    for (final id in List<String>.from(_selectedDocIds)) {
      await _fileService.deleteDocument(id);
      _allDocuments.removeWhere((d) => d.id == id);
    }
    await _fileService.saveDocuments(_allDocuments);
    if (!mounted) return;
    setState(() {
      _selectedDocIds.clear();
      _isSelectMode = false;
    });
  }

  void _showDocumentActionsSheet(ScanDocument doc) {
    final pal = AppPalette.of(context);
    final hasOtherGroups = _allDocuments.any((d) => d.id != doc.id);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  doc.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.jakarta(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: pal.ink,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Divider(color: pal.border, height: 1),
              ListTile(
                leading: Icon(
                  LucideIcons.slidersHorizontal,
                  size: 20,
                  color: pal.ink,
                ),
                title: Text(
                  'Buka Editor Pro',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openDocumentInEditor(doc);
                },
              ),
              if (hasOtherGroups)
                ListTile(
                  leading: Icon(
                    LucideIcons.folderInput,
                    size: 20,
                    color: pal.sage,
                  ),
                  title: Text(
                    'Tambahkan ke Kelompok Lain',
                    style: AppTheme.jakarta(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: pal.ink,
                    ),
                  ),
                  subtitle: Text(
                    'Jadikan halaman baru di kelompok foto/dokumen lain',
                    style: AppTheme.jakarta(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: pal.body,
                    ),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    if (!await _unlockIfLocked(doc) || !mounted) return;
                    _showMoveToAnotherGroupPicker([doc]);
                  },
                ),
              ListTile(
                leading: Icon(
                  LucideIcons.download,
                  size: 20,
                  color: pal.accent,
                ),
                title: Text(
                  'Ekspor & Kompresi (PDF / Foto)',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  if (!await _unlockIfLocked(doc) || !mounted) return;
                  await showExportDocumentSheet(
                    context,
                    pages: doc.pages,
                    initialTitle: doc.name,
                    persistedDocument: doc,
                  );
                  await _loadDocuments();
                },
              ),
              ListTile(
                leading: Icon(
                  LucideIcons.scanText,
                  size: 20,
                  color: pal.sage,
                ),
                title: Text(
                  'Jalankan Inspektur OCR',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openDocumentInInspector(doc, InspectorTab.ocr);
                },
              ),
              ListTile(
                leading: Icon(
                  LucideIcons.penTool,
                  size: 20,
                  color: pal.sage,
                ),
                title: Text(
                  'Bubuhkan Tanda Tangan',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openDocumentInInspector(doc, InspectorTab.sign);
                },
              ),
              ListTile(
                leading: Icon(
                  LucideIcons.tag,
                  size: 20,
                  color: pal.amberLabel,
                ),
                title: Text(
                  'Kelola Kategori & Tag',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
                subtitle: doc.tags.isNotEmpty
                    ? Text(
                        doc.tags.join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.jakarta(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: pal.body,
                        ),
                      )
                    : null,
                onTap: () async {
                  Navigator.pop(ctx);
                  if (!await _unlockIfLocked(doc) || !mounted) return;
                  _showManageTagsSheet(doc);
                },
              ),
              ListTile(
                leading: Icon(
                  doc.isLocked ? LucideIcons.lockOpen : LucideIcons.lock,
                  size: 20,
                  color: doc.isLocked ? pal.sage : pal.accent,
                ),
                title: Text(
                  doc.isLocked
                      ? 'Buka Kunci Biometrik'
                      : 'Kunci Dokumen (Sidik Jari)',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
                subtitle: Text(
                  doc.isLocked
                      ? 'Dokumen saat ini tersembunyi & terlindungi sidik jari'
                      : 'Sembunyikan pratinjau & wajibkan sidik jari saat dibuka',
                  style: AppTheme.jakarta(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: pal.body,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _toggleDocumentLock(doc);
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.pencil, size: 20, color: pal.ink),
                title: Text(
                  'Ganti Nama',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  if (!await _unlockIfLocked(doc) || !mounted) return;
                  _showRenameDocumentDialog(doc);
                },
              ),
              ListTile(
                leading: Icon(
                  LucideIcons.trash2,
                  size: 20,
                  color: pal.danger,
                ),
                title: Text(
                  'Hapus Dokumen',
                  style: AppTheme.jakarta(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: pal.danger,
                  ),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  if (!await _unlockIfLocked(doc) || !mounted) return;
                  _confirmDeleteSingleDocument(doc);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showRenameDocumentDialog(ScanDocument doc) async {
    final pal = AppPalette.of(context);
    final ctrl = TextEditingController(text: doc.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: Text(
          'Ganti Nama Dokumen',
          style: AppTheme.jakarta(
            fontSize: 17,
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
          decoration: const InputDecoration(
            hintText: 'Masukkan nama dokumen',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );

    if (newName != null && newName.isNotEmpty) {
      await _fileService.renameDocument(_allDocuments, doc.id, newName);
      await _loadDocuments();
    }
  }

  Future<void> _toggleDocumentLock(ScanDocument doc) async {
    final authed = await _scannerChannel.authenticateBiometric(
      title: doc.isLocked ? 'Buka Kunci Dokumen' : 'Kunci Dokumen',
      subtitle: doc.isLocked
          ? 'Verifikasi identitas untuk menonaktifkan kunci pada "${doc.name}"'
          : 'Verifikasi sidik jari untuk mengunci "${doc.name}"',
    );
    if (!authed || !mounted) return;
    doc.isLocked = !doc.isLocked;
    doc.updatedAt = DateTime.now();
    await _fileService.saveDocuments(_allDocuments);
    await _loadDocuments();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.sage,
        content: Text(
          doc.isLocked
              ? '"${doc.name}" sekarang dikunci dengan biometrik'
              : 'Kunci biometrik pada "${doc.name}" dinonaktifkan',
          style: const TextStyle(color: Colors.white),
        ),
      ),
    );
  }

  Future<void> _showManageTagsSheet(ScanDocument doc) async {
    final pal = AppPalette.of(context);
    String selectedCat = doc.category;
    final tagInputCtrl = TextEditingController();
    const editableCategories = [
      DocumentCategories.document,
      DocumentCategories.pdf,
      DocumentCategories.idCard,
      DocumentCategories.receipt,
    ];
    const builtInTagPresets = [
      'Penting',
      'Kuliah',
      'Kerja',
      'Identitas',
      'Pajak',
      'Keuangan',
      'Kontrak',
      'Nota',
      'Arsip',
    ];
    final existingCustomTags = _fileService.collectAllTags(_allDocuments);
    final suggestedTags = <String>[
      ...builtInTagPresets,
      for (final t in existingCustomTags)
        if (!builtInTagPresets.any((b) => b.toLowerCase() == t.toLowerCase()))
          t,
    ];

    Future<void> persistChanges() async {
      doc.category = selectedCat;
      doc.updatedAt = DateTime.now();
      await _fileService.saveDocuments(_allDocuments);
      if (mounted) {
        setState(() {
          if (_selectedTag != null &&
              !_allDocuments.any((d) => d.hasTag(_selectedTag!))) {
            _selectedTag = null;
          }
        });
      }
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          void addTagFromInput() {
            final raw = tagInputCtrl.text.trim();
            if (raw.isEmpty) return;
            setSheetState(() {
              doc.addTag(raw);
              if (!suggestedTags.any(
                (t) => t.toLowerCase() == raw.toLowerCase(),
              )) {
                suggestedTags.insert(0, raw);
              }
              tagInputCtrl.clear();
            });
            persistChanges();
          }

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.85,
              ),
              decoration: BoxDecoration(
                color: pal.sheet,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border(top: BorderSide(color: pal.border)),
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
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
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Kategori & Tag Dinamis',
                              style: AppTheme.jakarta(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: pal.ink,
                              ),
                            ),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx),
                            style: FilledButton.styleFrom(
                              backgroundColor: pal.accent,
                              minimumSize: const Size(76, 40),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                            ),
                            child: const Text('Selesai'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Kategori',
                        style: AppTheme.jakarta(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: pal.body,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final cat in editableCategories)
                            ChoiceChip(
                              label: Text(
                                cat,
                                style: AppTheme.jakarta(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: selectedCat == cat
                                      ? Colors.white
                                      : pal.ink,
                                ),
                              ),
                              selected: selectedCat == cat,
                              selectedColor: pal.accent,
                              backgroundColor: pal.surface,
                              onSelected: (_) {
                                setSheetState(() => selectedCat = cat);
                                persistChanges();
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Tag Aktif (ketuk x untuk langsung hapus)',
                        style: AppTheme.jakarta(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: pal.body,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (doc.tags.isEmpty)
                        Text(
                          'Belum ada tag. Tambah tag baru atau pilih saran cepat di bawah.',
                          style: AppTheme.jakarta(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: pal.mute,
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final tag in doc.tags)
                              InputChip(
                                label: Text(
                                  tag,
                                  style: AppTheme.jakarta(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: pal.amberLabel,
                                  ),
                                ),
                                backgroundColor:
                                    pal.amber.withValues(alpha: 0.16),
                                side: BorderSide(
                                  color: pal.amber.withValues(alpha: 0.45),
                                ),
                                deleteIcon: Icon(
                                  LucideIcons.x,
                                  size: 14,
                                  color: pal.amberLabel,
                                ),
                                deleteButtonTooltipMessage: 'Hapus tag $tag',
                                onDeleted: () {
                                  setSheetState(() => doc.removeTag(tag));
                                  persistChanges();
                                },
                              ),
                          ],
                        ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: tagInputCtrl,
                              style: AppTheme.jakarta(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: pal.ink,
                              ),
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => addTagFromInput(),
                              decoration: const InputDecoration(
                                labelText: 'Tambah Tag Baru',
                                hintText: 'Contoh: Pajak 2026, Skripsi',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 50,
                            child: FilledButton(
                              onPressed: addTagFromInput,
                              style: FilledButton.styleFrom(
                                backgroundColor: pal.sage,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                              ),
                              child: const Icon(LucideIcons.plus, size: 19),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Saran Tag Cepat (ketuk untuk aktif/nonaktif)',
                        style: AppTheme.jakarta(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: pal.body,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final preset in suggestedTags)
                            FilterChip(
                              label: Text(
                                preset,
                                style: AppTheme.jakarta(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: doc.hasTag(preset)
                                      ? Colors.white
                                      : pal.ink,
                                ),
                              ),
                              selected: doc.hasTag(preset),
                              selectedColor: pal.sage,
                              checkmarkColor: Colors.white,
                              backgroundColor: pal.surface,
                              onSelected: (checked) {
                                setSheetState(() {
                                  if (checked) {
                                    doc.addTag(preset);
                                  } else {
                                    doc.removeTag(preset);
                                  }
                                });
                                persistChanges();
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    await _loadDocuments();
  }

  Future<void> _confirmDeleteSingleDocument(ScanDocument doc) async {
    final pal = AppPalette.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: Text(
          'Hapus "${doc.name}"?',
          style: AppTheme.jakarta(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: pal.ink,
          ),
        ),
        content: Text(
          'Seluruh halaman dokumen ini akan dihapus dari pustaka.',
          style: AppTheme.jakarta(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: pal.body,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.crimson),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await _fileService.deleteDocument(doc.id);
      _allDocuments.removeWhere((d) => d.id == doc.id);
      await _fileService.saveDocuments(_allDocuments);
      await _loadDocuments();
    }
  }

  bool _matchesCategory(ScanDocument doc, String category) {
    if (category == DocumentCategories.all) return true;
    if (category == DocumentCategories.pdf) {
      return doc.category == DocumentCategories.pdf ||
          (doc.pdfPath != null && doc.pdfPath!.isNotEmpty);
    }
    return doc.category == category;
  }

  int _countForCategory(List<ScanDocument> searchedDocs, String category) {
    return searchedDocs.where((d) => _matchesCategory(d, category)).length;
  }

  List<ScanDocument> _computeVisibleDocuments() {
    final searched = _fileService.searchDocuments(_allDocuments, _searchQuery);
    final filtered = searched.where((d) {
      if (!_matchesCategory(d, _selectedCategory)) return false;
      if (_selectedTag != null && !d.hasTag(_selectedTag!)) return false;
      return true;
    }).toList();

    switch (_sortBy) {
      case DocumentSortBy.date:
        filtered.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case DocumentSortBy.name:
        filtered.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      case DocumentSortBy.size:
        filtered.sort(
          (a, b) => b.computeApproxBytes().compareTo(a.computeApproxBytes()),
        );
    }
    return filtered;
  }

  String _computeTotalLibrarySizeFormatted() {
    int totalBytes = 0;
    for (final doc in _allDocuments) {
      totalBytes += doc.computeApproxBytes();
    }
    if (totalBytes <= 0) return '0.0 MB';
    return DocCard.formatBytes(totalBytes);
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pal.systemOverlay,
      child: Scaffold(
        backgroundColor: pal.canvas,
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Positioned.fill(
                child: _activeDockTab == 0
                    ? _buildLibraryTab(pal)
                    : _buildToolsAndFilesTab(pal),
              ),
              _buildBottomFadeAndFloatingDock(pal),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLibraryTab(AppPalette pal) {
    final searchedDocs =
        _fileService.searchDocuments(_allDocuments, _searchQuery);
    final allCustomTags = _fileService.collectAllTags(_allDocuments);
    final visibleDocs = _computeVisibleDocuments();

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
                  _buildHeader(pal),
                  const SizedBox(height: 12),
                  _buildSearchAndViewToggleRow(pal),
                  const SizedBox(height: 10),
                  _buildPrivacyStatusRow(pal),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: _buildQuickToolsBentoStrip(pal),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 18),
              child: _buildCategoryPills(searchedDocs, pal),
            ),
          ),
          if (allCustomTags.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _buildDynamicTagFilterStrip(allCustomTags, pal),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: _buildSortBar(pal, visibleDocs.length),
            ),
          ),
          if (_isLoading)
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
                child: _buildEmptyState(pal),
              ),
            )
          else if (_isGridView)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 140),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  mainAxisExtent: 282,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) =>
                      _buildInteractiveDocItem(visibleDocs[index], pal),
                  childCount: visibleDocs.length,
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 140),
              sliver: SliverList.separated(
                itemCount: visibleDocs.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) =>
                    _buildInteractiveDocItem(visibleDocs[index], pal),
              ),
            ),
        ],
      ),
    );
  }

  /// Wraps each DocCard in DragTarget + LongPressDraggable (when >= 2 docs & not in batch select mode)
  /// so users can drag any photo/scan card directly onto another document card to merge pages!
  Widget _buildInteractiveDocItem(ScanDocument doc, AppPalette pal) {
    final isSelected = _selectedDocIds.contains(doc.id);
    final enableDragMerge = !_isSelectMode && _allDocuments.length >= 2;

    Widget buildCard({bool isDropHighlighted = false}) {
      return DocCard(
        document: doc,
        isGridView: _isGridView,
        isSelectMode: _isSelectMode,
        isSelected: isSelected,
        isDropTargetHighlighted: isDropHighlighted,
        onTap: () {
          if (_isSelectMode) {
            setState(() {
              if (isSelected) {
                _selectedDocIds.remove(doc.id);
                if (_selectedDocIds.isEmpty) _isSelectMode = false;
              } else {
                _selectedDocIds.add(doc.id);
              }
            });
          } else {
            _openDocumentInEditor(doc);
          }
        },
        onLongPress: enableDragMerge
            ? null
            : () {
                setState(() {
                  _isSelectMode = true;
                  _selectedDocIds.add(doc.id);
                });
              },
        onMoreTap: () => _showDocumentActionsSheet(doc),
      );
    }

    if (!enableDragMerge) {
      return buildCard();
    }

    return DragTarget<ScanDocument>(
      onWillAcceptWithDetails: (details) => details.data.id != doc.id,
      onAcceptWithDetails: (details) {
        HapticFeedback.mediumImpact();
        _confirmAndMergeDocumentIntoTarget(
          sourceDoc: details.data,
          targetDoc: doc,
        );
      },
      builder: (context, candidateData, _) {
        final isHovered = candidateData.isNotEmpty;
        final cardWidget = buildCard(isDropHighlighted: isHovered);

        return LongPressDraggable<ScanDocument>(
          data: doc,
          delay: const Duration(milliseconds: 340),
          onDragStarted: () => HapticFeedback.selectionClick(),
          feedback: Material(
            color: Colors.transparent,
            child: Container(
              width: 196,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: pal.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: pal.accent, width: 2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x38000000),
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.layers, size: 18, color: pal.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          doc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.jakarta(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: pal.ink,
                          ),
                        ),
                        Text(
                          'Seret ke kelompok tujuan (${doc.pageCount} hal)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.jakarta(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: pal.body,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.35,
            child: cardWidget,
          ),
          child: cardWidget,
        );
      },
    );
  }

  Widget _buildHeader(AppPalette pal) {
    if (_activeDockTab == 0 && _isSelectMode) {
      final selectedDocs = _allDocuments
          .where((d) => _selectedDocIds.contains(d.id))
          .toList(growable: false);
      final canMoveIntoAnother =
          selectedDocs.isNotEmpty && _allDocuments.length > selectedDocs.length;

      return SizedBox(
        height: 56,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Batal pilih',
              onPressed: () => setState(() {
                _isSelectMode = false;
                _selectedDocIds.clear();
              }),
              icon: Icon(LucideIcons.x, color: pal.ink),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '${_selectedDocIds.length} dipilih',
                style: AppTheme.jakarta(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                  tabular: true,
                ),
              ),
            ),
            if (canMoveIntoAnother)
              IconButton(
                tooltip: 'Tambahkan ke kelompok lain',
                onPressed: () => _showMoveToAnotherGroupPicker(selectedDocs),
                icon: Icon(LucideIcons.folderInput, color: pal.sage),
              ),
            IconButton(
              tooltip: 'Ekspor Gabungan',
              onPressed: _selectedDocIds.isNotEmpty
                  ? _mergeSelectedLibraryDocumentsToExport
                  : null,
              icon: Icon(LucideIcons.merge, color: pal.accent),
            ),
            IconButton(
              tooltip: 'Hapus pilihan',
              onPressed: _selectedDocIds.isNotEmpty
                  ? _deleteSelectedLibraryDocuments
                  : null,
              icon: Icon(LucideIcons.trash2, color: pal.danger),
            ),
          ],
        ),
      );
    }

    if (_activeDockTab == 1 && _subGallerySelectMode) {
      return SizedBox(
        height: 56,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Batal pilih',
              onPressed: _subGalleryClear,
              icon: Icon(LucideIcons.x, color: pal.ink),
            ),
            Expanded(
              child: Text(
                '$_subGallerySelectedCount file dipilih',
                style: AppTheme.jakarta(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                  tabular: true,
                ),
              ),
            ),
            if (_subGallerySelectAll != null)
              IconButton(
                tooltip: 'Pilih semua',
                onPressed: _subGallerySelectAll,
                icon: Icon(LucideIcons.checkCheck, color: pal.ink),
              ),
            if (_subGalleryCombinePdf != null)
              IconButton(
                tooltip: 'Gabung ke PDF',
                onPressed: _subGalleryCombinePdf,
                icon: Icon(LucideIcons.filePlus2, color: pal.accent),
              ),
            if (_subGalleryShare != null)
              IconButton(
                tooltip: 'Bagikan',
                onPressed: _subGalleryShare,
                icon: Icon(LucideIcons.share2, color: pal.sage),
              ),
            if (_subGalleryDelete != null)
              IconButton(
                tooltip: 'Hapus',
                onPressed: _subGalleryDelete,
                icon: Icon(LucideIcons.trash2, color: pal.danger),
              ),
          ],
        ),
      );
    }

    return SizedBox(
      height: 56,
      child: Row(
        children: [
          const BrandMark(size: 30),
          const SizedBox(width: 10),
          Text(
            'DocScanner',
            style: AppTheme.jakarta(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: pal.ink,
            ),
          ),
          const Spacer(),
          Semantics(
            button: true,
            label: 'Pengaturan',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                await Navigator.pushNamed(context, AppRoutes.settings);
                if (mounted) setState(() {});
              },
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: pal.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: pal.border),
                    ),
                    child: Icon(
                      LucideIcons.settings,
                      size: 19,
                      color: pal.ink,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchAndViewToggleRow(AppPalette pal) {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 48,
            decoration: BoxDecoration(
              color: pal.surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: pal.border),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Icon(LucideIcons.search, size: 18, color: pal.mute),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    style: AppTheme.jakarta(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: pal.ink,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: 'Cari dokumen atau teks',
                      hintStyle: AppTheme.jakarta(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: pal.mute,
                      ),
                    ),
                  ),
                ),
                if (_searchQuery.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(LucideIcons.x, size: 16, color: pal.mute),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        _buildGridListToggle(pal),
      ],
    );
  }

  Widget _buildGridListToggle(AppPalette pal) {
    final activeBg = pal.isDark ? pal.accent : AppColors.ink;
    return Container(
      height: 48,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: pal.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            label: 'Tampilan Grid',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _isGridView = true),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _isGridView ? activeBg : Colors.transparent,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  LucideIcons.layoutGrid,
                  size: 17,
                  color: _isGridView ? Colors.white : pal.body,
                ),
              ),
            ),
          ),
          Semantics(
            button: true,
            label: 'Tampilan Daftar',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _isGridView = false),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: !_isGridView ? activeBg : Colors.transparent,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  LucideIcons.list,
                  size: 17,
                  color: !_isGridView ? Colors.white : pal.body,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrivacyStatusRow(AppPalette pal) {
    final count = _allDocuments.length;
    final totalSize = _computeTotalLibrarySizeFormatted();

    return Row(
      children: [
        Icon(
          LucideIcons.shieldCheck,
          size: 14,
          color: pal.sage,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Diproses di perangkat | $count dokumen · $totalSize',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.jakarta(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: pal.body,
              tabular: true,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickToolsBentoStrip(AppPalette pal) {
    return SizedBox(
      height: 118,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          Semantics(
            button: true,
            label: 'Scan Baru, Deteksi tepi otomatis',
            child: Material(
              color: pal.accent,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _startNewScan,
                child: SizedBox(
                  width: 132,
                  height: 116,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: CustomPaint(
                          painter: _ScanCardArcsPainter(),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                LucideIcons.scanLine,
                                size: 19,
                                color: Colors.white,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              'Scan Baru',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.jakarta(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              'Deteksi tepi otomatis',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.jakarta(
                                fontSize: 10,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withValues(alpha: 0.88),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _SecondaryBentoToolCard(
            icon: LucideIcons.idCard,
            title: 'KTP 2 Sisi (A4)',
            pal: pal,
            onTap: () async {
              await Navigator.pushNamed(context, AppRoutes.idCardMode);
              await _loadDocuments();
            },
          ),
          const SizedBox(width: 10),
          _SecondaryBentoToolCard(
            icon: LucideIcons.imagePlus,
            title: 'Import Foto',
            pal: pal,
            onTap: _importFromGallery,
          ),
          const SizedBox(width: 10),
          _SecondaryBentoToolCard(
            icon: LucideIcons.scanText,
            title: 'Ekstrak Teks (OCR)',
            pal: pal,
            onTap: _handleQuickOcrTool,
          ),
          const SizedBox(width: 10),
          _SecondaryBentoToolCard(
            icon: LucideIcons.merge,
            title: 'Gabung PDF',
            pal: pal,
            onTap: _handleQuickMergePdfTool,
          ),
          const SizedBox(width: 10),
          _SecondaryBentoToolCard(
            icon: LucideIcons.penTool,
            title: 'Tanda Tangan',
            pal: pal,
            onTap: _handleQuickSignatureTool,
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryPills(
    List<ScanDocument> searchedDocs,
    AppPalette pal,
  ) {
    final activeBg = pal.isDark ? pal.accent : AppColors.ink;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: DocumentCategories.filterOrder.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, idx) {
          final cat = DocumentCategories.filterOrder[idx];
          final count = _countForCategory(searchedDocs, cat);
          final isSelected = _selectedCategory == cat;

          return Semantics(
            button: true,
            selected: isSelected,
            label: '$cat $count',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _selectedCategory = cat),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected ? activeBg : pal.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isSelected ? activeBg : pal.border,
                  ),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      cat,
                      style: AppTheme.jakarta(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isSelected ? Colors.white : pal.ink,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$count',
                      style: AppTheme.jakarta(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isSelected
                            ? Colors.white.withValues(alpha: 0.78)
                            : pal.body,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDynamicTagFilterStrip(List<String> tags, AppPalette pal) {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: tags.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, idx) {
          final tag = tags[idx];
          final isSelected = _selectedTag?.toLowerCase() == tag.toLowerCase();
          final tagCount =
              _allDocuments.where((d) => d.hasTag(tag)).length;

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() {
                _selectedTag = isSelected ? null : tag;
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: isSelected
                    ? pal.amber
                    : pal.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isSelected
                      ? pal.amber
                      : pal.amber.withValues(alpha: 0.38),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    LucideIcons.tag,
                    size: 12,
                    color: isSelected ? Colors.white : pal.amberLabel,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '$tag ($tagCount)',
                    style: AppTheme.jakarta(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? Colors.white : pal.amberLabel,
                      tabular: true,
                    ),
                  ),
                  if (isSelected) ...[
                    const SizedBox(width: 4),
                    const Icon(
                      LucideIcons.x,
                      size: 12,
                      color: Colors.white,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSortBar(AppPalette pal, int visibleCount) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Terbaru',
                style: AppTheme.jakarta(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: pal.ink,
                ),
              ),
              if (visibleCount >= 2 && !_isSelectMode)
                Text(
                  'Tahan & seret kartu ke kartu lain untuk gabung halaman',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.jakarta(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: pal.mute,
                  ),
                ),
            ],
          ),
        ),
        if (visibleCount > 0)
          TextButton(
            onPressed: () => setState(() {
              _isSelectMode = !_isSelectMode;
              if (!_isSelectMode) _selectedDocIds.clear();
            }),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(44, 36),
            ),
            child: Text(
              _isSelectMode ? 'Selesai' : 'Pilih',
              style: AppTheme.jakarta(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: pal.accent,
              ),
            ),
          ),
        PopupMenuButton<DocumentSortBy>(
          initialValue: _sortBy,
          onSelected: (next) => setState(() => _sortBy = next),
          color: pal.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: pal.border),
          ),
          itemBuilder: (_) => [
            for (final mode in DocumentSortBy.values)
              PopupMenuItem<DocumentSortBy>(
                value: mode,
                child: Row(
                  children: [
                    Icon(
                      mode == _sortBy
                          ? LucideIcons.check
                          : LucideIcons.arrowUpDown,
                      size: 15,
                      color: mode == _sortBy ? pal.accent : pal.body,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      mode.label,
                      style: AppTheme.jakarta(
                        fontSize: 13.5,
                        fontWeight: mode == _sortBy
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: pal.ink,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _sortBy.label,
                    style: AppTheme.jakarta(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: pal.body,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    LucideIcons.chevronDown,
                    size: 15,
                    color: pal.body,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(AppPalette pal) {
    final hasActiveFilter = _searchQuery.trim().isNotEmpty ||
        _selectedCategory != DocumentCategories.all ||
        _selectedTag != null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: pal.tray,
              shape: BoxShape.circle,
            ),
            child: Icon(
              hasActiveFilter ? LucideIcons.fileSearch : LucideIcons.scanLine,
              size: 28,
              color: pal.ink,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            hasActiveFilter
                ? 'Tidak ada dokumen yang cocok'
                : 'Pustaka dokumen masih kosong',
            textAlign: TextAlign.center,
            style: AppTheme.jakarta(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: pal.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hasActiveFilter
                ? 'Coba kata kunci lain atau tampilkan semua kategori dokumen.'
                : 'Pindai dokumen kertas, KTP, atau nota dengan deteksi tepi otomatis.',
            textAlign: TextAlign.center,
            style: AppTheme.jakarta(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: pal.body,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: hasActiveFilter
                ? () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                      _selectedCategory = DocumentCategories.all;
                      _selectedTag = null;
                    });
                  }
                : _startNewScan,
            style: FilledButton.styleFrom(
              backgroundColor: pal.accent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            icon: Icon(
              hasActiveFilter ? LucideIcons.rotateCcw : LucideIcons.scanLine,
              size: 17,
            ),
            label: Text(hasActiveFilter ? 'Reset Filter' : 'Mulai Scan'),
          ),
        ],
      ),
    );
  }

  Widget _buildToolsAndFilesTab(AppPalette pal) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(pal),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _UtilityActionChip(
                      icon: LucideIcons.folderPlus,
                      label: 'Impor PDF Perangkat',
                      pal: pal,
                      onTap: () async {
                        final res = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['pdf'],
                          allowMultiple: true,
                        );
                        if (res == null) return;
                        int count = 0;
                        for (final f in res.files) {
                          if (f.path != null) {
                            await _fileService.importExternalPdf(f.path!);
                            count++;
                          }
                        }
                        if (!mounted || count == 0) return;
                        setState(() {
                          _activeFilesSubTab = 0;
                          _galleryRefreshNonce++;
                        });
                      },
                    ),
                    const SizedBox(width: 8),
                    _UtilityActionChip(
                      icon: LucideIcons.merge,
                      label: 'Gabung PDF',
                      pal: pal,
                      onTap: _handleQuickMergePdfTool,
                    ),
                    const SizedBox(width: 8),
                    _UtilityActionChip(
                      icon: LucideIcons.penTool,
                      label: 'Tanda Tangan',
                      pal: pal,
                      onTap: _handleQuickSignatureTool,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: pal.track,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: pal.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => setState(() {
                                _activeFilesSubTab = 0;
                                _subGallerySelectMode = false;
                                _subGallerySelectedCount = 0;
                              }),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: _activeFilesSubTab == 0
                                      ? pal.surface
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                alignment: Alignment.center,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      LucideIcons.fileText,
                                      size: 15,
                                      color: _activeFilesSubTab == 0
                                          ? pal.ink
                                          : pal.body,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'File PDF',
                                      style: AppTheme.jakarta(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: _activeFilesSubTab == 0
                                            ? pal.ink
                                            : pal.body,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => setState(() {
                                _activeFilesSubTab = 1;
                                _subGallerySelectMode = false;
                                _subGallerySelectedCount = 0;
                              }),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: _activeFilesSubTab == 1
                                      ? pal.surface
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                alignment: Alignment.center,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      LucideIcons.image,
                                      size: 15,
                                      color: _activeFilesSubTab == 1
                                          ? pal.ink
                                          : pal.body,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'File Gambar',
                                      style: AppTheme.jakarta(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: _activeFilesSubTab == 1
                                            ? pal.ink
                                            : pal.body,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _buildGridListToggle(pal),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: _activeFilesSubTab == 0
              ? PdfGalleryScreen(
                  key: ValueKey('pdf_gal_$_galleryRefreshNonce'),
                  isGridView: _isGridView,
                  onSelectionChange: _handleSubGallerySelection,
                )
              : ImageGalleryScreen(
                  key: ValueKey('img_gal_$_galleryRefreshNonce'),
                  isGridView: _isGridView,
                  onSelectionChange: _handleSubGallerySelection,
                ),
        ),
      ],
    );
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
      _subGallerySelectMode = isSelectMode;
      _subGallerySelectedCount = count;
      _subGallerySelectAll = onSelectAll;
      _subGalleryDelete = onDelete;
      _subGalleryShare = onShare;
      _subGalleryClear = onCancel;
      _subGalleryCombinePdf = onCombinePdf;
    });
  }

  /// 120Hz-optimized Floating Bottom Navigation Dock (no GPU-blocking BackdropFilter blur).
  Widget _buildBottomFadeAndFloatingDock(AppPalette pal) {
    final bgColor = pal.canvas;
    final pillBg = pal.surface.withValues(alpha: 0.97);

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: RepaintBoundary(
        child: Stack(
          alignment: Alignment.bottomCenter,
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(
              child: Container(
                height: 112,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      bgColor.withValues(alpha: 0.0),
                      bgColor.withValues(alpha: 0.88),
                      bgColor,
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(
                bottom: 22 + MediaQuery.paddingOf(context).bottom * 0.4,
              ),
              child: SizedBox(
                width: 300,
                height: 88,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 300,
                      height: 68,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: pal.border),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: pal.isDark ? 0.36 : 0.10,
                            ),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _FloatingDockTabButton(
                              icon: LucideIcons.house,
                              label: 'Beranda',
                              isSelected: _activeDockTab == 0,
                              pal: pal,
                              onTap: () {
                                if (_activeDockTab != 0) {
                                  setState(() {
                                    _activeDockTab = 0;
                                    _subGallerySelectMode = false;
                                    _subGallerySelectedCount = 0;
                                  });
                                  _loadDocuments();
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 74),
                          Expanded(
                            child: _FloatingDockTabButton(
                              icon: LucideIcons.folderOpen,
                              label: 'Alat & File',
                              isSelected: _activeDockTab == 1,
                              pal: pal,
                              onTap: () {
                                if (_activeDockTab != 1) {
                                  setState(() {
                                    _activeDockTab = 1;
                                    _isSelectMode = false;
                                    _selectedDocIds.clear();
                                  });
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 0,
                      child: Semantics(
                        button: true,
                        label: 'Pindai dokumen baru',
                        child: GestureDetector(
                          onTap: _startNewScan,
                          child: Container(
                            width: 78,
                            height: 78,
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: bgColor,
                              shape: BoxShape.circle,
                            ),
                            child: Container(
                              width: 68,
                              height: 68,
                              decoration: BoxDecoration(
                                color: pal.accent,
                                shape: BoxShape.circle,
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x44C1502E),
                                    blurRadius: 14,
                                    offset: Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                LucideIcons.scanLine,
                                size: 26,
                                color: Colors.white,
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
          ],
        ),
      ),
    );
  }
}

class _ScanCardArcsPainter extends CustomPainter {
  const _ScanCardArcsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    final center = Offset(size.width * 0.92, size.height * 0.08);
    for (final radius in <double>[28, 48, 68]) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        math.pi * 0.42,
        math.pi * 0.72,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _SecondaryBentoToolCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final AppPalette pal;
  final VoidCallback onTap;

  const _SecondaryBentoToolCard({
    required this.icon,
    required this.title,
    required this.pal,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: title,
      child: Material(
        color: pal.surface,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            width: 104,
            height: 116,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: pal.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: pal.tray,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    icon,
                    size: 18,
                    color: pal.ink,
                  ),
                ),
                const Spacer(),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.jakarta(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                    height: 1.2,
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

class _UtilityActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final AppPalette pal;
  final VoidCallback onTap;

  const _UtilityActionChip({
    required this.icon,
    required this.label,
    required this.pal,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: pal.surface,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: pal.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: pal.accent),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: AppTheme.jakarta(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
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

class _FloatingDockTabButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isSelected;
  final AppPalette pal;
  final VoidCallback onTap;

  const _FloatingDockTabButton({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.pal,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isSelected ? pal.ink : pal.mute;

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 19,
                color: isSelected ? pal.accent : color,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.jakarta(
                  fontSize: 10.5,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemedActionTile extends StatelessWidget {
  final AppPalette pal;
  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ThemedActionTile({
    required this.pal,
    required this.icon,
    required this.accent,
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
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: pal.border),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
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
              Icon(
                LucideIcons.chevronRight,
                size: 18,
                color: pal.mute,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
