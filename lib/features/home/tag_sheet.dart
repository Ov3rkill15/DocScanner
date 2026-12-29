import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/scan_document.dart';
import '../../services/file_service.dart';
import '../../widgets/sheet_parts.dart';

/// Lets the user change the category and the tags of [document]. Every change is saved at once, and
/// [onSaved] is called after it. [tagsInUse] are offered next to the usual ones.
Future<void> showTagSheet(
  BuildContext context,
  FileService files,
  ScanDocument document, {
  required List<String> tagsInUse,
  required VoidCallback onSaved,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (_) => _TagSheet(files, document, tagsInUse, onSaved),
);

class _TagSheet extends StatefulWidget {
  final FileService files;
  final ScanDocument document;
  final List<String> tagsInUse;
  final VoidCallback onSaved;

  const _TagSheet(this.files, this.document, this.tagsInUse, this.onSaved);

  @override
  State<_TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends State<_TagSheet> {
  static const _categories = [
    DocumentCategories.document,
    DocumentCategories.pdf,
    DocumentCategories.idCard,
    DocumentCategories.receipt,
  ];
  static const _usualTags = [
    'Penting',
    'Kuliah',
    'Kerja',
    'Identitas',
    'Pajak',
    'Keuangan',
    'Kontrak',
    'Nota',
    'Arsip',
  ];

  final _newTag = TextEditingController();
  late final _suggestions = [
    ..._usualTags,
    for (final tag in widget.tagsInUse)
      if (!_isAmong(_usualTags, tag)) tag,
  ];

  static bool _isAmong(List<String> tags, String tag) =>
      tags.any((other) => other.toLowerCase() == tag.toLowerCase());

  @override
  void dispose() {
    _newTag.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final document = widget.document;
    final category = document.category;
    final tags = List.of(document.tags);
    await widget.files.updateDocument(document.id, (saved) {
      saved
        ..category = category
        ..updatedAt = DateTime.now();
      saved.tags
        ..clear()
        ..addAll(tags);
    });
    widget.onSaved();
  }

  void _addTag() {
    final tag = _newTag.text.trim();
    if (tag.isEmpty) return;
    setState(() {
      widget.document.addTag(tag);
      if (!_isAmong(_suggestions, tag)) _suggestions.insert(0, tag);
      _newTag.clear();
    });
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final document = widget.document;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        decoration: BoxDecoration(
          color: pal.sheet,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(top: BorderSide(color: pal.border)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Center(child: SheetHandle()),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Kategori & Tag Dinamis',
                        style: AppTheme.jakarta(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: pal.ink,
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      style: FilledButton.styleFrom(
                        backgroundColor: pal.accent,
                        minimumSize: const Size(76, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      child: const Text('Selesai'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Kategori',
                  style: AppTheme.jakarta(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: pal.body,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final cat in _categories)
                      ChoiceChip(
                        label: Text(
                          cat,
                          style: AppTheme.jakarta(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: document.category == cat
                                ? pal.canvas
                                : pal.ink,
                          ),
                        ),
                        selected: document.category == cat,
                        selectedColor: pal.ink,
                        onSelected: (_) {
                          setState(() => document.category = cat);
                          _save();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Tag Aktif (ketuk x untuk langsung hapus)',
                  style: AppTheme.jakarta(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: pal.body,
                  ),
                ),
                const SizedBox(height: 8),
                if (document.tags.isEmpty)
                  Text(
                    'Belum ada tag. Tambah tag baru atau pilih saran cepat di bawah.',
                    style: AppTheme.jakarta(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: pal.mute,
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in document.tags)
                        InputChip(
                          label: Text(
                            tag,
                            style: AppTheme.jakarta(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                            ),
                          ),
                          deleteIcon: Icon(
                            LucideIcons.x,
                            size: 14,
                            color: pal.body,
                          ),
                          deleteButtonTooltipMessage: 'Hapus tag $tag',
                          onDeleted: () {
                            setState(() => document.removeTag(tag));
                            _save();
                          },
                        ),
                    ],
                  ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _newTag,
                        style: AppTheme.jakarta(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: pal.ink,
                        ),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _addTag(),
                        decoration: const InputDecoration(
                          labelText: 'Tambah Tag Baru',
                          hintText: 'Contoh: Pajak 2026, Skripsi',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 50,
                      child: FilledButton(
                        onPressed: _addTag,
                        style: FilledButton.styleFrom(
                          backgroundColor: pal.sage,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                        ),
                        child: const Icon(LucideIcons.plus, size: 19),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Saran Tag Cepat (ketuk untuk aktif/nonaktif)',
                  style: AppTheme.jakarta(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: pal.body,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in _suggestions)
                      FilterChip(
                        label: Text(
                          preset,
                          style: AppTheme.jakarta(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: document.hasTag(preset)
                                ? pal.canvas
                                : pal.ink,
                          ),
                        ),
                        selected: document.hasTag(preset),
                        selectedColor: pal.ink,
                        onSelected: (checked) {
                          setState(() {
                            if (checked) {
                              document.addTag(preset);
                            } else {
                              document.removeTag(preset);
                            }
                          });
                          _save();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
