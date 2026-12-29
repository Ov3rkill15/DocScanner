import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/scan_document.dart';

/// What to do with pages that are not in the library yet.
enum SaveChoice { save, saveAndExport, addToDocument }

/// What else can be done with the open document.
enum EditorAction { export, rename, separatePage, moveToDocument }

/// Asks for the name of a new document and what to do with it. Null when cancelled.
Future<({String name, SaveChoice choice})?> askHowToSave(
  BuildContext context, {
  required String name,
  required int pageCount,
  required bool canAddToDocument,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  backgroundColor: AppPalette.of(context).sheet,
  builder: (_) => _SaveSheet(name, pageCount, canAddToDocument),
);

class _SaveSheet extends StatefulWidget {
  final String name;
  final int pageCount;
  final bool canAddToDocument;

  const _SaveSheet(this.name, this.pageCount, this.canAddToDocument);

  @override
  State<_SaveSheet> createState() => _SaveSheetState();
}

class _SaveSheetState extends State<_SaveSheet> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _choose(SaveChoice choice) =>
      Navigator.pop(context, (name: _name.text.trim(), choice: choice));

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return _SheetBody(
      title: 'Simpan dokumen',
      subtitle: '${widget.pageCount} halaman',
      children: [
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          style: AppTheme.jakarta(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: pal.ink,
          ),
          decoration: const InputDecoration(labelText: 'Nama dokumen'),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: () => _choose(SaveChoice.save),
          style: FilledButton.styleFrom(
            backgroundColor: pal.accent,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(50),
          ),
          child: const Text('Simpan ke pustaka'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => _choose(SaveChoice.saveAndExport),
          style: TextButton.styleFrom(
            backgroundColor: pal.track,
            shape: const StadiumBorder(),
            minimumSize: const Size.fromHeight(50),
          ),
          child: const Text('Simpan lalu ekspor'),
        ),
        if (widget.canAddToDocument) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _choose(SaveChoice.addToDocument),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: const Text(
              'Tambahkan ke dokumen yang sudah ada',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    );
  }
}

/// Everything about the document that is not editing a page. Null when cancelled.
Future<EditorAction?> showEditorActions(
  BuildContext context, {
  required String name,
  required int page,
  required bool hasMorePages,
  required bool hasOtherDocuments,
}) {
  final pal = AppPalette.of(context);
  Widget action(
    BuildContext sheet,
    EditorAction action,
    IconData icon,
    String title,
    String subtitle,
  ) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, size: 20, color: pal.ink),
    title: Text(
      title,
      style: AppTheme.jakarta(
        fontSize: 14.5,
        fontWeight: FontWeight.w700,
        color: pal.ink,
      ),
    ),
    subtitle: Text(
      subtitle,
      style: AppTheme.jakarta(fontSize: 12, color: pal.body),
    ),
    onTap: () => Navigator.pop(sheet, action),
  );

  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: pal.sheet,
    builder: (sheet) => _SheetBody(
      title: name,
      children: [
        action(
          sheet,
          EditorAction.export,
          LucideIcons.download,
          'Ekspor',
          'Jadikan PDF atau foto JPG',
        ),
        action(
          sheet,
          EditorAction.rename,
          LucideIcons.pencil,
          'Ganti nama',
          'Berlaku setelah disimpan',
        ),
        if (hasMorePages)
          action(
            sheet,
            EditorAction.separatePage,
            LucideIcons.folderOutput,
            'Pisahkan halaman $page',
            'Halaman ini jadi dokumen sendiri',
          ),
        if (hasOtherDocuments)
          action(
            sheet,
            EditorAction.moveToDocument,
            LucideIcons.folderInput,
            'Pindahkan ke dokumen lain',
            'Masuk sebagai halaman terakhir di sana',
          ),
      ],
    ),
  );
}

/// Asks which document gets the pages, and whether only the current one goes. Null when cancelled.
Future<({ScanDocument target, bool onlyThisPage})?> pickTargetDocument(
  BuildContext context,
  List<ScanDocument> documents, {
  required int page,
  required int pageCount,
}) {
  final pal = AppPalette.of(context);
  var onlyThisPage = false;
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: pal.sheet,
    builder: (sheet) => StatefulBuilder(
      builder: (_, setSheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.75,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                child: Text('Pilih dokumen tujuan', style: _titleStyle(pal)),
              ),
              if (pageCount > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final (label, isOnly) in [
                        ('Semua halaman ($pageCount)', false),
                        ('Halaman $page saja', true),
                      ])
                        ChoiceChip(
                          label: Text(
                            label,
                            style: AppTheme.jakarta(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: isOnly == onlyThisPage
                                  ? pal.canvas
                                  : pal.ink,
                            ),
                          ),
                          showCheckmark: false,
                          selected: isOnly == onlyThisPage,
                          selectedColor: pal.ink,
                          onSelected: (_) =>
                              setSheet(() => onlyThisPage = isOnly),
                        ),
                    ],
                  ),
                ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: documents.length,
                  itemBuilder: (_, i) {
                    final document = documents[i];
                    final picture = document.isLocked
                        ? null
                        : document.displayThumbnail;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                      ),
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 36,
                          height: 46,
                          child: picture == null
                              ? ColoredBox(color: pal.track)
                              : Image.file(
                                  File(picture),
                                  fit: BoxFit.cover,
                                  cacheWidth: 120,
                                ),
                        ),
                      ),
                      title: Text(
                        document.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.jakarta(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: pal.ink,
                        ),
                      ),
                      subtitle: Text(
                        '${document.pageCount} halaman',
                        style: AppTheme.jakarta(fontSize: 12, color: pal.body),
                      ),
                      onTap: () => Navigator.pop(sheet, (
                        target: document,
                        onlyThisPage: onlyThisPage,
                      )),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

TextStyle _titleStyle(AppPalette pal) =>
    AppTheme.jakarta(fontSize: 18, fontWeight: FontWeight.w800, color: pal.ink);

class _SheetBody extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;

  const _SheetBody({
    required this.title,
    this.subtitle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          24,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _titleStyle(pal),
            ),
            if (subtitle case final subtitle?)
              Text(
                subtitle,
                style: AppTheme.jakarta(fontSize: 12.5, color: pal.body),
              ),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }
}
