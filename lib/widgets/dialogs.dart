import 'package:flutter/material.dart';

import '../config/app_theme.dart';

/// Asks whether to go on with [action]. False when cancelled.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  Color color = AppColors.crimson,
  double messageSize = 14,
  bool isTitleTabular = false,
}) async {
  final pal = AppPalette.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
      title: Text(title, style: _titleStyle(pal, isTabular: isTitleTabular)),
      content: Text(
        message,
        style: AppTheme.jakarta(fontSize: messageSize, color: pal.body),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          style: FilledButton.styleFrom(backgroundColor: color),
          child: Text(action),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Asks for the name of a document. Null when cancelled or left empty.
Future<String?> askDocumentName(
  BuildContext context, {
  required String title,
  required String initial,
  required String action,
  InputDecoration decoration = const InputDecoration(),
  double titleSize = 17,
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) =>
        _DocumentNameDialog(title, titleSize, initial, action, decoration),
  );
  return name == null || name.isEmpty ? null : name;
}

class _DocumentNameDialog extends StatefulWidget {
  final String title;
  final double titleSize;
  final String initial;
  final String action;
  final InputDecoration decoration;

  const _DocumentNameDialog(
    this.title,
    this.titleSize,
    this.initial,
    this.action,
    this.decoration,
  );

  @override
  State<_DocumentNameDialog> createState() => _DocumentNameDialogState();
}

class _DocumentNameDialogState extends State<_DocumentNameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return AlertDialog(
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
      title: Text(
        widget.title,
        style: _titleStyle(pal, size: widget.titleSize),
      ),
      content: TextField(
        controller: _name,
        autofocus: true,
        style: AppTheme.jakarta(fontWeight: FontWeight.w600, color: pal.ink),
        decoration: widget.decoration,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _name.text.trim()),
          child: Text(widget.action),
        ),
      ],
    );
  }
}

TextStyle _titleStyle(
  AppPalette pal, {
  double size = 17,
  bool isTabular = false,
}) => AppTheme.jakarta(
  fontSize: size,
  fontWeight: FontWeight.w800,
  color: pal.ink,
  tabular: isTabular,
);
