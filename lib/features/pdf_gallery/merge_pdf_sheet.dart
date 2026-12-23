import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

import '../../config/app_theme.dart';
import '../../services/file_service.dart';

/// Lets the user pick two or more PDFs. Returns their paths in merge order, or null.
Future<List<String>?> showMergePdfSheet(
  BuildContext context,
  FileService fileService,
) {
  return showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppPalette.of(context).sheet,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
    builder: (_) => MergePdfSheet(fileService: fileService),
  );
}

/// Opens at once and fills its list afterwards, so the tap never seems ignored.
class MergePdfSheet extends StatefulWidget {
  final FileService fileService;

  const MergePdfSheet({super.key, required this.fileService});

  @override
  State<MergePdfSheet> createState() => _MergePdfSheetState();
}

class _MergePdfSheetState extends State<MergePdfSheet> {
  /// Null while the list is still being read.
  List<File>? _files;
  final List<String> _selected = [];
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    widget.fileService.listSavedPdfs().then((files) {
      if (mounted) setState(() => _files = files);
    });
  }

  Future<void> _import() async {
    setState(() => _importing = true);
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        allowMultiple: true,
      );
      for (final file in picked?.files ?? const <PlatformFile>[]) {
        if (file.path == null) continue;
        final imported = await widget.fileService.importExternalPdf(file.path!);
        if (!mounted) return;
        setState(() {
          _files = [
            imported,
            ...?_files?.where((known) => known.path != imported.path),
          ];
          if (!_selected.contains(imported.path)) _selected.add(imported.path);
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal mengimpor PDF: $e')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _toggle(String path) => setState(() {
        if (!_selected.remove(path)) _selected.add(path);
      });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final files = _files;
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
                        'Gabung PDF',
                        style: AppTheme.jakarta(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: pal.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Pilih minimal 2 file. Urutan pilihan menjadi urutan halaman.',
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
                  onPressed: _importing ? null : _import,
                  style: OutlinedButton.styleFrom(foregroundColor: pal.ink),
                  icon: _importing
                      ? SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: pal.accent,
                          ),
                        )
                      : const Icon(LucideIcons.folderPlus, size: 16),
                  label: const Text('Impor'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (files == null)
              SizedBox(
                height: 96,
                child: Center(
                  child: CircularProgressIndicator(color: pal.accent),
                ),
              )
            else if (files.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: pal.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: pal.border),
                ),
                child: Text(
                  'Belum ada file PDF di aplikasi. Ketuk Impor untuk memilih dari penyimpanan.',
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
                  itemCount: files.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) => _fileRow(files[index].path, pal),
                ),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                onPressed: _selected.length < 2 || _importing
                    ? null
                    : () => Navigator.pop(context, _selected),
                child: Text('Gabungkan (${_selected.length} PDF)'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fileRow(String path, AppPalette pal) {
    final order = _selected.indexOf(path);
    final chosen = order >= 0;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _toggle(path),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: pal.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: chosen ? pal.accent : pal.border,
            width: chosen ? 1.6 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: chosen ? pal.accent : pal.tray,
                shape: BoxShape.circle,
              ),
              child: Text(
                chosen ? '${order + 1}' : '',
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
                p.basename(path),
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
  }
}
