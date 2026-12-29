import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../config/app_theme.dart';
import '../../models/compression_level.dart';
import '../../models/doc_group.dart';
import '../../models/scan_document.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/settings_service.dart';
import '../../widgets/unlock_document.dart';
import 'group_tile.dart';
import 'people_export.dart';

/// Makes one PDF for every person in a group, all at once.
class PeopleExportScreen extends StatefulWidget {
  final String groupId;
  final FileService fileService;
  final NativeScannerChannel channel;

  /// Opens someone's pages, to check them before the PDF is made.
  final Future<void> Function(ScanDocument document) onOpen;
  final PeopleExport? export;

  const PeopleExportScreen({
    super.key,
    required this.groupId,
    required this.fileService,
    required this.channel,
    required this.onOpen,
    this.export,
  });

  @override
  State<PeopleExportScreen> createState() => _PeopleExportScreenState();
}

class _PeopleExportScreenState extends State<PeopleExportScreen> {
  late final _export = widget.export ?? PeopleExport(channel: widget.channel);

  GroupTree? _tree;
  List<PdfFolder> _folders = const [];
  CompressionLevel _size = CompressionLevel.fromTargetMb(
    SettingsService.notifier.value.defaultTargetMb,
  );
  bool _isSearchable = false;

  bool _isBusy = false;
  final _done = ValueNotifier(0);

  /// Whether the PDFs made last still match what is on the screen.
  bool _isMade = false;
  String? _result;

  int get _count =>
      _folders.fold(0, (sum, folder) => sum + folder.people.length);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _export.cancel();
    if (!_isBusy) _export.clean();
    _done.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final groups = await widget.fileService.loadGroups();
    final documents = await widget.fileService.loadDocuments();
    if (!mounted) return;
    final tree = GroupTree(groups, documents);
    if (tree[widget.groupId] == null) return Navigator.pop(context);
    setState(() {
      _tree = tree;
      _folders = pdfFolders(tree, widget.groupId);
      _isMade = false;
    });
  }

  Future<void> _open(ScanDocument document) async {
    if (_isBusy) return;
    await widget.onOpen(document);
    if (mounted) await _load();
  }

  void _change(VoidCallback change) => setState(() {
        change();
        _isMade = false;
        _result = null;
      });

  /// One fingerprint is enough for all locked documents in the group.
  Future<bool> _unlock() async {
    for (final folder in _folders) {
      for (final person in folder.people) {
        if (person.document.isLocked) {
          return unlockDocument(context, widget.channel, person.document);
        }
      }
    }
    return true;
  }

  Future<void> _run(Future<String?> Function(List<DocGroup> path) use) async {
    if (!await _unlock() || !mounted) return;
    _done.value = 0;
    setState(() {
      _isBusy = true;
      _result = null;
    });
    String? result;
    try {
      _isMade = _isMade ||
          await _export.make(
            _folders,
            size: _size,
            isSearchable: _isSearchable,
            onProgress: (done) {
              if (mounted) _done.value = done;
            },
          );
      if (!mounted) {
        await _export.clean();
        return;
      }
      if (_isMade && _export.made > 0) {
        result = await use(_tree!.pathTo(widget.groupId));
      }
      if (_isMade && _export.failed.isNotEmpty) {
        final failed = 'Gagal dibuat: ${_export.failed.join(', ')}. Buka '
            'orangnya dan periksa fotonya.';
        result = result == null ? failed : '$result\n$failed';
      }
    } catch (e) {
      result = 'PDF gagal disimpan: $e';
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _result = result;
    });
  }

  Future<void> _save() => _run((path) async {
        final place = await _export.save(path);
        return place == null ? null : '${_export.made} PDF disimpan di $place';
      });

  Future<void> _share() => _run((path) async {
        final zip = await _export.zip(path);
        await SharePlus.instance.share(
          ShareParams(files: [XFile(zip.path, mimeType: 'application/zip')]),
        );
        return null;
      });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final tree = _tree;
    return PopScope(
      canPop: !_isBusy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _export.cancel();
      },
      child: Scaffold(
        backgroundColor: pal.canvas,
        appBar: AppBar(),
        body: tree == null ? null : _buildList(pal, tree),
        bottomNavigationBar: tree == null
            ? null
            : SafeArea(
                minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: _isBusy ? _buildProgress(pal) : _buildButtons(pal),
              ),
      ),
    );
  }

  Widget _buildList(AppPalette pal, GroupTree tree) {
    var toCheck = 0;
    for (final folder in _folders) {
      final usual = tree.usualPages(folder.group.id);
      for (final (label: _, :document) in folder.people) {
        final isOdd = usual != null && usual != document.pageCount;
        if (isOdd || document.issueNotes.isNotEmpty) toCheck++;
      }
    }
    final missing = [
      for (final folder in _folders)
        for (final person in tree.peopleIn(folder.group.id))
          if (person.document == null && !person.isAbsent) person,
    ].length;
    final notes = [
      if (toCheck > 0) '$toCheck perlu dicek',
      if (missing > 0) '$missing belum discan',
    ];
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Buat PDF per orang',
                  style: AppTheme.jakarta(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: pal.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tree.pathTo(widget.groupId).map((g) => g.name).join(' / '),
                  style: AppTheme.jakarta(fontSize: 13, color: pal.body),
                ),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    notes.join(', '),
                    style: AppTheme.jakarta(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: pal.amberLabel,
                      tabular: true,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                IgnorePointer(ignoring: _isBusy, child: _buildOptions(pal)),
              ],
            ),
          ),
        ),
        for (final folder in _folders) ...[
          if (folder.folder.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
              sliver: SliverToBoxAdapter(
                child: Text(
                  folder.folder.replaceAll('/', ' / '),
                  style: AppTheme.jakarta(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverList.builder(
              itemCount: folder.people.length,
              itemBuilder: (_, i) {
                final (:label, :document) = folder.people[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: LibraryTile.person(
                    (
                      number: 0,
                      name: '$label.pdf',
                      document: document,
                      isListed: false,
                      isAbsent: false,
                    ),
                    showsNumber: false,
                    usualPages: tree.usualPages(folder.group.id),
                    onTap: () => _open(document),
                  ),
                );
              },
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }

  Widget _buildOptions(AppPalette pal) {
    final settings = SettingsService.notifier.value;
    final watermark = settings.watermarkText?.trim() ?? '';
    final extras = [
      if (settings.showPageNumbers) 'nomor halaman',
      if (watermark.isNotEmpty) 'watermark "$watermark"',
    ];
    final small = AppTheme.jakarta(fontSize: 12.5, color: pal.body);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (final (i, size) in CompressionLevel.values.indexed) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Material(
                  color: size == _size ? pal.ink : pal.tray,
                  shape: const StadiumBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _change(() => _size = size),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      alignment: Alignment.center,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          size.label,
                          style: AppTheme.jakarta(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: size == _size ? pal.canvas : pal.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Text(
          [
            'Paling besar ${'${_size.targetMb}'.replaceAll('.', ',')} MB per PDF.',
            if (extras.isNotEmpty) 'Memakai ${extras.join(' dan ')}.',
          ].join(' '),
          style: small,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _isSearchable,
          onChanged: (value) => _change(() => _isSearchable = value),
          title: Text(
            'Teks bisa dicari',
            style: AppTheme.jakarta(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: pal.ink,
            ),
          ),
          subtitle: Text('Pembuatannya jadi lebih lama', style: small),
        ),
      ],
    );
  }

  Widget _buildProgress(AppPalette pal) => ValueListenableBuilder(
        valueListenable: _done,
        builder: (_, done, _) => Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    done < _count
                        ? 'Membuat PDF ${done + 1} dari $_count'
                        : 'Menyiapkan file',
                    style: AppTheme.jakarta(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: pal.ink,
                      tabular: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: done / _count,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                    color: pal.ink,
                    backgroundColor: pal.track,
                  ),
                ],
              ),
            ),
            if (done < _count) ...[
              const SizedBox(width: 14),
              OutlinedButton(
                onPressed: _export.cancel,
                child: const Text('Batal'),
              ),
            ],
          ],
        ),
      );

  Widget _buildButtons(AppPalette pal) {
    final share = OutlinedButton(
      onPressed: _count == 0 ? null : _share,
      child: const Text('Bagikan ZIP'),
    );
    final save = FilledButton(
      onPressed: _count == 0 ? null : _save,
      child: Text('Simpan $_count PDF'),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_result case final result?) ...[
          Text(
            result,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.jakarta(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: pal.ink,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (MediaQuery.textScalerOf(context).scale(330) >
            MediaQuery.sizeOf(context).width) ...[
          save,
          const SizedBox(height: 8),
          share,
        ] else
          Row(
            children: [
              share,
              const SizedBox(width: 10),
              Expanded(child: save),
            ],
          ),
      ],
    );
  }
}
