import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../config/app_theme.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/pdf_service.dart';
import '../../services/settings_service.dart';
import '../../widgets/gallery_selection_callback.dart';
import 'pdf_page_editor_screen.dart';

/// Displays exported and imported PDFs from app-private storage, with native PdfRenderer thumbnails,
/// lossless page reordering/deletion, compression, MediaStore Download export, and sharing.
class PdfGalleryScreen extends StatefulWidget {
  final bool isGridView;
  final GallerySelectionChanged? onSelectionChange;

  const PdfGalleryScreen({
    super.key,
    this.isGridView = true,
    this.onSelectionChange,
  });

  @override
  State<PdfGalleryScreen> createState() => _PdfGalleryScreenState();
}

class _PdfGalleryScreenState extends State<PdfGalleryScreen> {
  final FileService _fileService = FileService();
  final NativeScannerChannel _nativeChannel = NativeScannerChannel();
  List<File> _pdfFiles = [];
  bool _isLoading = true;

  bool _isSelectMode = false;
  final Set<String> _selectedPaths = {};

  static final Map<String, Uint8List> _thumbnailCache = {};

  /// Thumbnails being drawn. Every rebuild asks again, and PDFs are drawn one at a time, so
  /// repeated jobs would hold up whatever is opened next.
  static final Map<String, Future<Uint8List?>> _thumbnailJobs = {};

  Future<Uint8List?> _generatePdfThumbnail(File file) =>
      _thumbnailJobs[file.path] ??= _drawPdfThumbnail(
        file,
      ).whenComplete(() => _thumbnailJobs.remove(file.path));

  Future<Uint8List?> _drawPdfThumbnail(File file) async {
    if (_thumbnailCache.containsKey(file.path)) {
      return _thumbnailCache[file.path];
    }
    try {
      final tempDir = await getTemporaryDirectory();
      final outPath = p.join(
        tempDir.path,
        'pdf_thumb_cover_${file.path.hashCode.abs()}.jpg',
      );
      final saved = await _nativeChannel.renderPdfPageThumb(
        pdfPath: file.path,
        pageIndex: 0,
        maxWidth: 320,
        outputPath: outPath,
      );
      if (saved != null && File(saved).existsSync()) {
        final bytes = await File(saved).readAsBytes();
        _thumbnailCache[file.path] = bytes;
        return bytes;
      }
    } catch (_) {}
    return null;
  }

  @override
  void initState() {
    super.initState();
    _loadPdfs();
  }

  Future<void> _loadPdfs() async {
    setState(() => _isLoading = true);
    final files = await _fileService.listSavedPdfs();
    if (!mounted) return;
    setState(() {
      _pdfFiles = files;
      _isLoading = false;
    });
  }

  Future<void> _compressPdf(File file, String name) async {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      ),
    );

    try {
      final settings = await SettingsService().loadSettings();
      final result = await PdfService().recompressExistingPdf(
        file.path,
        targetSizeMb: settings.defaultTargetMb,
      );
      _thumbnailCache.remove(file.path);

      if (!mounted) return;
      Navigator.pop(context);

      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
          title: Text(
            result.result == RecompressResult.replaced
                ? 'Kompres Selesai'
                : 'PDF Tidak Diubah',
          ),
          content: Text(switch (result.result) {
            RecompressResult.replaced =>
              '"$name"\n${_fileService.formatBytes(result.before)} -> ${_fileService.formatBytes(result.after)}',
            RecompressResult.notSmaller =>
              '"$name" tidak bisa dibuat lebih kecil lagi. '
                  'File aslinya tetap dipakai.',
            RecompressResult.unreadable =>
              'Ada halaman "$name" yang tidak bisa dibaca. '
                  'File aslinya tetap dipakai supaya tidak ada halaman yang hilang.',
          }),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      _loadPdfs();
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal kompres: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _exportToPublicDownloads(File file) async {
    try {
      final dest = await _nativeChannel.saveToDownloads(
        sourcePath: file.path,
        fileName: p.basename(file.path),
        mimeType: 'application/pdf',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Disimpan ke $dest'),
          backgroundColor: AppColors.secondary,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal menyimpan ke Perangkat: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _deletePdf(File file, String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: const Text('Hapus PDF?'),
        content: Text('Apakah kamu yakin ingin menghapus "$name"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _fileService.deleteFile(file.path);
      _thumbnailCache.remove(file.path);
      _loadPdfs();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('"$name" berhasil dihapus'),
            backgroundColor: AppColors.secondary,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _updateParentSelection() {
    widget.onSelectionChange?.call(
      _isSelectMode,
      _selectedPaths.length,
      _selectAll,
      _deleteSelected,
      _shareSelected,
      _cancelSelection,
    );
  }

  void _selectAll() {
    setState(() {
      if (_selectedPaths.length == _pdfFiles.length) {
        _selectedPaths.clear();
        _isSelectMode = false;
      } else {
        _selectedPaths
          ..clear()
          ..addAll(_pdfFiles.map((f) => f.path));
        _isSelectMode = true;
      }
      _updateParentSelection();
    });
  }

  void _cancelSelection() {
    setState(() {
      _isSelectMode = false;
      _selectedPaths.clear();
      _updateParentSelection();
    });
  }

  void _shareSelected() {
    if (_selectedPaths.isEmpty) return;
    final files = _selectedPaths.map(XFile.new).toList();
    SharePlus.instance.share(
      ShareParams(
        files: files,
        subject: 'Berbagi ${_selectedPaths.length} PDF',
        text: 'Membagikan PDF dari DocScanner',
      ),
    );
    _cancelSelection();
  }

  Future<void> _deleteSelected() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: const Text('Hapus PDF?'),
        content: Text(
          'Apakah kamu yakin ingin menghapus ${_selectedPaths.length} PDF terpilih?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _isLoading = true);
      for (final path in _selectedPaths) {
        await _fileService.deleteFile(path);
        _thumbnailCache.remove(path);
      }
      _cancelSelection();
      _loadPdfs();
    }
  }

  void _toggleSelection(String path) {
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
        if (_selectedPaths.isEmpty) _isSelectMode = false;
      } else {
        _selectedPaths.add(path);
        _isSelectMode = true;
      }
      _updateParentSelection();
    });
  }

  Future<void> _renamePdf(File file, String currentName) async {
    final controller = TextEditingController(text: currentName);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: const Text('Ganti Nama PDF'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Nama baru'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );

    if (newName != null && newName.isNotEmpty && newName != currentName) {
      final dir = p.dirname(file.path);
      final safeName = FileService.sanitizeFileName(newName);
      final newPath = p.join(dir, '$safeName.pdf');
      try {
        await file.rename(newPath);
        _thumbnailCache.remove(file.path);
        _loadPdfs();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Gagal mengganti nama: $e'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    }
  }

  Future<void> _openPdf(File file) async {
    try {
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Tidak dapat membuka PDF: ${result.message}'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal membuka: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _sharePdf(File file) async {
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
  }

  void _showPdfOptions(File file, Map<String, dynamic> info) {
    final pal = AppPalette.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: pal.sheet,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: pal.handle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    info['name'] as String,
                    style: TextStyle(
                      color: pal.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  info['sizeFormatted'] as String,
                  style: TextStyle(color: pal.body, fontSize: 12),
                ),
                const SizedBox(height: 12),
                Divider(color: pal.border, height: 1),
                ListTile(
                  leading: Icon(
                    LucideIcons.externalLink,
                    size: 20,
                    color: pal.ink,
                  ),
                  title: Text('Buka PDF', style: TextStyle(color: pal.ink)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openPdf(file);
                  },
                ),
                ListTile(
                  leading: Icon(LucideIcons.layers, size: 20, color: pal.ink),
                  title: Text(
                    'Susun / Hapus Halaman (Lossless)',
                    style: TextStyle(color: pal.ink),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final changed = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PdfPageEditorScreen(pdfPath: file.path),
                      ),
                    );
                    if (changed == true) {
                      _thumbnailCache.remove(file.path);
                      _loadPdfs();
                    }
                  },
                ),
                ListTile(
                  leading: Icon(
                    LucideIcons.minimize2,
                    size: 20,
                    color: pal.ink,
                  ),
                  title: Text(
                    'Kompres Ukuran',
                    style: TextStyle(color: pal.ink),
                  ),
                  subtitle: Text(
                    'Halaman jadi gambar, jadi teksnya tidak bisa dicari lagi',
                    style: TextStyle(color: pal.body, fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _compressPdf(file, info['name'] as String);
                  },
                ),
                ListTile(
                  leading: Icon(
                    LucideIcons.download,
                    size: 20,
                    color: pal.accent,
                  ),
                  title: Text(
                    'Simpan ke Download/DocScanner/PDF',
                    style: TextStyle(color: pal.ink),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _exportToPublicDownloads(file);
                  },
                ),
                ListTile(
                  leading: Icon(LucideIcons.pencil, size: 20, color: pal.ink),
                  title: Text('Ganti Nama', style: TextStyle(color: pal.ink)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _renamePdf(file, info['name'] as String);
                  },
                ),
                ListTile(
                  leading: Icon(LucideIcons.share2, size: 20, color: pal.sage),
                  title: Text('Bagikan', style: TextStyle(color: pal.ink)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _sharePdf(file);
                  },
                ),
                ListTile(
                  leading: Icon(
                    LucideIcons.trash2,
                    size: 20,
                    color: pal.danger,
                  ),
                  title: Text(
                    'Hapus',
                    style: TextStyle(
                      color: pal.danger,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _deletePdf(file, info['name'] as String);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }
    if (_pdfFiles.isEmpty) {
      return _buildEmptyState();
    }

    return RefreshIndicator(
      onRefresh: _loadPdfs,
      color: AppColors.primary,
      child: widget.isGridView
          ? GridView.builder(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 128),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: 0.82,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              itemCount: _pdfFiles.length,
              itemBuilder: (context, index) {
                final file = _pdfFiles[index];
                final info = _fileService.getPdfInfo(file);
                return _buildPdfGridCard(file, info);
              },
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 128),
              itemCount: _pdfFiles.length,
              itemBuilder: (context, index) {
                final file = _pdfFiles[index];
                final info = _fileService.getPdfInfo(file);
                return _buildPdfListCard(file, info);
              },
            ),
    );
  }

  Widget _buildEmptyState() {
    final pal = AppPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: pal.tray,
                shape: BoxShape.circle,
              ),
              child: Icon(LucideIcons.fileText, size: 32, color: pal.ink),
            ),
            const SizedBox(height: 16),
            Text(
              'Belum ada file PDF tersimpan',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              'Ekspor dokumen ke PDF dari Editor atau gunakan alat Gabung PDF.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCheckbox(bool isSelected) {
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: isSelected
            ? AppColors.accent2
            : Colors.black.withValues(alpha: 0.3),
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? AppColors.accent2 : Colors.white,
          width: 2,
        ),
      ),
      child: isSelected
          ? const Icon(LucideIcons.check, color: Colors.white, size: 15)
          : null,
    );
  }

  Widget _buildPdfGridCard(File file, Map<String, dynamic> info) {
    final pal = AppPalette.of(context);
    final modified = info['modified'] as DateTime;
    final dateStr = DateFormat('dd MMM').format(modified);
    final isSelected = _selectedPaths.contains(file.path);

    return Material(
      color: pal.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          if (_isSelectMode) {
            _toggleSelection(file.path);
          } else {
            _openPdf(file);
          }
        },
        onLongPress: () {
          if (!_isSelectMode) _showPdfOptions(file, info);
        },
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isSelected ? pal.accent : pal.border,
              width: isSelected ? 2 : 1,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: Stack(
              fit: StackFit.expand,
              children: [
                FutureBuilder<Uint8List?>(
                  future: _generatePdfThumbnail(file),
                  builder: (context, snapshot) {
                    if (snapshot.hasData) {
                      return Image.memory(snapshot.data!, fit: BoxFit.cover);
                    }
                    return Container(
                      color: pal.tray,
                      child: Center(
                        child: Icon(
                          LucideIcons.fileText,
                          color: pal.accent,
                          size: 36,
                        ),
                      ),
                    );
                  },
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: IconButton(
                    icon: Icon(LucideIcons.ellipsis, size: 18, color: pal.ink),
                    style: IconButton.styleFrom(
                      backgroundColor: pal.surface.withValues(alpha: 0.92),
                      minimumSize: const Size(36, 36),
                    ),
                    tooltip: 'Opsi PDF',
                    onPressed: () => _showPdfOptions(file, info),
                  ),
                ),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    color: pal.surface,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          info['name'] as String,
                          style: TextStyle(
                            color: pal.ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$dateStr · ${info['sizeFormatted']}',
                          style: TextStyle(color: pal.body, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_isSelectMode)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: GestureDetector(
                      onTap: () => _toggleSelection(file.path),
                      behavior: HitTestBehavior.opaque,
                      child: _buildCheckbox(isSelected),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPdfListCard(File file, Map<String, dynamic> info) {
    final pal = AppPalette.of(context);
    final modified = info['modified'] as DateTime;
    final dateStr = DateFormat('dd MMM yyyy').format(modified);
    final isSelected = _selectedPaths.contains(file.path);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: pal.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            if (_isSelectMode) {
              _toggleSelection(file.path);
            } else {
              _openPdf(file);
            }
          },
          onLongPress: () {
            if (!_isSelectMode) _showPdfOptions(file, info);
          },
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isSelected ? pal.accent : pal.border,
                width: isSelected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 48,
                    height: 60,
                    child: FutureBuilder<Uint8List?>(
                      future: _generatePdfThumbnail(file),
                      builder: (context, snapshot) {
                        if (snapshot.hasData) {
                          return Image.memory(
                            snapshot.data!,
                            fit: BoxFit.cover,
                          );
                        }
                        return Container(
                          color: pal.tray,
                          child: Icon(
                            LucideIcons.fileText,
                            color: pal.accent,
                            size: 22,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        info['name'] as String,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: pal.ink,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$dateStr · ${info['sizeFormatted']}',
                        style: TextStyle(fontSize: 12, color: pal.body),
                      ),
                    ],
                  ),
                ),
                if (_isSelectMode)
                  GestureDetector(
                    onTap: () => _toggleSelection(file.path),
                    child: _buildCheckbox(isSelected),
                  )
                else
                  IconButton(
                    icon: Icon(LucideIcons.ellipsis, size: 18, color: pal.ink),
                    tooltip: 'Opsi PDF',
                    onPressed: () => _showPdfOptions(file, info),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
