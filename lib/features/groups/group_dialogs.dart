import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/doc_group.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../widgets/unlock_document.dart';

/// Asks for a name. Returns null when cancelled or left empty.
Future<String?> askName(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String action = 'Simpan',
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) =>
        _NameDialog(title: title, initial: initial, hint: hint, action: action),
  );
  return name == null || name.trim().isEmpty ? null : name.trim();
}

class _NameDialog extends StatefulWidget {
  final String title;
  final String initial;
  final String hint;
  final String action;

  const _NameDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.action,
  });

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return AlertDialog(
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
      title: Text(widget.title, style: _titleStyle(pal)),
      content: TextField(
        controller: _text,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        style: AppTheme.jakarta(fontWeight: FontWeight.w600, color: pal.ink),
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (name) => Navigator.pop(context, name),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _text.text),
          child: Text(widget.action),
        ),
      ],
    );
  }
}

/// Asks a yes or no question about something that cannot be undone.
Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final pal = AppPalette.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
      title: Text(title, style: _titleStyle(pal)),
      content: Text(message, style: AppTheme.jakarta(color: pal.body)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          style: FilledButton.styleFrom(backgroundColor: AppColors.crimson),
          child: const Text('Hapus'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Asks what to do with a group and what is in it, and does it. Returns whether it is gone.
Future<bool> deleteGroup(
  BuildContext context,
  FileService files,
  NativeScannerChannel channel,
  GroupTree tree,
  DocGroup group,
) async {
  final documents = tree.countDocuments(group.id);
  final groups = tree.withDescendants(group.id).length - 1;
  if (documents == 0 && groups == 0) {
    final confirmed = await confirmDelete(
      context,
      title: 'Hapus "${group.name}"?',
      message: group.names.isEmpty
          ? 'Grup ini kosong.'
          : 'Daftar ${group.names.length} nama di grup ini ikut terhapus.',
    );
    if (confirmed) await files.dissolveGroup(group.id);
    return confirmed;
  }

  final contents = [
    if (groups > 0) '$groups grup',
    if (documents > 0) '$documents dokumen',
  ].join(' dan ');
  final destination = tree[group.parentId]?.name ?? 'Beranda';
  final pal = AppPalette.of(context);
  final keep = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
      title: Text('Hapus "${group.name}"?', style: _titleStyle(pal)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Di dalamnya ada $contents. Isinya bisa dipindahkan ke '
            '$destination, jadi hanya grupnya yang hilang.',
            style: AppTheme.jakarta(color: pal.body),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Pindahkan isinya'),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            style: TextButton.styleFrom(foregroundColor: pal.danger),
            child: const Text('Hapus beserta isinya'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Batal'),
          ),
        ],
      ),
    ),
  );
  if (keep == null || !context.mounted) return false;
  if (keep) {
    await files.dissolveGroup(group.id);
    return true;
  }
  final isUnlocked = await unlockDocuments(context, channel, [
    for (final id in tree.withDescendants(group.id)) ...tree.documentsIn(id),
  ]);
  if (!isUnlocked || !context.mounted) return false;
  final confirmed = await confirmDelete(
    context,
    title: 'Hapus $contents?',
    message:
        'Semua halaman hasil scan di dalamnya ikut terhapus dan tidak '
        'bisa dikembalikan.',
  );
  if (confirmed) await files.deleteGroupWithContents(group.id);
  return confirmed;
}

/// Lets the user choose a group, a new one included. Returns null when cancelled, and an [id] of
/// null for the home screen. Groups in [except] are left out.
Future<({String? id})?> pickGroup(
  BuildContext context,
  FileService files,
  GroupTree tree, {
  Set<String> except = const {},
}) async {
  final pal = AppPalette.of(context);
  final rows = <(DocGroup, int)>[];
  void add(String? parent, int depth) {
    for (final group in tree.inside(parent)) {
      if (except.contains(group.id)) continue;
      rows.add((group, depth));
      add(group.id, depth + 1);
    }
  }

  add(null, 0);

  ListTile tile(
    BuildContext sheet,
    IconData icon,
    String text,
    VoidCallback onTap, {
    int depth = 0,
  }) => ListTile(
    contentPadding: EdgeInsets.only(left: 20 + depth * 22, right: 20),
    leading: Icon(icon, size: 20, color: pal.ink),
    title: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
    onTap: onTap,
  );

  // Neither a chosen group nor a cancelled sheet: the wish for a new group.
  const wantsNew = (id: '');
  final chosen = await showModalBottomSheet<({String? id})>(
    context: context,
    isScrollControlled: true,
    backgroundColor: pal.sheet,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.7,
    ),
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
            child: Text('Pindahkan ke mana?', style: _titleStyle(pal)),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                tile(
                  sheet,
                  LucideIcons.folderPlus,
                  'Grup baru',
                  () => Navigator.pop(sheet, wantsNew),
                ),
                tile(
                  sheet,
                  LucideIcons.house,
                  'Beranda, tanpa grup',
                  () => Navigator.pop(sheet, (id: null)),
                ),
                for (final (group, depth) in rows)
                  tile(
                    sheet,
                    LucideIcons.folder,
                    group.name,
                    () => Navigator.pop(sheet, (id: group.id)),
                    depth: depth,
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  if (chosen != wantsNew) return chosen;
  if (!context.mounted) return null;
  final name = await askName(
    context,
    title: 'Grup baru',
    hint: 'Misalnya Kelas A',
    action: 'Buat',
  );
  return name == null ? null : (id: (await files.createGroup(name)).id);
}

TextStyle _titleStyle(AppPalette pal) =>
    AppTheme.jakarta(fontSize: 17, fontWeight: FontWeight.w800, color: pal.ink);
