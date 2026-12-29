import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../models/doc_group.dart';
import '../models/recipe_extensions.dart';
import '../models/scan_document.dart';
import '../models/scan_page.dart';
import 'signature_export_service.dart';

/// App-private Scoped Storage manager rooted at `<appDocs>/DocScanner/`
/// preserving v1 upgrade data while enforcing path-traversal safety and atomic .tmp writes.
class FileService {
  static const String _docsDirName = 'DocScanner';
  static const String _metaFileName = 'documents.json';
  static const String _metaBackupFileName = 'documents.json.bak';

  /// Set when [loadDocuments] had to repair the library; shown once by HomeScreen.
  static String? _pendingRecoveryNotice;
  static final RegExp _safeIdPattern = RegExp(r'^[a-zA-Z0-9_-]+$');

  final Future<Directory> Function()? _baseDirOverride;

  FileService({Future<Directory> Function()? baseDirOverride})
    : _baseDirOverride = baseDirOverride;

  /// Validates that [id] contains only `[a-zA-Z0-9_-]+`, rejecting path traversal attempts.
  static void validateSafeId(String id) {
    if (id.isEmpty || !_safeIdPattern.hasMatch(id)) {
      throw ArgumentError.value(
        id,
        'id',
        'Identifier mengandung karakter tidak valid',
      );
    }
  }

  /// Sanitizes an arbitrary identifier into a safe filename token.
  static String sanitizeIdentifier(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return cleaned.isEmpty ? 'item' : cleaned;
  }

  /// Sanitizes user-supplied export titles into safe cross-platform file basenames.
  static String sanitizeFileName(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
    final collapsed = trimmed.replaceAll(RegExp(r'\s+'), '_');
    return collapsed.isEmpty ? 'DocScanner' : collapsed;
  }

  Future<Directory> get storageDir async {
    if (_baseDirOverride != null) {
      final custom = await _baseDirOverride();
      if (!custom.existsSync()) {
        custom.createSync(recursive: true);
      }
      return custom;
    }
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, _docsDirName));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  Future<File> get _metaFile async {
    final dir = await storageDir;
    return File(p.join(dir.path, _metaFileName));
  }

  Future<File> get _metaBackupFile async {
    final dir = await storageDir;
    return File(p.join(dir.path, _metaBackupFileName));
  }

  /// Returns and clears the message describing the last library repair, if any.
  static String? takeRecoveryNotice() {
    final notice = _pendingRecoveryNotice;
    _pendingRecoveryNotice = null;
    return notice;
  }

  Future<Directory> getThumbsDirectory() async {
    final base = await storageDir;
    final dir = Directory(p.join(base.path, 'thumbs'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getSignaturesDirectory() async {
    final base = await storageDir;
    final dir = Directory(p.join(base.path, 'signatures'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getExportedPdfsDirectory() async {
    final base = await storageDir;
    final dir = Directory(p.join(base.path, 'exports', 'pdf'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getExportedImagesDirectory() async {
    final base = await storageDir;
    final dir = Directory(p.join(base.path, 'exports', 'images'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Changes that are waiting or running, by library folder.
  static final Map<String, Future<void>> _changes = {};

  /// Runs [change] once every earlier change of the library is done, also those of other
  /// [FileService] objects. Each change reads the lists, alters them and writes them back, so two
  /// at the same time would undo each other.
  Future<T> _exclusive<T>(Future<T> Function() change) async {
    final library = (await storageDir).path;
    if (Zone.current[_changes] == library) return change();
    final before = _changes[library];
    final done = Completer<void>();
    _changes[library] = done.future;
    try {
      await before;
      return await runZoned(change, zoneValues: {_changes: library});
    } finally {
      done.complete();
      if (_changes[library] == done.future) _changes.remove(library);
    }
  }

  /// Saves one document: in its place when it is known, otherwise on top. Someone new in a group
  /// gets a number there.
  Future<void> saveDocument(ScanDocument document) => _exclusive(() async {
        final documents = await loadDocuments();
        final at = documents.indexWhere((known) => known.id == document.id);
        if (at >= 0) {
          if (documents[at].groupId == document.groupId) {
            document.number ??= documents[at].number;
          }
          documents[at] = document;
        } else {
          documents.insert(0, document);
        }
        if (document.groupId case final id? when document.number == null) {
          final groups = await loadGroups();
          final tree = GroupTree(groups, documents);
          if (tree[id] != null) {
            tree.keepNumbers(id);
            await saveGroups(groups);
          }
        }
        await saveDocuments(documents);
      });

  /// Applies [change] to document [id] as it is saved now. Null when it is gone.
  Future<ScanDocument?> updateDocument(
    String id,
    void Function(ScanDocument) change,
  ) => _exclusive(() async {
    final documents = await loadDocuments();
    final document = documents.where((doc) => doc.id == id).firstOrNull;
    if (document == null) return null;
    change(document);
    await saveDocuments(documents);
    return document;
  });

  /// Saves only the thumbnails of [rendered], which may have changed in other ways since.
  Future<void> saveThumbnails(ScanDocument rendered) async {
    final thumbnails = {
      for (final page in rendered.pages) page.id: page.thumbnailPath,
    };
    await updateDocument(rendered.id, (saved) {
      saved.thumbnailPath = rendered.thumbnailPath;
      for (final page in saved.pages) {
        page.thumbnailPath = thumbnails[page.id] ?? page.thumbnailPath;
      }
    });
  }

  /// Atomically writes [documents] to documents.json via a flushed .tmp rename.
  /// The previous list is kept as documents.json.bak so [loadDocuments] can recover it.
  Future<void> saveDocuments(List<ScanDocument> documents) async {
    await _replaceList(
      await _metaFile,
      await _metaBackupFile,
      jsonEncode(documents.map((d) => d.toJson()).toList()),
    );
  }

  Future<void> _replaceList(
    File targetFile,
    File backupFile,
    String encoded,
  ) async {
    final tmpFile = File('${targetFile.path}.tmp');

    final raf = await tmpFile.open(mode: FileMode.write);
    try {
      await raf.writeString(encoded);
      await raf.flush();
    } finally {
      await raf.close();
    }

    // loadDocuments moves an unreadable list out of the way, so whatever still
    // stands here is readable and safe to keep as the backup.
    if (await targetFile.exists()) {
      try {
        await targetFile.copy(backupFile.path);
      } catch (e) {
        debugPrint('FileService: backup skipped: $e');
      }
    }

    try {
      await tmpFile.rename(targetFile.path);
    } catch (_) {
      await tmpFile.copy(targetFile.path);
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
    }
  }

  Future<File> _groupFile(String suffix) async =>
      File(p.join((await storageDir).path, 'groups.json$suffix'));

  /// Saves the groups the same way as the documents: whole, and with the previous list kept.
  Future<void> saveGroups(List<DocGroup> groups) async => _replaceList(
    await _groupFile(''),
    await _groupFile('.bak'),
    jsonEncode(groups.map((group) => group.toJson()).toList()),
  );

  /// Loads the groups. A damaged list is set aside and the backup used instead; documents of a
  /// group that is missing afterwards show on the home screen.
  Future<List<DocGroup>> loadGroups() async {
    final file = await _groupFile('');
    final backup = await _groupFile('.bak');
    for (final source in [file, backup]) {
      if (!source.existsSync()) continue;
      final bytes = source.readAsBytesSync();
      try {
        return [
          for (final entry in jsonDecode(utf8.decode(bytes)) as List<dynamic>)
            DocGroup.fromJson(entry as Map<String, dynamic>),
        ];
      } catch (e) {
        debugPrint('FileService: groups unreadable: $e');
        _keepDamagedCopy(source, move: true);
        _pendingRecoveryNotice =
            'Daftar grup rusak. Isinya tetap ada, tetapi mungkin muncul di beranda.';
      }
    }
    return [];
  }

  Future<DocGroup> createGroup(String name, {String? parentId}) =>
      _exclusive(() async {
        final group = DocGroup(
          id: 'grp_${const Uuid().v4().replaceAll('-', '').substring(0, 12)}',
          name: name.trim(),
          parentId: parentId,
        );
        await saveGroups([...await loadGroups(), group]);
        return group;
      });

  /// Applies [change] to the saved group [id].
  Future<void> updateGroup(String id, void Function(DocGroup) change) =>
      _exclusive(() async {
        final groups = await loadGroups();
        for (final group in groups) {
          if (group.id == id) change(group);
        }
        await saveGroups(groups);
      });

  /// Gives everyone from before people had a number of their own the one they have now. Before
  /// that it repairs, once per group, the names like "Orang 03" that were given twice.
  Future<void> repairNumbers() => _exclusive(() async {
        final groups = await loadGroups();
        final documents = await loadDocuments();
        final tree = GroupTree(groups, documents);
        final old = groups.where((group) => !group.isNumbered).toList();
        final names = {for (final group in old) ...tree.renumbered(group.id)};
        for (final document in documents) {
          document.name = names[document.id] ?? document.name;
        }
        var changed = old.isNotEmpty;
        for (final group in groups) {
          group.isNumbered = true;
          if (tree.keepNumbers(group.id)) changed = true;
        }
        if (!changed) return;
        await saveDocuments(documents);
        await saveGroups(groups);
      });

  /// Runs [change] on the lists of names or the place of group [id], and lets the people in it and
  /// in every group inside follow to their new numbers.
  static void _changeLists(GroupTree tree, String id, void Function() change) {
    final before = {
      for (final inner in tree.withDescendants(id))
        inner: tree.namesFor(inner),
    };
    before.keys.forEach(tree.keepNumbers);
    change();
    for (final MapEntry(key: inner, value: names) in before.entries) {
      tree.followList(inner, names, tree.namesFor(inner));
      tree.keepNumbers(inner);
    }
  }

  /// Puts group [id] into [parentId], or on the home screen for null.
  Future<void> moveGroup(String id, String? parentId) => _exclusive(() async {
        final groups = await loadGroups();
        final documents = await loadDocuments();
        final tree = GroupTree(groups, documents);
        final group = tree[id];
        if (group == null) return;
        _changeLists(tree, id, () => group.parentId = parentId);
        await saveDocuments(documents);
        await saveGroups(groups);
      });

  /// Puts documents into [groupId], or on the home screen for null.
  Future<void> moveToGroup(Set<String> documentIds, String? groupId) =>
      _exclusive(() async {
        final documents = await loadDocuments();
        final groups = await loadGroups();
        final moving = [
          for (final document in documents)
            if (documentIds.contains(document.id) &&
                document.groupId != groupId)
              document,
        ];
        final before = GroupTree(groups, documents);
        for (final id in {for (final document in moving) document.groupId}) {
          if (before[id] != null) before.keepNumbers(id!);
        }
        for (final document in moving) {
          document
            ..groupId = groupId
            ..number = null;
        }
        if (groupId != null) GroupTree(groups, documents).keepNumbers(groupId);
        await saveDocuments(documents);
        await saveGroups(groups);
      });

  /// Removes only the group itself. What was inside moves up to where the group was.
  Future<void> dissolveGroup(String id) => _exclusive(() async {
        final groups = await loadGroups();
        final at = groups.indexWhere((group) => group.id == id);
        if (at < 0) return;
        final parentId = groups[at].parentId;
        final documents = await loadDocuments();
        final before = GroupTree(groups, documents)..keepNumbers(id);
        // Numbers can only stay where nobody else has them.
        final parent = before[parentId];
        final isEmpty = parent != null && before.peopleIn(parent.id).isEmpty;
        for (final document in documents) {
          if (document.groupId != id) continue;
          document.groupId = parentId;
          if (!isEmpty) document.number = null;
        }
        final gone = groups.removeAt(at);
        if (isEmpty) parent.kept = gone.kept;
        for (final group in groups) {
          if (group.parentId != id) continue;
          group.parentId = parentId;
          if (group.names.isEmpty) group.names = gone.names;
        }
        if (parent != null) GroupTree(groups, documents).keepNumbers(parent.id);
        // The documents first: if this stops halfway, nothing points to a missing group.
        await saveDocuments(documents);
        await saveGroups(groups);
      });

  /// Deletes a group with every group and document in it.
  Future<void> deleteGroupWithContents(String id) => _exclusive(() async {
    final groups = await loadGroups();
    final documents = await loadDocuments();
    final gone = GroupTree(groups, documents).withDescendants(id);
    final deleted = [
      for (final document in documents)
        if (gone.contains(document.groupId)) document.id,
    ];
    documents.removeWhere((document) => gone.contains(document.groupId));
    await saveDocuments(documents);
    groups.removeWhere((group) => gone.contains(group.id));
    await saveGroups(groups);
    for (final documentId in deleted) {
      await deleteDocument(documentId);
    }
  });

  /// Gives the person called [from] in [document] the name [to].
  ///
  /// Someone on a list of names is the same person in every group that uses the list, so the list
  /// and all their documents change together. Only this document changes when [to] is already
  /// someone else on the list.
  Future<void> renamePerson(
    ScanDocument document, {
    required String from,
    required String to,
  }) =>
      _exclusive(() async {
        final name = to.trim();
        if (name.isEmpty) return;
        final groups = await loadGroups();
        final documents = await loadDocuments();
        final saved =
            documents.where((doc) => doc.id == document.id).firstOrNull;
        if (saved == null) return;
        // The editor may have saved the new name already, but their place goes by the old one.
        saved.name = from;
        final tree = GroupTree(groups, documents);
        final id = saved.groupId;
        if (tree[id] != null) {
          tree.keepNumbers(id!);
          final names = tree.namesFor(id);
          final place = saved.number!;
          if (place <= names.length) {
            final isOther = names.indexed.any(
              (other) =>
                  other.$1 != place - 1 && GroupTree.sameName(other.$2, name),
            );
            if (isOther) {
              saved.number = null;
            } else {
              _renamePlace(tree, tree.listOwner(id)!, place, name);
            }
          }
        }
        saved
          ..name = name
          ..updatedAt = DateTime.now();
        if (tree[id] != null) tree.keepNumbers(id!);
        await saveGroups(groups);
        await saveDocuments(documents);
      });

  /// Replaces the list of names of a group. Names corrected in their place are corrected on the
  /// documents of those people too, so that they stay matched.
  Future<void> saveNames(String groupId, List<String> names) =>
      _exclusive(() async {
        final groups = await loadGroups();
        final documents = await loadDocuments();
        final tree = GroupTree(groups, documents);
        final group = tree[groupId];
        if (group == null) return;
        final before = List.of(group.names);
        if (before.length == names.length) {
          bool has(List<String> list, String name) =>
              list.any((other) => GroupTree.sameName(other, name));
          for (final (i, name) in names.indexed) {
            if (!has(names, before[i]) && !has(before, name)) {
              _renamePlace(tree, group, i + 1, name);
            }
          }
        }
        _changeLists(tree, groupId, () => group.names = names);
        await saveDocuments(documents);
        await saveGroups(groups);
      });

  /// Notes that someone on the list handed in nothing in this group, or that they did after all.
  Future<void> setAbsent(String groupId, PersonKey person, bool isAbsent) =>
      updateGroup(groupId, (group) {
        group.absent = [
          for (final other in group.absent)
            if (!_isSame(other, person)) other,
          if (isAbsent) person,
        ];
      });

  /// Takes someone without a scan out of the group.
  Future<void> forgetPerson(String groupId, PersonKey person) =>
      updateGroup(groupId, (group) {
        group.kept = [
          for (final other in group.kept)
            if (!_isSame(other, person)) other,
        ];
      });

  static bool _isSame(PersonKey a, PersonKey b) =>
      GroupTree.sameName(a.name, b.name) &&
      (a.number == null || b.number == null || a.number == b.number);

  /// Takes the mark off a page that the user found to be fine.
  Future<void> clearPageIssue(String documentId, String pageId) =>
      updateDocument(documentId, (document) {
        for (final page in document.pages) {
          if (page.id == pageId) page.issue = null;
        }
      });

  /// Gives the person at [place] on the list of [owner] another name, there and in every group
  /// that uses the list.
  static void _renamePlace(
    GroupTree tree,
    DocGroup owner,
    int place,
    String name,
  ) {
    for (final id in tree.withDescendants(owner.id)) {
      if (tree.listOwner(id)?.id != owner.id) continue;
      tree.keepNumbers(id);
      final from = owner.names[place - 1];
      for (final person in tree.peopleIn(id)) {
        if (person.isListed && person.number == place) {
          person.document?.name = name;
        }
      }
      final group = tree[id]!;
      group.absent = [
        for (final person in group.absent)
          if (_isSame(person, (name: from, number: place)))
            (name: name, number: place)
          else
            person,
      ];
    }
    owner.names = List.of(owner.names)..[place - 1] = name;
  }

  /// Loads all saved documents from documents.json, running deterministic v1 -> v2 migration.
  ///
  /// An unreadable list is never reported as an empty library while its data can still be saved:
  /// the damaged file is kept beside the original and the last backup is used instead.
  /// Read failures (as opposed to damaged content) are thrown, so callers that load, change and
  /// save the list cannot overwrite it with an empty one.
  Future<List<ScanDocument>> loadDocuments() async {
    final file = await _metaFile;
    if (file.existsSync()) {
      final parsed = _parseDocuments(file.readAsBytesSync());
      if (parsed != null) {
        if (parsed.skipped > 0) {
          final isNew = _keepDamagedCopy(file, move: false);
          if (isNew) {
            _pendingRecoveryNotice =
                '${parsed.skipped} dokumen tidak terbaca. Salinan datanya tetap disimpan.';
          }
        }
        return parsed.documents;
      }
      _keepDamagedCopy(file, move: true);
      _pendingRecoveryNotice =
          'Daftar dokumen rusak. Salinan datanya tetap disimpan.';
    }

    final backup = await _metaBackupFile;
    if (!backup.existsSync()) return [];
    final restored = _parseDocuments(backup.readAsBytesSync());
    if (restored == null) return [];
    _pendingRecoveryNotice =
        'Daftar dokumen dipulihkan dari cadangan terakhir. Perubahan paling baru mungkin belum masuk.';
    backup.copySync(file.path);
    return restored.documents;
  }

  /// Returns null when the content as a whole is unreadable. Entries that fail on their own
  /// are counted in `skipped` so one bad document cannot hide the others.
  ({List<ScanDocument> documents, int skipped})? _parseDocuments(
    List<int> bytes,
  ) {
    final List<dynamic> entries;
    try {
      entries = jsonDecode(utf8.decode(bytes)) as List<dynamic>;
    } catch (e) {
      debugPrint('FileService: documents list unreadable: $e');
      return null;
    }
    final documents = <ScanDocument>[];
    int skipped = 0;
    for (final entry in entries) {
      try {
        documents.add(ScanDocument.fromJson(entry as Map<String, dynamic>));
      } catch (e) {
        debugPrint('FileService: skipped unreadable document: $e');
        skipped++;
      }
    }
    return (documents: documents, skipped: skipped);
  }

  /// Keeps [file] as `documents.damaged-<mtime>.json` (or `groups.`...). Returns false if that copy already exists.
  bool _keepDamagedCopy(File file, {required bool move}) {
    final stamp = file.lastModifiedSync().millisecondsSinceEpoch;
    final kind = p.basename(file.path).split('.').first;
    final keepPath = p.join(p.dirname(file.path), '$kind.damaged-$stamp.json');
    if (move) {
      file.renameSync(keepPath);
      return true;
    }
    if (File(keepPath).existsSync()) return false;
    file.copySync(keepPath);
    return true;
  }

  /// Creates an app-private folder for [documentId] after verifying path-traversal safety.
  Future<String> createDocumentFolder(String documentId) async {
    validateSafeId(documentId);
    final dir = await storageDir;
    final folder = Directory(p.join(dir.path, documentId));
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    return folder.path;
  }

  /// Copies a raw source scan/photo into `<appDocs>/DocScanner/<docId>/orig_<pageId>.<ext>`.
  /// Source files are never overwritten by subsequent edits.
  Future<String> saveImageToDocument(
    String documentId,
    String sourcePath,
    String pageId,
  ) async {
    validateSafeId(documentId);
    validateSafeId(pageId);
    final folderPath = await createDocumentFolder(documentId);
    final rawExt = p.extension(sourcePath).toLowerCase();
    final ext = (rawExt.isEmpty) ? '.jpg' : rawExt;
    final destPath = p.join(folderPath, 'orig_$pageId$ext');
    if (p.equals(sourcePath, destPath)) {
      return destPath;
    }
    await File(sourcePath).copy(destPath);
    final view = File(viewPath(sourcePath));
    if (await view.exists()) await view.copy(viewPath(destPath));
    return destPath;
  }

  /// Smaller copy that Rust opens for on-screen pictures (`view_path` in `imaging/codec.rs`).
  static String viewPath(String photoPath) => '$photoPath.view.jpg';

  /// Deletes a document directory and any cached thumbnails belonging to [documentId].
  Future<void> deleteDocument(String documentId) async {
    validateSafeId(documentId);
    final dir = await storageDir;
    final folder = Directory(p.join(dir.path, documentId));
    if (await folder.exists()) {
      await folder.delete(recursive: true);
    }

    final thumbsDir = await getThumbsDirectory();
    final prefix = '${sanitizeIdentifier(documentId)}_';
    if (await thumbsDir.exists()) {
      await for (final entity in thumbsDir.list()) {
        if (entity is File && p.basename(entity.path).startsWith(prefix)) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }
  }

  /// Takes documents off the list and then deletes their files. Someone in a group stays there
  /// without a scan.
  Future<void> removeDocuments(Set<String> documentIds) => _exclusive(() async {
    final documents = await loadDocuments();
    final groups = await loadGroups();
        final tree = GroupTree(groups, documents);
        final leaving = [
          for (final document in documents)
            if (documentIds.contains(document.id) &&
                tree[document.groupId] != null)
              document,
        ];
        ({for (final document in leaving) document.groupId!})
            .forEach(tree.keepNumbers);
        for (final document in leaving) {
          if (document.number! <= tree.namesFor(document.groupId!).length) {
            continue;
          }
          tree[document.groupId]!
              .kept
              .add((name: document.name, number: document.number));
        }
        if (leaving.isNotEmpty) await saveGroups(groups);
    documents.removeWhere((document) => documentIds.contains(document.id));
    await saveDocuments(documents);
    for (final id in documentIds) {
      await deleteDocument(id);
    }
  });

  Future<void> removeDocument(String documentId) =>
      removeDocuments({documentId});

  /// Appends [sourcePages] (from a new scan, gallery import, or another document group)
  /// as new pages at the end of [targetDocumentId], preserving all PageEditRecipe edits & cachedOcr.
  /// If [removeSourceDocumentId] is provided (e.g. Drag-and-Drop merge on HomeScreen), removes that old group.
  Future<ScanDocument> appendPagesToDocument({
    required String targetDocumentId,
    required List<ScanPage> sourcePages,
    String? removeSourceDocumentId,
  }) => _exclusive(() async {
    validateSafeId(targetDocumentId);
    if (removeSourceDocumentId != null &&
        removeSourceDocumentId == targetDocumentId) {
      throw ArgumentError(
        'Tidak dapat menggabungkan dokumen ke dirinya sendiri',
      );
    }

    final allDocs = await loadDocuments();
    final targetIdx = allDocs.indexWhere((d) => d.id == targetDocumentId);
    if (targetIdx < 0) {
      throw StateError('Dokumen tujuan tidak ditemukan');
    }

    final targetDoc = allDocs[targetIdx];
    const uuid = Uuid();

    for (final srcPage in sourcePages) {
      final newPageId = 'p_${uuid.v4().replaceAll('-', '').substring(0, 12)}';
      String copiedPath = srcPage.imagePath;
      if (File(srcPage.imagePath).existsSync()) {
        copiedPath = await saveImageToDocument(
          targetDocumentId,
          srcPage.imagePath,
          newPageId,
        );
      }

      final updatedRecipe = srcPage.recipe.copyWith(sourcePath: copiedPath);
      targetDoc.pages.add(
        ScanPage(
          id: newPageId,
          imagePath: copiedPath,
          orderIndex: targetDoc.pages.length,
          capturedAt: srcPage.capturedAt,
          recipe: updatedRecipe,
          cachedOcr: srcPage.cachedOcr,
          issue: srcPage.issue,
        ),
      );
    }

    targetDoc.syncMetadataFlags();
    targetDoc.updatedAt = DateTime.now();

    if (removeSourceDocumentId != null &&
        removeSourceDocumentId.trim().isNotEmpty) {
      allDocs.removeWhere((d) => d.id == removeSourceDocumentId);
    }

    // Move updated target group to the top of Recent
    allDocs.removeWhere((d) => d.id == targetDocumentId);
    allDocs.insert(0, targetDoc);
    await saveDocuments(allDocs);
    // Last, so that a list that could not be saved still finds these photos.
    if (removeSourceDocumentId != null &&
        removeSourceDocumentId.trim().isNotEmpty) {
      await deleteDocument(removeSourceDocumentId);
    }
    return targetDoc;
  });

  /// Extracts a single [page] into a standalone new document group persisted at the top of `documents.json`.
  Future<ScanDocument> extractPageToNewDocument({
    required ScanPage page,
    required String newName,
    String category = DocumentCategories.document,
    String? groupId,
  }) async {
    const uuid = Uuid();
    final newDocId = 'doc_${uuid.v4().replaceAll('-', '').substring(0, 12)}';
    final newPageId = 'p_${uuid.v4().replaceAll('-', '').substring(0, 12)}';
    final folderPath = await createDocumentFolder(newDocId);

    String copiedPath = page.imagePath;
    if (File(page.imagePath).existsSync()) {
      copiedPath = await saveImageToDocument(
        newDocId,
        page.imagePath,
        newPageId,
      );
    }

    final newPage = ScanPage(
      id: newPageId,
      imagePath: copiedPath,
      orderIndex: 0,
      capturedAt: page.capturedAt,
      recipe: page.recipe.copyWith(sourcePath: copiedPath),
      cachedOcr: page.cachedOcr,
      issue: page.issue,
    );

    final sanitizedTitle = newName.trim().isEmpty
        ? 'Dokumen_Baru'
        : newName.trim();
    final newDoc = ScanDocument(
      id: newDocId,
      name: sanitizedTitle,
      folderPath: folderPath,
      category: category,
      groupId: groupId,
      pages: [newPage],
    );

    await saveDocument(newDoc);
    return newDoc;
  }

  /// Returns all unique non-empty custom tags across [documents], sorted alphabetically.
  List<String> collectAllTags(List<ScanDocument> documents) {
    final seen = <String, String>{};
    for (final doc in documents) {
      for (final tag in doc.tags) {
        final trimmed = tag.trim();
        if (trimmed.isNotEmpty) {
          seen.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
        }
      }
    }
    final sorted = seen.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return sorted;
  }

  /// Searches documents across title, all tags, category, and concatenated cached OCR text.
  List<ScanDocument> searchDocuments(
    List<ScanDocument> documents,
    String query,
  ) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return List<ScanDocument>.from(documents);
    final q = trimmed.toLowerCase();
    return documents.where((doc) {
      if (doc.name.toLowerCase().contains(q)) return true;
      if (doc.tags.any((t) => t.toLowerCase().contains(q))) {
        return true;
      }
      if (doc.category.toLowerCase().contains(q)) return true;
      return doc.searchableOcrText.toLowerCase().contains(q);
    }).toList();
  }

  static const List<String> _imageExts = ['.jpg', '.jpeg', '.png', '.webp'];

  /// Lists app-exported JPG/PNG images stored inside app-private `DocScanner/exports/images/`.
  Future<List<File>> listSavedImages() async {
    try {
      final dir = await getExportedImagesDirectory();
      final entities = await dir.list().toList();
      final files = entities
          .whereType<File>()
          .where((f) => _imageExts.contains(p.extension(f.path).toLowerCase()))
          .toList();
      files.sort(
        (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
      );
      return files;
    } catch (_) {
      return [];
    }
  }

  /// Lists signatures drawn in the app, newest first.
  Future<List<File>> listSignatures() async {
    final dir = await getSignaturesDirectory();
    final files = await dir
        .list()
        .where((e) => e is File && p.extension(e.path).toLowerCase() == '.png')
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Whether any saved document page still references this signature PNG.
  Future<bool> isSignatureInUse(String signaturePath) async =>
      (await _referencedPaths()).contains(p.normalize(signaturePath));

  /// Lists app-exported PDFs stored inside app-private `DocScanner/exports/pdf/`.
  Future<List<File>> listSavedPdfs() async {
    try {
      final dir = await getExportedPdfsDirectory();
      final entities = await dir.list().toList();
      final files = entities
          .whereType<File>()
          .where((f) => p.extension(f.path).toLowerCase() == '.pdf')
          .toList();
      files.sort(
        (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
      );
      return files;
    } catch (_) {
      return [];
    }
  }

  /// Imports an external PDF (from file_picker or ACTION_SEND) into `exports/pdf/` for viewing/editing.
  Future<File> importExternalPdf(
    String sourcePdfPath, {
    String? preferredName,
  }) async {
    final exportsDir = await getExportedPdfsDirectory();
    final baseName = sanitizeFileName(
      preferredName ?? p.basenameWithoutExtension(sourcePdfPath),
    );
    String candidate = p.join(exportsDir.path, '$baseName.pdf');
    if (p.equals(sourcePdfPath, candidate)) {
      return File(candidate);
    }
    int suffix = 1;
    while (await File(candidate).exists()) {
      candidate = p.join(exportsDir.path, '${baseName}_$suffix.pdf');
      suffix++;
    }
    return File(sourcePdfPath).copy(candidate);
  }

  Future<bool> deleteFile(String filePath) async {
    try {
      final file = File(filePath);
      if (await file.exists()) {
        await file.delete();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Backward-compatible alias for deleting an exported PDF/file.
  Future<bool> deletePdf(String filePath) => deleteFile(filePath);

  Map<String, dynamic> getPdfInfo(File file) {
    try {
      final stat = file.statSync();
      return {
        'name': p.basenameWithoutExtension(file.path),
        'fileName': p.basename(file.path),
        'path': file.path,
        'sizeBytes': stat.size,
        'sizeFormatted': formatBytes(stat.size),
        'modified': stat.modified,
      };
    } catch (_) {
      return {
        'name': p.basenameWithoutExtension(file.path),
        'fileName': p.basename(file.path),
        'path': file.path,
        'sizeBytes': 0,
        'sizeFormatted': '0 B',
        'modified': DateTime.now(),
      };
    }
  }

  static const List<String> _legacyGeneratedSuffixes = [
    '_bw',
    '_magic',
    '_gray',
    '_rotated',
    '_thumb',
    '_cropped',
    '_id_composite',
    '_compressed',
  ];

  bool _isLegacyGeneratedVariant(String filePath) {
    final base = p.basenameWithoutExtension(filePath);
    return _legacyGeneratedSuffixes.any((s) => base.endsWith(s));
  }

  Future<Set<String>> _referencedPaths() async {
    final docs = await loadDocuments();
    final referenced = <String>{};
    for (final doc in docs) {
      if (doc.thumbnailPath != null) {
        referenced.add(p.normalize(doc.thumbnailPath!));
      }
      if (doc.pdfPath != null) {
        referenced.add(p.normalize(doc.pdfPath!));
      }
      for (final page in doc.pages) {
        referenced.add(p.normalize(page.imagePath));
        referenced.add(p.normalize(page.recipe.sourcePath));
        if (page.thumbnailPath != null) {
          referenced.add(p.normalize(page.thumbnailPath!));
        }
        for (final sig in page.recipe.signatures) {
          referenced.add(p.normalize(sig.signaturePngPath));
        }
      }
    }
    return referenced;
  }

  Future<List<File>> _orphanedCacheFiles() async {
    final referenced = await _referencedPaths();
    final orphaned = <File>[];

    final thumbsDir = await getThumbsDirectory();
    if (await thumbsDir.exists()) {
      await for (final entity in thumbsDir.list()) {
        if (entity is File && !referenced.contains(p.normalize(entity.path))) {
          orphaned.add(entity);
        }
      }
    }

    final base = await storageDir;
    await for (final entity in base.list(recursive: true)) {
      if (entity is File &&
          _isLegacyGeneratedVariant(entity.path) &&
          !referenced.contains(p.normalize(entity.path))) {
        orphaned.add(entity);
      }
    }

    try {
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final entity in tempDir.list()) {
          if (entity is File) {
            final name = p.basename(entity.path);
            final isTempCache =
                name.startsWith('shared_image_') ||
                name.startsWith('shared_pdf_') ||
                name.startsWith('scan_page_') ||
                name.startsWith('ocr_upright_') ||
                name.startsWith('pdf_thumb_') ||
                name.startsWith('recompress_') ||
                name.startsWith(SignatureExportService.exportPrefix) ||
                _isLegacyGeneratedVariant(name);
            if (isTempCache && !referenced.contains(p.normalize(entity.path))) {
              orphaned.add(entity);
            }
          }
        }
      }
    } catch (_) {}

    return orphaned;
  }

  Future<int> calculateOrphanedCacheSize() async {
    final files = await _orphanedCacheFiles();
    int total = 0;
    for (final f in files) {
      try {
        total += await f.length();
      } catch (_) {}
    }
    return total;
  }

  Future<int> cleanupOrphanedCache() async {
    final files = await _orphanedCacheFiles();
    int freed = 0;
    for (final f in files) {
      try {
        freed += await f.length();
        await f.delete();
      } catch (_) {}
    }
    return freed;
  }

  String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}
