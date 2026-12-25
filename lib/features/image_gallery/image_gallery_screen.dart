import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/pdf_service.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/settings_service.dart';
import '../../widgets/gallery_selection_callback.dart';
import '../../widgets/pdf_name_dialog.dart';

/// Displays exported JPG images stored inside app-private `DocScanner/exports/images/`,
/// with Rust compression, combine-to-PDF, MediaStore Gallery export, and sharing.
class ImageGalleryScreen extends StatefulWidget {
  final bool isGridView;
  final GallerySelectionChanged? onSelectionChange;

  const ImageGalleryScreen({
    super.key,
    this.isGridView = true,
    this.onSelectionChange,
  });

  @override
  State<ImageGalleryScreen> createState() => _ImageGalleryScreenState();
}

class _ImageGalleryScreenState extends State<ImageGalleryScreen> {
  final FileService _fileService = FileService();
  final RustImagingService _rustImaging = RustImagingService();
  final NativeScannerChannel _nativeChannel = NativeScannerChannel();

  List<File> _imageFiles = [];
  bool _isLoading = true;
  bool _isSelectMode = false;
  final Set<String> _selectedPaths = {};

  @override
  void initState() {
    super.initState();
    _loadImages();
  }

  Future<void> _loadImages() async {
    setState(() => _isLoading = true);
    final files = await _fileService.listSavedImages();
    if (!mounted) return;
    setState(() {
      _imageFiles = files;
      _isLoading = false;
    });
  }

  Future<void> _compressImage(File file, String name) async {
    final beforeSize = await file.length();
    if (!mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      ),
    );

    try {
      final level = await SettingsService().loadCompressionLevel();
      final recipe = PageEditRecipeExt.defaultsForSource(file.path);
      await _rustImaging.exportPageImage(
        recipe,
        outputPath: file.path,
        quality: level.quality,
        maxDimension: level.maxDimension,
      );
      final afterSize = await file.length();

      if (!mounted) return;
      Navigator.pop(context);

      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
          title: const Text('Kompres Selesai'),
          content: Text(
            '"$name"\n${_fileService.formatBytes(beforeSize)} -> ${_fileService.formatBytes(afterSize)}',
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      _loadImages();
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

  Future<void> _saveToPublicGallery(File file) async {
    try {
      final dest = await _nativeChannel.saveToGallery(
        sourcePath: file.path,
        fileName: p.basename(file.path),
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
          content: Text('Gagal menyimpan ke Galeri: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _deleteImage(File file, String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: const Text('Hapus Gambar?'),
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
      _loadImages();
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
      _combineSelectedToPdf,
    );
  }

  void _shareSelected() {
    if (_selectedPaths.isEmpty) return;
    final files = _selectedPaths.map(XFile.new).toList();
    SharePlus.instance.share(
      ShareParams(
        files: files,
        subject: 'Berbagi ${_selectedPaths.length} Gambar',
        text: 'Membagikan gambar dari DocScanner',
      ),
    );
    _cancelSelection();
  }

  Future<void> _combineSelectedToPdf() async {
    if (_selectedPaths.isEmpty) return;
    final paths = _selectedPaths.toList();

    final settings = await SettingsService().loadSettings();
    if (!mounted) return;

    final defaultName =
        'Gabungan_${DateTime.now().day}-${DateTime.now().month}-${DateTime.now().year}';
    final result = await showPdfNameDialog(
      context,
      defaultName: defaultName,
      defaultWatermarkText: settings.watermarkText,
    );
    if (result == null) return;

    setState(() => _isLoading = true);
    try {
      final pdfPath = await PdfService().generatePdfFromImagePaths(
        imagePaths: paths,
        documentName: result.name,
        targetSizeMb: settings.defaultTargetMb,
        showPageNumbers: settings.showPageNumbers,
        watermarkText: result.watermarkText,
        makeSearchable: result.makeSearchable,
      );
      final size = await File(pdfPath).length();

      _cancelSelection();
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'PDF "${result.name}" dibuat (${_fileService.formatBytes(size)})',
          ),
          backgroundColor: AppColors.secondary,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal membuat PDF: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  void _selectAll() {
    setState(() {
      if (_selectedPaths.length == _imageFiles.length) {
        _selectedPaths.clear();
        _isSelectMode = false;
      } else {
        _selectedPaths
          ..clear()
          ..addAll(_imageFiles.map((f) => f.path));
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

  Future<void> _deleteSelected() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: const Text('Hapus Gambar?'),
        content: Text(
          'Apakah kamu yakin ingin menghapus ${_selectedPaths.length} gambar terpilih?',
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
      }
      _cancelSelection();
      _loadImages();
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

  Future<void> _shareImage(File file) async {
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
  }

  Future<void> _openImage(File file) async {
    try {
      await OpenFilex.open(file.path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal membuka gambar: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _renameImage(File file, String currentName) async {
    final controller = TextEditingController(text: currentName);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: const Text('Ganti Nama Gambar'),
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
      final ext = p.extension(file.path);
      final safe = FileService.sanitizeFileName(newName);
      final newPath = p.join(dir, '$safe$ext');
      try {
        await file.rename(newPath);
        _loadImages();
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

  void _showImageOptions(File file) {
    final pal = AppPalette.of(context);
    final name = p.basenameWithoutExtension(file.path);
    showModalBottomSheet(
      context: context,
      backgroundColor: pal.sheet,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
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
              Text(
                name,
                style: TextStyle(
                  color: pal.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Divider(color: pal.border, height: 1),
              ListTile(
                leading: Icon(LucideIcons.externalLink, size: 20, color: pal.ink),
                title: Text('Buka Gambar', style: TextStyle(color: pal.ink)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openImage(file);
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.download, size: 20, color: pal.accent),
                title: Text(
                  'Simpan ke Download/DocScanner/Foto',
                  style: TextStyle(color: pal.ink),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _saveToPublicGallery(file);
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.minimize2, size: 20, color: pal.ink),
                title: Text('Kompres Gambar', style: TextStyle(color: pal.ink)),
                onTap: () {
                  Navigator.pop(ctx);
                  _compressImage(file, name);
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.pencil, size: 20, color: pal.ink),
                title: Text('Ganti Nama', style: TextStyle(color: pal.ink)),
                onTap: () {
                  Navigator.pop(ctx);
                  _renameImage(file, name);
                },
              ),
              ListTile(
                leading: Icon(
                  LucideIcons.share2,
                  size: 20,
                  color: pal.sage,
                ),
                title: Text('Bagikan', style: TextStyle(color: pal.ink)),
                onTap: () {
                  Navigator.pop(ctx);
                  _shareImage(file);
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
                  _deleteImage(file, name);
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
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }
    if (_imageFiles.isEmpty) return _buildEmptyState();

    return RefreshIndicator(
      onRefresh: _loadImages,
      color: AppColors.primary,
      child: widget.isGridView
          ? GridView.builder(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 128),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                childAspectRatio: 0.85,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemCount: _imageFiles.length,
              itemBuilder: (context, index) =>
                  _buildImageGridCard(_imageFiles[index]),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 128),
              itemCount: _imageFiles.length,
              itemBuilder: (context, index) =>
                  _buildImageListCard(_imageFiles[index]),
            ),
    );
  }

  Widget _buildCheckbox(bool isSelected) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color:
            isSelected ? AppColors.accent2 : Colors.black.withValues(alpha: 0.3),
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? AppColors.accent2 : Colors.white,
          width: 2,
        ),
      ),
      child: isSelected
          ? const Icon(LucideIcons.check, color: Colors.white, size: 14)
          : null,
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
              child: Icon(
                LucideIcons.image,
                size: 32,
                color: pal.ink,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Belum ada gambar diekspor',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              'Pilih format Gambar JPG pada menu Ekspor di Editor.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageGridCard(File file) {
    final pal = AppPalette.of(context);
    final name = p.basenameWithoutExtension(file.path);
    final isSelected = _selectedPaths.contains(file.path);

    return GestureDetector(
      onTap: () {
        if (_isSelectMode) {
          _toggleSelection(file.path);
        } else {
          _openImage(file);
        }
      },
      onLongPress: () {
        if (!_isSelectMode) _showImageOptions(file);
      },
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? pal.accent : pal.border,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.file(file, fit: BoxFit.cover, cacheWidth: 300),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  color: Colors.black.withValues(alpha: 0.55),
                  child: Text(
                    name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (_isSelectMode)
                Positioned(
                  top: 6,
                  right: 6,
                  child: GestureDetector(
                    onTap: () => _toggleSelection(file.path),
                    child: _buildCheckbox(isSelected),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildImageListCard(File file) {
    final pal = AppPalette.of(context);
    final name = p.basenameWithoutExtension(file.path);
    final isSelected = _selectedPaths.contains(file.path);
    final stat = file.statSync();
    final dateStr = DateFormat('dd MMM yyyy').format(stat.modified);
    final sizeFormatted = _fileService.formatBytes(stat.size);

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
              _openImage(file);
            }
          },
          onLongPress: () {
            if (!_isSelectMode) _showImageOptions(file);
          },
          child: Container(
            padding: const EdgeInsets.all(10),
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
                    width: 56,
                    height: 56,
                    child: Image.file(file, fit: BoxFit.cover, cacheWidth: 160),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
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
                        '$dateStr · $sizeFormatted',
                        style: TextStyle(
                          fontSize: 12,
                          color: pal.body,
                        ),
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
                    tooltip: 'Opsi Gambar',
                    onPressed: () => _showImageOptions(file),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
