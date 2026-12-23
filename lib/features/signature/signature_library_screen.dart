import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../services/file_service.dart';
import '../../services/signature_export_service.dart';
import 'signature_actions_sheet.dart';
import 'signature_screen.dart';

/// Grid of every signature saved in the app. Tapping one opens share / save / delete.
class SignatureLibraryScreen extends StatefulWidget {
  final FileService? fileService;
  final SignatureExportService? exportService;

  const SignatureLibraryScreen({
    super.key,
    this.fileService,
    this.exportService,
  });

  @override
  State<SignatureLibraryScreen> createState() => _SignatureLibraryScreenState();
}

class _SignatureLibraryScreenState extends State<SignatureLibraryScreen> {
  late final FileService _fileService = widget.fileService ?? FileService();
  List<File>? _signatures;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final files = await _fileService.listSignatures();
    if (mounted) setState(() => _signatures = files);
  }

  Future<void> _create() async {
    final path = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => SignatureScreen(fileService: _fileService),
      ),
    );
    if (path != null) await _load();
  }

  Future<void> _openActions(File file) async {
    final deleted = await showSignatureActionsSheet(
      context,
      file: file,
      fileService: _fileService,
      exportService: widget.exportService,
    );
    if (deleted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final signatures = _signatures;

    return Scaffold(
      backgroundColor: pal.canvas,
      appBar: AppBar(
        backgroundColor: pal.canvas,
        foregroundColor: pal.ink,
        title: Text(
          'Tanda Tangan Tersimpan',
          style: AppTheme.jakarta(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: pal.ink,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: signatures == null
                  ? const Center(child: CircularProgressIndicator())
                  : signatures.isEmpty
                      ? _buildEmpty(pal)
                      : _buildGrid(pal, signatures),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: _create,
                  style: FilledButton.styleFrom(
                    backgroundColor: pal.accent,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(LucideIcons.plus, size: 18),
                  label: const Text('Buat Tanda Tangan Baru'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty(AppPalette pal) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          'Belum ada tanda tangan. Gambar satu, lalu bagikan kapan saja sebagai PNG.',
          textAlign: TextAlign.center,
          style: AppTheme.jakarta(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: pal.body,
          ),
        ),
      ),
    );
  }

  Widget _buildGrid(AppPalette pal, List<File> signatures) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 240,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1.5,
      ),
      itemCount: signatures.length,
      itemBuilder: (_, index) {
        final file = signatures[index];
        return Semantics(
          key: ValueKey(file.path),
          button: true,
          label: 'Tanda tangan ${index + 1}, buka pilihan bagikan',
          child: Material(
            color: Colors.white,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: pal.border),
            ),
            child: InkWell(
              onTap: () => _openActions(file),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Image.file(file, fit: BoxFit.contain, cacheWidth: 480),
              ),
            ),
          ),
        );
      },
    );
  }
}
