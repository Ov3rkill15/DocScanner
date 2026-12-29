import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../config/app_theme.dart';
import '../../models/compression_level.dart';
import '../../models/scan_document.dart';
import '../../models/scan_page.dart';
import '../../services/exported_files.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/ocr_service.dart';
import '../../services/pdf_service.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/settings_service.dart';
import '../../src/rust/api/pdf_api.dart';

enum ExportFormat { pdf, jpg }

/// Opens Screen 06: Ekspor & Kompresi Bottom Sheet over dimmed backdrop.
Future<bool?> showExportDocumentSheet(
  BuildContext context, {
  required List<ScanPage> pages,
  required String initialTitle,
  ScanDocument? persistedDocument,
  String? initialWatermarkText,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ExportSheet(
      pages: pages,
      initialTitle: initialTitle,
      persistedDocument: persistedDocument,
      initialWatermarkText: initialWatermarkText,
    ),
  );
}

class ExportSheet extends StatefulWidget {
  final List<ScanPage> pages;
  final String initialTitle;
  final ScanDocument? persistedDocument;
  final String? initialWatermarkText;
  final PdfService? pdfService;
  final RustImagingService? imagingService;
  final NativeScannerChannel? nativeChannel;
  final FileService? fileService;
  final OcrService? ocrService;

  const ExportSheet({
    super.key,
    required this.pages,
    required this.initialTitle,
    this.persistedDocument,
    this.initialWatermarkText,
    this.pdfService,
    this.imagingService,
    this.nativeChannel,
    this.fileService,
    this.ocrService,
  });

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  late final PdfService _pdfService;
  late final RustImagingService _imagingService;
  late final NativeScannerChannel _nativeChannel;
  late final FileService _fileService;
  late final _exports = ExportedFiles(_fileService);
  late final OcrService _ocrService;

  late final TextEditingController _fileNameController;
  ExportFormat _format = ExportFormat.pdf;

  /// Changes with every step of the slider, so only what shows it is built again.
  final _targetMb = ValueNotifier(2.0);
  bool _makeSearchable = true;
  bool _showPageNumbers = false;
  bool _enableWatermark = false;
  String _watermarkText = 'SALINAN';

  final _estimate = ValueNotifier<PdfSizeEstimate?>(null);
  int _estimateRun = 0;
  Timer? _estimateDebounce;
  bool _isSuggestingName = false;
  bool _isExporting = false;

  bool _allPages = true;
  late final _firstPage = TextEditingController(text: '1');
  late final _lastPage = TextEditingController(text: '${widget.pages.length}');

  /// First and last page to export, counted from 1. An empty or impossible number means the end.
  (int, int) get _range {
    final count = widget.pages.length;
    if (_allPages) return (1, count);
    final from = (int.tryParse(_firstPage.text) ?? 1).clamp(1, count);
    final to = (int.tryParse(_lastPage.text) ?? count).clamp(1, count);
    return from <= to ? (from, to) : (to, from);
  }

  List<ScanPage> get _pages => widget.pages.sublist(_range.$1 - 1, _range.$2);

  @override
  void initState() {
    super.initState();
    _pdfService = widget.pdfService ?? PdfService();
    _imagingService = widget.imagingService ?? RustImagingService();
    _nativeChannel = widget.nativeChannel ?? NativeScannerChannel();
    _fileService = widget.fileService ?? FileService();
    _ocrService = widget.ocrService ?? OcrService();

    _fileNameController = TextEditingController(
      text: FileService.sanitizeFileName(widget.initialTitle),
    );

    final settings = SettingsService.notifier.value;
    _targetMb.value = settings.defaultTargetMb.clamp(0.5, 8.0);
    _makeSearchable = settings.autoOcrOnExport;
    _showPageNumbers = settings.showPageNumbers;
    if (widget.initialWatermarkText != null &&
        widget.initialWatermarkText!.trim().isNotEmpty) {
      _enableWatermark = true;
      _watermarkText = widget.initialWatermarkText!.trim();
    } else if (settings.watermarkText != null &&
        settings.watermarkText!.trim().isNotEmpty) {
      _enableWatermark = true;
      _watermarkText = settings.watermarkText!.trim();
    }

    _scheduleEstimate(immediate: true);
  }

  @override
  void dispose() {
    _estimateDebounce?.cancel();
    _fileNameController.dispose();
    _firstPage.dispose();
    _lastPage.dispose();
    _targetMb.dispose();
    _estimate.dispose();
    super.dispose();
  }

  void _scheduleEstimate({bool immediate = false}) {
    _estimateDebounce?.cancel();
    if (immediate) {
      _runEstimate();
    } else {
      _estimateDebounce = Timer(const Duration(milliseconds: 80), _runEstimate);
    }
  }

  Future<void> _runEstimate() async {
    final run = ++_estimateRun;
    try {
      final recipes = _pages.map((p) => p.recipe).toList();
      final est = await _pdfService.estimatePdfSize(
        recipes: recipes,
        targetSizeMb: _targetMb.value,
        makeSearchable: _format == ExportFormat.pdf && _makeSearchable,
      );
      if (mounted && run == _estimateRun) _estimate.value = est;
    } catch (_) {}
  }

  Future<void> _handleSmartFilenameSuggestion() async {
    if (_isSuggestingName || widget.pages.isEmpty) return;
    setState(() => _isSuggestingName = true);
    try {
      final firstPage = widget.pages.first;
      OcrResult? ocr = firstPage.cachedOcr;
      if (ocr == null) {
        try {
          ocr = await _ocrService.recognizeRecipe(firstPage.recipe);
          firstPage.cachedOcr = ocr;
        } catch (_) {}
      }

      final now = DateTime.now();
      final shortDate = DateFormat('ddMMM').format(now);
      String candidate = '';

      if (ocr != null && ocr.lines.isNotEmpty) {
        for (final line in ocr.lines) {
          final cleaned = line.text
              .trim()
              .replaceAll(RegExp(r'[^a-zA-Z0-9\s_-]'), '')
              .trim();
          if (cleaned.length >= 4) {
            final words = cleaned.split(RegExp(r'\s+')).take(4).join('_');
            candidate = '${words}_$shortDate';
            break;
          }
        }
      }

      if (candidate.isEmpty) {
        candidate = 'DocScanner_${DateFormat('ddMMM_HHmm').format(now)}';
      }

      if (!mounted) return;
      setState(() {
        _fileNameController.text = FileService.sanitizeFileName(candidate);
      });
    } finally {
      if (mounted) setState(() => _isSuggestingName = false);
    }
  }

  Future<void> _promptEditWatermark() async {
    final pal = AppPalette.of(context);
    final ctrl = TextEditingController(text: _watermarkText);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.sheet,
        title: Text(
          'Teks Watermark',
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
          decoration: const InputDecoration(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: pal.accent),
            child: const Text('Terapkan'),
          ),
        ],
      ),
    );

    if (updated != null && mounted) {
      setState(() {
        if (updated.isEmpty) {
          _enableWatermark = false;
        } else {
          _watermarkText = updated;
          _enableWatermark = true;
        }
      });
    }
  }

  Future<void> _executeExport({required bool shareOnly}) async {
    if (_isExporting || widget.pages.isEmpty) return;
    setState(() => _isExporting = true);

    final (from, to) = _range;
    final pages = _pages;
    final isPart = pages.length < widget.pages.length;
    final typedName = _fileNameController.text.trim().isEmpty
        ? widget.initialTitle
        : _fileNameController.text.trim();
    // A part must not take the place of the whole document.
    final baseName = FileService.sanitizeFileName(
      !isPart
          ? typedName
          : from == to
          ? '${typedName}_hal_$from'
          : '${typedName}_hal_$from-$to',
    );

    final documentId = widget.persistedDocument?.id;
    try {
      if (_format == ExportFormat.pdf) {
        // Its own earlier PDF is replaced, one of another document never is.
        final outputPath = documentId == null
            ? null
            : (await _exports.pathsFor(
                await _fileService.getExportedPdfsDirectory(),
                baseName,
                ['.pdf'],
                documentId: documentId,
              )).single;
        final built = await _pdfService.buildPdfFromPages(
          pages: pages,
          title: baseName,
          targetSizeMb: _targetMb.value,
          showPageNumbers: _showPageNumbers,
          watermarkText: _enableWatermark ? _watermarkText : null,
          makeSearchable: _makeSearchable,
          outputPath: outputPath,
        );

        if (documentId != null) {
          await _exports.claim([built.outputPath], documentId);
          final texts = {
            for (final page in widget.pages) page.id: page.cachedOcr,
          };
          await _fileService.updateDocument(documentId, (saved) {
            if (!isPart) saved.pdfPath = built.outputPath;
            for (final page in saved.pages) {
              page.cachedOcr = texts[page.id] ?? page.cachedOcr;
            }
            saved
              ..syncMetadataFlags()
              ..updatedAt = DateTime.now();
          });
        }

        final size = _fileService.formatBytes(built.finalBytes.toInt());
        final sizeNote =
            CompressionLevel.isOver(_targetMb.value, built.finalBytes.toInt())
            ? 'Ukurannya $size, lebih besar dari pilihanmu, supaya '
                  'tulisannya tetap terbaca.'
            : null;

        if (shareOnly) {
          if (!mounted) return;
          if (sizeNote != null) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(sizeNote)));
          }
          Navigator.pop(context, true);
          await SharePlus.instance.share(
            ShareParams(files: [XFile(built.outputPath)], subject: baseName),
          );
        } else {
          final publicLoc = await _nativeChannel.saveToDownloads(
            sourcePath: built.outputPath,
            fileName: p.basename(built.outputPath),
            mimeType: 'application/pdf',
          );
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                sizeNote == null
                    ? 'PDF disimpan di $publicLoc ($size)'
                    : 'PDF disimpan di $publicLoc. $sizeNote',
                style: const TextStyle(color: Colors.white),
              ),
              backgroundColor: AppColors.sage,
            ),
          );
          Navigator.pop(context, true);
        }
      } else {
        final imgDir = await _fileService.getExportedImagesDirectory();
        final dpi = _estimate.value?.effectiveDpi ?? 180;
        final maxDim = (11.69 * dpi).round().clamp(1100, 3400);
        final quality = CompressionLevel.fromTargetMb(_targetMb.value).quality;
        final exportedFiles = await _exports
            .pathsFor(imgDir, FileService.sanitizeFileName(typedName), [
              for (var i = 0; i < pages.length; i++)
                widget.pages.length > 1 ? '_${from + i}.jpg' : '.jpg',
            ], documentId: documentId);
        for (final (i, page) in pages.indexed) {
          await _imagingService.exportPageImage(
            page.recipe,
            outputPath: exportedFiles[i],
            quality: quality,
            maxDimension: maxDim,
          );
        }
        await _exports.claim(exportedFiles, documentId);

        if (shareOnly) {
          if (!mounted) return;
          Navigator.pop(context, true);
          await SharePlus.instance.share(
            ShareParams(
              files: exportedFiles.map(XFile.new).toList(),
              subject: baseName,
            ),
          );
        } else {
          String lastDest = 'Download/DocScanner/Foto';
          int totalBytes = 0;
          for (final path in exportedFiles) {
            totalBytes += await File(path).length();
            lastDest = await _nativeChannel.saveToGallery(
              sourcePath: path,
              fileName: p.basename(path),
            );
          }
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${exportedFiles.length} foto disimpan di $lastDest (${_fileService.formatBytes(totalBytes)})',
                style: const TextStyle(color: Colors.white),
              ),
              backgroundColor: AppColors.sage,
            ),
          );
          Navigator.pop(context, true);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isExporting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Ekspor gagal: $e',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.crimson,
        ),
      );
    }
  }

  String _estimateText(String unitWord) {
    final target = _targetMb.value;
    final estimate = _estimate.value;
    final megabytes = estimate != null
        ? estimate.estimatedBytes.toDouble() / (1024.0 * 1024.0)
        : target * 0.85;
    final dpi =
        estimate?.effectiveDpi ??
        (((72.0 + ((target - 0.5) / 7.5) * 228.0) / 10.0).round() * 10);
    return '~ ${megabytes.toStringAsFixed(2)} MB · ${_pages.length} $unitWord · $dpi dpi';
  }

  Widget _buildPageChoice(AppPalette pal) {
    Widget choice(String label, bool all) {
      final isActive = _allPages == all;
      return Expanded(
        child: Material(
          color: isActive ? pal.ink : pal.tray,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              setState(() => _allPages = all);
              _scheduleEstimate();
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: AppTheme.jakarta(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: isActive ? pal.canvas : pal.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget number(String label, TextEditingController text) => Expanded(
      child: TextField(
        controller: text,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onTap: () => text.selection = TextSelection(
          baseOffset: 0,
          extentOffset: text.text.length,
        ),
        onChanged: (_) {
          setState(() {});
          _scheduleEstimate();
        },
        decoration: InputDecoration(labelText: label),
      ),
    );

    return Column(
      children: [
        Row(
          children: [
            choice('Semua halaman', true),
            const SizedBox(width: 6),
            choice('Pilih halaman', false),
          ],
        ),
        if (!_allPages) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              number('Dari', _firstPage),
              const SizedBox(width: 10),
              number('Sampai', _lastPage),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final pageCount = _pages.length;
    final isPdf = _format == ExportFormat.pdf;
    final unitWord = isPdf ? 'halaman' : 'gambar';
    final destHint = isPdf
        ? 'Download/DocScanner/PDF'
        : 'Download/DocScanner/Foto';

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: pal.sheet,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          border: Border(top: BorderSide(color: pal.border)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: pal.handle,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Header
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Ekspor Dokumen',
                            style: AppTheme.jakarta(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: pal.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            pageCount < widget.pages.length
                                ? '$pageCount dari ${widget.pages.length} halaman · Tujuan: $destHint'
                                : '$pageCount halaman · Tujuan: $destHint',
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
                    IconButton(
                      onPressed: () => Navigator.pop(context, false),
                      tooltip: 'Tutup',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      style: IconButton.styleFrom(backgroundColor: pal.track),
                      icon: Icon(LucideIcons.x, size: 18, color: pal.ink),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Nama File Field
                Container(
                  height: 52,
                  padding: const EdgeInsets.only(left: 14, right: 8),
                  decoration: BoxDecoration(
                    color: pal.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: pal.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          label: 'Nama dokumen',
                          child: TextField(
                            controller: _fileNameController,
                            style: AppTheme.jakarta(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ),
                      Text(
                        isPdf ? '.pdf' : '.jpg',
                        style: AppTheme.jakarta(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: pal.mute,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: pal.track,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: _isSuggestingName
                              ? null
                              : _handleSmartFilenameSuggestion,
                          child: Container(
                            constraints: const BoxConstraints(
                              minHeight: 38,
                              minWidth: 72,
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_isSuggestingName)
                                  SizedBox(
                                    width: 13,
                                    height: 13,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: pal.amber,
                                    ),
                                  )
                                else
                                  Text(
                                    'Saran',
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
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Format Segmented Control
                Container(
                  height: 48,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: pal.track,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    children: [
                      _buildFormatOption(
                        pal: pal,
                        format: ExportFormat.pdf,
                        label: 'PDF Dokumen',
                      ),
                      _buildFormatOption(
                        pal: pal,
                        format: ExportFormat.jpg,
                        label: 'Gambar JPG',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                if (widget.pages.length > 1) ...[
                  _buildPageChoice(pal),
                  const SizedBox(height: 14),
                ],

                // Target Ukuran Card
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
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Text(
                              'Target ukuran',
                              style: AppTheme.jakarta(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: pal.ink,
                              ),
                            ),
                            ValueListenableBuilder(
                              valueListenable: _targetMb,
                              builder: (_, target, _) => Text(
                                'Maks ${target.toStringAsFixed(1)} MB',
                                style: AppTheme.jakarta(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: pal.ink,
                                  tabular: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      ValueListenableBuilder(
                        valueListenable: _targetMb,
                        builder: (_, target, _) => Row(
                          children: CompressionLevel.values.map((preset) {
                            final active =
                                (target - preset.targetMb).abs() < 0.12;
                            return Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () {
                                    _targetMb.value = preset.targetMb;
                                    _scheduleEstimate(immediate: true);
                                  },
                                  child: Container(
                                    height: 40,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: active ? pal.ink : pal.tray,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          preset.badgeLabel.split(' (').first,
                                          maxLines: 1,
                                          style: AppTheme.jakarta(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: active
                                                ? pal.canvas
                                                : pal.ink,
                                            tabular: true,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: pal.ink,
                          thumbColor: pal.ink,
                          inactiveTrackColor: pal.track,
                        ),
                        child: ValueListenableBuilder(
                          valueListenable: _targetMb,
                          // No steps: with them the thumb trails behind the finger.
                          builder: (_, target, _) => Slider(
                            value: target,
                            min: 0.5,
                            max: 8.0,
                            onChanged: (value) {
                              _targetMb.value = value;
                              _scheduleEstimate();
                            },
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            'Perkiraan hasil',
                            style: AppTheme.jakarta(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: pal.mute,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ListenableBuilder(
                              listenable: Listenable.merge([
                                _targetMb,
                                _estimate,
                              ]),
                              builder: (_, _) => Text(
                                _estimateText(unitWord),
                                textAlign: TextAlign.end,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.jakarta(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: pal.body,
                                  tabular: true,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Option Switches Card
                Material(
                  color: pal.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(color: pal.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      Opacity(
                        opacity: isPdf ? 1.0 : 0.55,
                        child: SwitchListTile(
                          title: Text(
                            'PDF Dapat Dicari (Tanam OCR)',
                            style: AppTheme.jakarta(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                            ),
                          ),
                          value: isPdf && _makeSearchable,
                          activeThumbColor: Colors.white,
                          activeTrackColor: pal.sage,
                          onChanged: isPdf
                              ? (v) {
                                  setState(() => _makeSearchable = v);
                                  _scheduleEstimate(immediate: true);
                                }
                              : null,
                        ),
                      ),
                      Divider(height: 1, color: pal.border),
                      Opacity(
                        opacity: isPdf ? 1.0 : 0.55,
                        child: SwitchListTile(
                          title: Text(
                            'Nomor Halaman',
                            style: AppTheme.jakarta(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                            ),
                          ),
                          value: isPdf && _showPageNumbers,
                          activeThumbColor: Colors.white,
                          activeTrackColor: pal.sage,
                          onChanged: isPdf
                              ? (v) => setState(() => _showPageNumbers = v)
                              : null,
                        ),
                      ),
                      Divider(height: 1, color: pal.border),
                      Opacity(
                        opacity: isPdf ? 1.0 : 0.55,
                        child: ListTile(
                          onTap: isPdf ? _promptEditWatermark : null,
                          title: Text(
                            'Watermark',
                            style: AppTheme.jakarta(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                            ),
                          ),
                          subtitle: Text(
                            _enableWatermark
                                ? 'Teks: "$_watermarkText" (ketuk untuk ubah)'
                                : 'Ketuk untuk atur teks watermark',
                            style: AppTheme.jakarta(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: pal.body,
                            ),
                          ),
                          trailing: Switch(
                            value: isPdf && _enableWatermark,
                            activeThumbColor: Colors.white,
                            activeTrackColor: pal.sage,
                            onChanged: isPdf
                                ? (v) => setState(() => _enableWatermark = v)
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Bottom Action Buttons (h=54)
                SizedBox(
                  height: 54,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 124,
                        height: 54,
                        child: FilledButton(
                          onPressed: _isExporting
                              ? null
                              : () => _executeExport(shareOnly: true),
                          style: FilledButton.styleFrom(
                            backgroundColor: pal.track,
                            foregroundColor: pal.ink,
                          ),
                          child: Text(
                            'Bagikan',
                            style: AppTheme.jakarta(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SizedBox(
                          height: 54,
                          child: FilledButton.icon(
                            onPressed: _isExporting
                                ? null
                                : () => _executeExport(shareOnly: false),
                            style: FilledButton.styleFrom(
                              backgroundColor: pal.accent,
                              foregroundColor: Colors.white,
                            ),
                            icon: _isExporting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: Colors.white,
                                    ),
                                  )
                                : null,
                            label: Text(
                              _isExporting
                                  ? 'Memproses...'
                                  : 'Simpan ke Perangkat',
                              style: AppTheme.jakarta(
                                fontSize: 15,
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFormatOption({
    required AppPalette pal,
    required ExportFormat format,
    required String label,
  }) {
    final active = _format == format;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _format = format);
          _scheduleEstimate(immediate: true);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? pal.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: AppTheme.jakarta(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: active ? pal.ink : pal.body,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
