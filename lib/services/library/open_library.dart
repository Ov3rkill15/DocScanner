import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../models/scan_document.dart';
import '../../models/scan_page.dart';
import '../../src/rust/api/library_api.dart';
import '../../src/rust/frb_generated.dart';
import 'json_library_store.dart';
import 'library_store.dart';
import 'rust_library_store.dart';

/// In the names of the JSON lists once they moved into the database.
const _movedSuffix = '.before-sqlite';

/// Opens the library in [folder]. JSON lists from before move into the database first; while that
/// fails they stay in use, and the next start tries again.
Future<LibraryStore> openLibrary(
  String folder,
  OnRepair onRepair, {
  RustLibApi? rust,
  bool backsUp = true,
}) async {
  final old = JsonLibraryStore(folder, onRepair: onRepair);
  final RustLibraryStore store;
  final LibraryState state;
  try {
    store = RustLibraryStore(folder, onRepair: onRepair, rust: rust);
    state = await store.open();
  } catch (e) {
    // A database that is there may be newer than the lists.
    if (File(p.join(folder, 'library.db')).existsSync()) rethrow;
    debugPrint('openLibrary: no database: $e');
    return old;
  }
  try {
    switch (state) {
      case LibraryState.ready:
        break;
      case LibraryState.restored:
        onRepair(JsonLibraryStore.restoredNotice);
        final (:deleted, :found) = _compare(
          await store.documents(),
          folder,
          onRepair,
        );
        await store.write(
          documents: found,
          removed: {for (final document in deleted) document.id},
        );
      case LibraryState.fresh || LibraryState.lost when old.exists:
        await _moveIn(old, store, folder, onRepair);
      case LibraryState.fresh:
        break;
      case LibraryState.lost:
        onRepair(JsonLibraryStore.damagedNotice);
        final moved = JsonLibraryStore(
          folder,
          onRepair: onRepair,
          suffix: _movedSuffix,
        );
        final documents = await moved.documents();
        final (:deleted, :found) = _compare(documents, folder, onRepair);
        documents.removeWhere(deleted.contains);
        await store.replace(
          documents: [...found, ...documents],
          groups: await moved.groups(),
        );
    }
    if (state != LibraryState.ready) await store.finish();
  } catch (e) {
    if (state == LibraryState.restored || !old.exists) rethrow;
    debugPrint('openLibrary: the library stays in its JSON lists: $e');
    try {
      await store.discard();
    } catch (e) {
      debugPrint('openLibrary: unfinished database left behind: $e');
    }
    return old;
  }
  try {
    old.renameTo(_movedSuffix);
  } on FileSystemException catch (e) {
    // They are ignored from now on, so the next start may do it.
    debugPrint('openLibrary: lists not renamed: $e');
  }
  if (backsUp) {
    unawaited(
      store.backUp().then<void>(
        (_) {},
        onError: (Object e) => debugPrint('openLibrary: no backup: $e'),
      ),
    );
  }
  return store;
}

/// Moves the lists into the database and checks that every entry arrived.
Future<void> _moveIn(
  JsonLibraryStore old,
  RustLibraryStore store,
  String folder,
  OnRepair onRepair,
) async {
  final documents = await old.documents();
  final groups = await old.groups();
  // Also set aside by an earlier start that did not get to the end.
  final wasDamaged = Directory(folder).listSync().any(
    (entry) => p.basename(entry.path).startsWith('documents.damaged-'),
  );
  if (wasDamaged) {
    documents.insertAll(0, _findAgain(documents, folder, onRepair));
  }
  await store.replace(documents: documents, groups: groups);

  final arrived = await store.documents();
  final arrivedGroups = await store.groups();
  bool isSame(List<Object> before, List<Object> after) =>
      before.length == after.length &&
      before.indexed.every(
        (entry) => jsonEncode(entry.$2) == jsonEncode(after[entry.$1]),
      );
  if (!isSame(documents, arrived) || !isSame(groups, arrivedGroups)) {
    throw StateError('the database differs from the lists');
  }
}

/// Compares an older list with the files. Documents that were deleted since then must stay away, and
/// those made since then are [found] again from their photos.
({List<ScanDocument> deleted, List<ScanDocument> found}) _compare(
  List<ScanDocument> documents,
  String folder,
  OnRepair onRepair,
) => (
  deleted: [
    for (final document in documents)
      if (_isDeleted(document, folder)) document,
  ],
  found: _findAgain(documents, folder, onRepair),
);

bool _isDeleted(ScanDocument document, String folder) =>
    document.pages.isNotEmpty &&
    !Directory(p.join(folder, document.id)).existsSync() &&
    !document.pages.any((page) => File(page.imagePath).existsSync()) &&
    !File(document.pdfPath ?? '').existsSync();

/// Makes documents of the folders with photos that belong to none of [known], the newest first.
List<ScanDocument> _findAgain(
  List<ScanDocument> known,
  String folder,
  OnRepair onRepair,
) {
  final taken = {
    for (final document in known) ...[
      document.id,
      for (final page in document.pages) p.basename(p.dirname(page.imagePath)),
    ],
  };
  final isId = RegExp(r'^[a-zA-Z0-9_-]+$');
  final name = RegExp(r'^Dipulihkan (\d+)$');
  var last = 0;
  for (final document in known) {
    final n = int.tryParse(name.firstMatch(document.name)?.group(1) ?? '') ?? 0;
    if (n > last) last = n;
  }

  final found = <ScanDocument>[];
  for (final entry in Directory(folder).listSync().whereType<Directory>()) {
    final id = p.basename(entry.path);
    if (taken.contains(id) || !isId.hasMatch(id)) continue;
    final photos = _photosIn(entry);
    if (photos.isEmpty) continue;
    found.add(
      ScanDocument(
        id: id,
        name: '',
        folderPath: entry.path,
        createdAt: photos.first.$2,
        pages: [
          for (final (path, time) in photos)
            ScanPage(
              id: p.basenameWithoutExtension(path).substring('orig_'.length),
              imagePath: path,
              capturedAt: time,
            ),
        ],
      ),
    );
  }
  if (found.isEmpty) return found;
  found.sort((a, b) => a.createdAt.compareTo(b.createdAt));
  for (final document in found) {
    document.name = 'Dipulihkan ${++last}';
  }
  onRepair(
    '${found.length} dokumen ditemukan lagi dari fotonya, dengan nama "Dipulihkan".',
  );
  return found.reversed.toList();
}

/// The original photos of a document with the time they were saved, in the order they were made.
List<(String, DateTime)> _photosIn(Directory folder) {
  const endings = {'.jpg', '.jpeg', '.png', '.webp'};
  final paths = [
    for (final file in folder.listSync().whereType<File>())
      if (p.basename(file.path).startsWith('orig_') &&
          !file.path.endsWith('.view.jpg') &&
          endings.contains(p.extension(file.path).toLowerCase()))
        file.path,
  ];
  final names = {for (final path in paths) p.withoutExtension(path)};
  final photos = [
    for (final path in paths)
      // Old versions kept edited copies beside the original, like "orig_1_magic.jpg".
      if (!names.any((other) => path.startsWith('${other}_')))
        (path, File(path).lastModifiedSync()),
  ];
  return photos..sort((a, b) {
    final byTime = a.$2.compareTo(b.$2);
    return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
  });
}
