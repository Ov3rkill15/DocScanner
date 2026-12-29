import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../config/app_theme.dart';
import '../services/exported_files.dart';
import '../services/file_service.dart';

/// Asks for a new name for [file] and returns its new path, or null when nothing changes. A name
/// that another file has is refused in the dialog.
Future<String?> askNewFilePath(
  BuildContext context,
  File file, {
  required String title,
}) => showDialog<String>(
  context: context,
  builder: (_) => _RenameFileDialog(file: file, title: title),
);

class _RenameFileDialog extends StatefulWidget {
  final File file;
  final String title;

  const _RenameFileDialog({required this.file, required this.title});

  @override
  State<_RenameFileDialog> createState() => _RenameFileDialogState();
}

class _RenameFileDialogState extends State<_RenameFileDialog> {
  late final _name = TextEditingController(
    text: p.basenameWithoutExtension(widget.file.path),
  );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final file = widget.file;
    final typed = _name.text.trim();
    if (typed.isEmpty || typed == p.basenameWithoutExtension(file.path)) {
      return Navigator.pop(context);
    }
    final fileName =
        '${FileService.sanitizeFileName(typed)}${p.extension(file.path)}';
    final path = p.join(p.dirname(file.path), fileName);
    if (path == file.path) return Navigator.pop(context);
    final taken = ExportedFiles.findTaken(file.parent, fileName);
    if (taken != null && taken.path != file.path) {
      setState(() => _error = 'Nama ini sudah dipakai. Pilih nama lain.');
      return;
    }
    Navigator.pop(context, path);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
    title: Text(widget.title),
    content: TextField(
      controller: _name,
      autofocus: true,
      decoration: InputDecoration(
        hintText: 'Nama baru',
        errorText: _error,
        errorMaxLines: 2,
      ),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Batal'),
      ),
      ElevatedButton(onPressed: _submit, child: const Text('Simpan')),
    ],
  );
}
