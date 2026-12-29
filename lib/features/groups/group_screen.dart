import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_routes.dart';
import '../../config/app_theme.dart';
import '../../models/doc_group.dart';
import '../../models/scan_document.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../widgets/unlock_document.dart';
import '../camera/scan_pages.dart';
import '../export/export_sheet.dart';
import 'group_dialogs.dart';
import 'group_tile.dart';
import 'names_screen.dart';
import 'people_export_screen.dart';
import 'people_scan.dart';

/// What is in one group: its groups, and the people scanned or still to be scanned in it.
class GroupScreen extends StatefulWidget {
  final String groupId;
  final FileService fileService;
  final NativeScannerChannel scannerChannel;

  const GroupScreen({
    super.key,
    required this.groupId,
    required this.fileService,
    required this.scannerChannel,
  });

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  FileService get _files => widget.fileService;
  String get _id => widget.groupId;

  GroupTree? _tree;

  @override
  void initState() {
    super.initState();
    _change(_files.repairNumbers);
  }

  Future<void> _reload() async {
    final groups = await _files.loadGroups();
    final documents = await _files.loadDocuments();
    if (!mounted) return;
    setState(() => _tree = GroupTree(groups, documents));
  }

  /// Runs something that changes the library, then shows the result.
  Future<void> _change(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      _showError('Perubahan gagal disimpan: $e');
    }
    await _reload();
  }

  Future<void> _openGroup(String id) async {
    await Navigator.push<dynamic>(
      context,
      AppRoutes.page(
        GroupScreen(
          groupId: id,
          fileService: _files,
          scannerChannel: widget.scannerChannel,
        ),
      ),
    );
    await _reload();
  }

  Future<void> _addGroup() async {
    final name = await askName(context, title: 'Grup baru', action: 'Buat');
    if (name != null) {
      await _change(() => _files.createGroup(name, parentId: _id));
    }
  }

  Future<void> _editNames(DocGroup group) async {
    final names = await Navigator.push<dynamic>(
      context,
      AppRoutes.page(NamesScreen(group: group)),
    );
    if (names is List<String>) {
      await _change(() => _files.saveNames(group.id, names));
    }
  }

  Future<void> _exportPeople(DocGroup group) async {
    await Navigator.push<dynamic>(
      context,
      AppRoutes.page(
        PeopleExportScreen(
          groupId: group.id,
          fileService: _files,
          channel: widget.scannerChannel,
          onOpen: _open,
        ),
      ),
    );
    await _reload();
  }

  /// Scans one person after another, beginning with [start] or else with whoever is next.
  Future<void> _scan([Person? start]) async {
    final people = PeopleScan(_files, _tree!, _id, start: start);
    try {
      await scanPeople(context, widget.scannerChannel, people);
      await people.done;
      if (people.failed.isNotEmpty) {
        _showError(
          'Belum tersimpan: ${people.failed.join(', ')}. Fotonya tetap ada '
          'dan ditawarkan lagi saat aplikasi dibuka.',
        );
      }
    } catch (e) {
      _showError('Pemindai tidak dapat dibuka: $e');
    } finally {
      people.dispose();
    }
    await _reload();
  }

  void _showError(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.crimson,
        content: Text(text, style: const TextStyle(color: Colors.white)),
      ),
    );
  }

  /// Whether [document] may be changed: it is not locked, or the fingerprint was right.
  Future<bool> _unlock(ScanDocument document) async =>
      await unlockDocument(context, widget.scannerChannel, document) && mounted;

  Future<void> _open(ScanDocument document) async {
    if (!await _unlock(document)) return;
    final saved = await _edit(document);
    // Pages that all went to someone else come back as that other document.
    final isSame = saved is ScanDocument && saved.id == document.id;
    await _afterEditing(isSame ? saved : null, document.name);
  }

  Future<dynamic> _edit(Object what) => Navigator.push<dynamic>(
    context,
    AppRoutes.generateRoute(
      RouteSettings(name: AppRoutes.editor, arguments: what),
    ),
  );

  Future<void> _afterEditing(dynamic saved, String name) async {
    if (saved is ScanDocument && saved.groupId == _id && saved.name != name) {
      await _change(
        () => _files.renamePerson(saved, from: name, to: saved.name),
      );
    } else {
      await _reload();
    }
  }

  Future<void> _showGroupActions(DocGroup group) async {
    final isThis = group.id == _id;
    final tree = _tree!;
    await _showActions(group.name, [
      if (isThis) (LucideIcons.folderPlus, 'Grup baru di sini', _addGroup),
      (
        LucideIcons.users,
        'Daftar nama',
        () => _editNames(tree.listOwner(group.id) ?? group),
      ),
      if (tree.countDocuments(group.id) > 0)
        (
          LucideIcons.download,
          'Buat PDF per orang',
          () => _exportPeople(group),
        ),
      (
        LucideIcons.pencil,
        'Ganti nama grup',
        () async {
          final name = await askName(
            context,
            title: 'Ganti nama grup',
            initial: group.name,
          );
          if (name == null) return;
          await _change(
            () => _files.updateGroup(group.id, (saved) => saved.name = name),
          );
        },
      ),
      (
        LucideIcons.folderInput,
        'Pindahkan grup',
        () async {
          final target = await pickGroup(
            context,
            _files,
            tree,
            except: tree.withDescendants(group.id),
          );
          if (target == null) return;
          await _change(() => _files.moveGroup(group.id, target.id));
        },
      ),
      (
        LucideIcons.trash2,
        'Hapus grup',
        () async {
          var isGone = false;
          await _change(
            () async => isGone = await deleteGroup(
              context,
              _files,
              widget.scannerChannel,
              tree,
              group,
            ),
          );
          if (isGone && isThis && mounted) Navigator.pop(context);
        },
      ),
    ]);
  }

  Future<void> _showMissingActions(Person person) => _showActions(person.name, [
    (LucideIcons.scanLine, 'Scan', () => _scan(person)),
    if (person.isListed)
      (
        LucideIcons.userX,
        person.isAbsent ? 'Batalkan tidak hadir' : 'Tandai tidak hadir',
        () => _change(
          () => _files.setAbsent(_id, (
            name: person.name,
            number: person.number,
          ), !person.isAbsent),
        ),
      )
    else
      (
        LucideIcons.trash2,
        'Hapus nama dari grup',
        () => _change(
          () => _files.forgetPerson(_id, (
            name: person.name,
            number: person.number,
          )),
        ),
      ),
  ]);

  Future<void> _showPersonActions(Person person, ScanDocument document) =>
      _showActions(document.name, [
        (
          LucideIcons.scanLine,
          'Tambah lembar',
          () async {
            if (await _unlock(document)) await _scan(person);
          },
        ),
        (
          LucideIcons.pencil,
          'Ganti nama',
          () async {
            if (!await _unlock(document) || !mounted) return;
            final name = await askName(
              context,
              title: 'Ganti nama',
              initial: document.name,
            );
            if (name == null) return;
            await _change(
              () =>
                  _files.renamePerson(document, from: document.name, to: name),
            );
          },
        ),
        (
          LucideIcons.download,
          'Ekspor',
          () async {
            if (!await _unlock(document) || !mounted) return;
            await showExportDocumentSheet(
              context,
              pages: document.pages,
              initialTitle: document.name,
              persistedDocument: document,
            );
            await _reload();
          },
        ),
        (
          LucideIcons.folderInput,
          'Pindahkan',
          () async {
            if (!await _unlock(document) || !mounted) return;
            final target = await pickGroup(context, _files, _tree!);
            if (target == null) return;
            await _change(() => _files.moveToGroup({document.id}, target.id));
          },
        ),
        (
          LucideIcons.trash2,
          'Hapus',
          () async {
            if (!await _unlock(document) || !mounted) return;
            final confirmed = await confirmDelete(
              context,
              title: 'Hapus scan "${document.name}"?',
              message:
                  '${document.pageCount} lembar hasil scan akan terhapus. '
                  'Namanya tetap ada di grup.',
            );
            if (!confirmed) return;
            await _change(() => _files.removeDocument(document.id));
          },
        ),
      ]);

  Future<void> _showActions(
    String title,
    List<(IconData, String, Future<void> Function())> actions,
  ) async {
    final pal = AppPalette.of(context);
    final chosen = await showModalBottomSheet<Future<void> Function()>(
      context: context,
      isScrollControlled: true,
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(8, 20, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.jakarta(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: pal.ink,
                  ),
                ),
              ),
              for (final (icon, label, run) in actions)
                ListTile(
                  leading: Icon(icon, size: 20),
                  title: Text(label),
                  iconColor: icon == LucideIcons.trash2 ? pal.danger : pal.ink,
                  onTap: () => Navigator.pop(sheet, run),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) await chosen();
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final tree = _tree;
    final group = tree?[_id];
    if (tree == null || group == null) {
      return Scaffold(
        backgroundColor: pal.canvas,
        appBar: AppBar(),
        body: tree == null
            ? null
            : const Center(child: Text('Grup ini sudah tidak ada.')),
      );
    }

    final groups = tree.inside(_id);
    final people = tree.peopleIn(_id);
    final scanned = people.where((person) => person.document != null).length;
    final toExport = tree.countDocuments(_id);
    final owner = tree.listOwner(_id);
    final showsNames = groups.isNotEmpty || owner == null || owner == group;
    final usualPages = tree.usualPages(_id);
    final absent = people.where((person) => person.isAbsent).length;
    final path = [
      for (final above in tree.pathTo(_id)..removeLast()) above.name,
    ].join(' / ');

    return Scaffold(
      backgroundColor: pal.canvas,
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: 'Opsi grup',
            onPressed: () => _showGroupActions(group),
            icon: Icon(LucideIcons.ellipsis, size: 21, color: pal.ink),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.name,
                    style: AppTheme.jakarta(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: pal.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (path.isNotEmpty) path,
                      if (groups.isNotEmpty) '${groups.length} grup',
                      if (scanned > 0) '$scanned orang sudah discan',
                      if (absent > 0) '$absent tidak hadir',
                    ].join(' · '),
                    style: AppTheme.jakarta(
                      fontSize: 13,
                      color: pal.body,
                      tabular: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showsNames)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              sliver: SliverToBoxAdapter(
                child: LibraryTile(
                  icon: LucideIcons.users,
                  title: 'Daftar nama',
                  subtitle: owner == null
                      ? 'Belum ada, tempel dari Excel atau WhatsApp'
                      : owner == group
                      ? '${owner.names.length} nama'
                      : '${owner.names.length} nama dari ${owner.name}',
                  onTap: () => _editNames(owner ?? group),
                ),
              ),
            ),
          if (toExport > 0)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              sliver: SliverToBoxAdapter(
                child: LibraryTile(
                  icon: LucideIcons.download,
                  title: 'Buat PDF per orang',
                  subtitle: '$toExport PDF, satu untuk tiap orang',
                  onTap: () => _exportPeople(group),
                ),
              ),
            ),
          _tiles(
            groups,
            (inner) => LibraryTile.group(
              inner,
              tree,
              onTap: () => _openGroup(inner.id),
              onMore: () => _showGroupActions(inner),
            ),
          ),
          _tiles(people, (person) {
            final document = person.document;
            return LibraryTile.person(
              person,
              usualPages: usualPages,
              onTap: () => document == null ? _scan(person) : _open(document),
              onMore: () => document == null
                  ? _showMissingActions(person)
                  : _showPersonActions(person, document),
            );
          }),
          if (groups.isEmpty && people.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              sliver: SliverToBoxAdapter(
                child: Text(
                  'Buat grup di dalamnya, misalnya satu grup untuk tiap '
                  'dokumen. Atau langsung scan orang pertama.',
                  style: AppTheme.jakarta(
                    fontSize: 13.5,
                    color: pal.body,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: _buildButtons(tree, hasGroups: groups.isNotEmpty),
      ),
    );
  }

  Widget _tiles<T>(List<T> items, Widget Function(T) build) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    sliver: SliverList.builder(
      itemCount: items.length,
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: build(items[i]),
      ),
    ),
  );

  Widget _buildButtons(GroupTree tree, {required bool hasGroups}) {
    if (hasGroups) {
      return FilledButton(onPressed: _addGroup, child: const Text('Grup baru'));
    }
    final next = tree.nextIn(_id)?.name;
    final isNew = tree.documentsIn(_id).isEmpty;
    return Row(
      children: [
        if (isNew) ...[
          OutlinedButton(onPressed: _addGroup, child: const Text('Grup baru')),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: FilledButton(
            onPressed: _scan,
            child: Text(
              isNew
                  ? 'Mulai scan'
                  : next == null
                  ? 'Scan orang baru'
                  : 'Lanjut scan $next',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }
}
