import 'package:flutter/material.dart';

/// Asks before scanned pages are thrown away; true when the user agrees.
Future<bool> confirmDiscardPages(
  BuildContext context, {
  required int count,
  required String stayLabel,
}) async {
  final discard = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Buang hasil pindaian?'),
      content: Text('$count halaman belum disimpan.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Buang'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: Text(stayLabel),
        ),
      ],
    ),
  );
  return discard ?? false;
}
