import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../config/app_theme.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/signature_export_service.dart';

/// Shows share / save / delete actions for a saved signature.
/// Resolves to true when the signature was deleted.
Future<bool> showSignatureActionsSheet(
  BuildContext context, {
  required File file,
  required FileService fileService,
  SignatureExportService? exportService,
  bool usedOnCurrentPage = false,
}) async {
  final deleted = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppPalette.of(context).sheet,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
    builder: (_) => _SignatureActionsSheet(
      file: file,
      fileService: fileService,
      exportService: exportService ?? SignatureExportService(),
      usedOnCurrentPage: usedOnCurrentPage,
    ),
  );
  return deleted ?? false;
}

class _SignatureActionsSheet extends StatefulWidget {
  final File file;
  final FileService fileService;
  final SignatureExportService exportService;
  final bool usedOnCurrentPage;

  const _SignatureActionsSheet({
    required this.file,
    required this.fileService,
    required this.exportService,
    required this.usedOnCurrentPage,
  });

  @override
  State<_SignatureActionsSheet> createState() => _SignatureActionsSheetState();
}

class _SignatureActionsSheetState extends State<_SignatureActionsSheet> {
  SignatureBackground _background = SignatureBackground.transparent;
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  void _showMessage(String text, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _messageIsError = isError;
    });
  }

  Future<void> _run(String failure, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on PlatformException catch (e) {
      if (e.code != 'SAF_CANCELLED') {
        _showMessage('$failure: ${e.message}', isError: true);
      }
    } catch (e) {
      _showMessage('$failure: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() => _run('Gagal membagikan', () async {
        final png = await widget.exportService.exportPng(
          widget.file,
          background: _background,
        );
        await SharePlus.instance.share(
          ShareParams(files: [XFile(png.path, mimeType: 'image/png')]),
        );
      });

  Future<void> _saveToDevice() => _run('Gagal menyimpan', () async {
        final png = await widget.exportService.exportPng(
          widget.file,
          background: _background,
        );
        final dest = await NativeScannerChannel().saveToGallery(
          sourcePath: png.path,
          fileName: p.basename(png.path),
        );
        _showMessage('Disimpan ke $dest');
      });

  Future<void> _delete() => _run('Gagal menghapus', () async {
        // Pages reference the PNG by path, so removing it would break them.
        if (widget.usedOnCurrentPage ||
            await widget.fileService.isSignatureInUse(widget.file.path)) {
          _showMessage(
            'Tanda tangan ini masih dipakai di dokumen, jadi belum bisa dihapus.',
            isError: true,
          );
          return;
        }
        if (!mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
            title: const Text('Hapus Tanda Tangan?'),
            content: const Text('Tanda tangan ini akan dihapus dari aplikasi.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.error,
                ),
                child: const Text('Hapus'),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        if (!await widget.fileService.deleteFile(widget.file.path)) {
          _showMessage('Gagal menghapus tanda tangan', isError: true);
          return;
        }
        if (mounted) Navigator.pop(context, true);
      });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  child: Text(
                    'Tanda Tangan Tersimpan',
                    style: AppTheme.jakarta(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: pal.ink,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Hapus tanda tangan',
                  onPressed: _busy ? null : _delete,
                  icon: Icon(LucideIcons.trash2, size: 19, color: pal.danger),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 150,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: pal.border),
              ),
              child: Image.file(widget.file, fit: BoxFit.contain),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _backgroundChip(
                  pal,
                  SignatureBackground.transparent,
                  'Transparan',
                ),
                const SizedBox(width: 10),
                _backgroundChip(pal, SignatureBackground.white, 'Latar putih'),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _background == SignatureBackground.transparent
                  ? 'Cocok untuk ditempel di dokumen atau desain.'
                  : 'Cocok untuk dikirim sebagai foto di aplikasi chat.',
              style: AppTheme.jakarta(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: pal.body,
              ),
            ),
            if (_message != null) ...[
              const SizedBox(height: 10),
              Text(
                _message!,
                style: AppTheme.jakarta(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: _messageIsError ? pal.danger : pal.sage,
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: _busy ? null : _share,
                style: FilledButton.styleFrom(
                  backgroundColor: pal.accent,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(LucideIcons.share2, size: 18),
                label: const Text('Bagikan PNG'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 52,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _saveToDevice,
                style: OutlinedButton.styleFrom(
                  foregroundColor: pal.ink,
                  backgroundColor: pal.surface,
                  side: BorderSide(color: pal.border, width: 1.5),
                ),
                icon: Icon(LucideIcons.download, size: 18, color: pal.ink),
                label: const Text('Simpan ke Perangkat'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _backgroundChip(
    AppPalette pal,
    SignatureBackground value,
    String label,
  ) {
    final selected = _background == value;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? pal.sage.withValues(alpha: 0.14) : pal.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: selected ? pal.sage : pal.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: _busy ? null : () => setState(() => _background = value),
            child: SizedBox(
              height: 48,
              child: Center(
                child: Text(
                  label,
                  style: AppTheme.jakarta(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
