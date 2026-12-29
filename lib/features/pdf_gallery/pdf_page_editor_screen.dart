import 'dart:io';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../config/app_theme.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/pdf_service.dart';
import '../../widgets/reorderable_image_grid.dart';

/// Losslessly reorders or deletes pages of an existing PDF using Rust lopdf
/// while rendering fast page thumbnails via Android's native PdfRenderer.
class PdfPageEditorScreen extends StatefulWidget {
  final String pdfPath;
  const PdfPageEditorScreen({super.key, required this.pdfPath});

  @override
  State<PdfPageEditorScreen> createState() => _PdfPageEditorScreenState();
}

class _PdfPageEntry {
  final int originalIndex;

  /// Empty until the page is drawn.
  String thumbPath = '';

  _PdfPageEntry(this.originalIndex);
}

class _PdfPageEditorScreenState extends State<PdfPageEditorScreen> {
  final PdfService _pdfService = PdfService();
  final NativeScannerChannel _nativeChannel = NativeScannerChannel();

  List<_PdfPageEntry> _entries = [];
  bool _isLoading = true;
  bool _isSaving = false;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _loadPageThumbs();
  }

  @override
  void dispose() {
    for (final entry in _entries) {
      try {
        final f = File(entry.thumbPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    super.dispose();
  }

  Future<void> _loadPageThumbs() async {
    try {
      final count = await _nativeChannel.getPdfPageCount(widget.pdfPath);
      final tempDir = await getTemporaryDirectory();
      final stamp = DateTime.now().microsecondsSinceEpoch;
      if (!mounted) return;
      // Every page is listed right away, also one that cannot be drawn: saving keeps only the
      // listed pages.
      final entries = [for (int i = 0; i < count; i++) _PdfPageEntry(i)];
      setState(() {
        _entries = List.of(entries);
        _isLoading = false;
      });

      for (final entry in entries) {
        if (!_entries.contains(entry)) continue;
        final i = entry.originalIndex;
        final thumbPath = p.join(tempDir.path, 'pdf_thumb_${stamp}_$i.jpg');
        final out = await _nativeChannel.renderPdfPageThumb(
          pdfPath: widget.pdfPath,
          pageIndex: i,
          maxWidth: 420,
          outputPath: thumbPath,
        );
        if (out == null) continue;
        if (!mounted) {
          await File(out).delete();
          return;
        }
        setState(() => entry.thumbPath = out);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memuat halaman PDF: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      final item = _entries.removeAt(oldIndex);
      _entries.insert(newIndex, item);
      _changed = true;
    });
  }

  Future<void> _deletePage(int index) async {
    if (_entries.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PDF membutuhkan minimal 1 halaman')),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: const Text('Hapus Halaman?'),
        content: const Text(
          'Halaman ini akan dihapus secara lossless setelah perubahan disimpan.',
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
    if (confirmed != true) return;

    final removed = _entries.removeAt(index);
    try {
      final f = File(removed.thumbPath);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
    setState(() => _changed = true);
  }

  Future<void> _saveChanges() async {
    if (_entries.isEmpty) return;

    setState(() => _isSaving = true);
    try {
      await _pdfService.reorderPdfPages(
        inputPdfPath: widget.pdfPath,
        pageIndices: _entries.map((e) => e.originalIndex).toList(),
        outputPath: widget.pdfPath,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Urutan halaman PDF tersimpan tanpa kehilangan kualitas',
          ),
          backgroundColor: AppColors.secondary,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal menyimpan PDF: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _handleBack() async {
    if (!_changed) {
      Navigator.pop(context, false);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        title: const Text('Buang Perubahan?'),
        content: const Text(
          'Perubahan urutan atau hapus halaman belum disimpan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Buang'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      Navigator.pop(context, false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF11100E),
        appBar: AppBar(
          backgroundColor: const Color(0xFF1C1A17),
          foregroundColor: Colors.white,
          leading: IconButton(
            icon: const Icon(LucideIcons.arrowLeft, size: 20),
            tooltip: 'Kembali',
            onPressed: _handleBack,
          ),
          title: Text('Susun Halaman (${_entries.length} hal)'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton.icon(
                onPressed: (_isSaving || _entries.isEmpty)
                    ? null
                    : _saveChanges,
                icon: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(
                        LucideIcons.check,
                        size: 16,
                        color: Color(0xFF9CC5A8),
                      ),
                label: const Text(
                  'Simpan',
                  style: TextStyle(
                    color: Color(0xFF9CC5A8),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
        body: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.secondary),
              )
            : _entries.isEmpty
            ? const Center(
                child: Text(
                  'Tidak ada halaman PDF yang dapat ditampilkan',
                  style: TextStyle(color: Colors.white70),
                ),
              )
            : ReorderableImageGrid(
                imagePaths: _entries.map((e) => e.thumbPath).toList(),
                onTap: (_) {},
                onReorder: _onReorder,
                onLongPressItem: _deletePage,
              ),
      ),
    );
  }
}
