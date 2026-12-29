import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../models/doc_group.dart';
import '../../models/scan_document.dart';
import 'library_store.dart';

/// The library as it was up to 2.2.0: one JSON list of all documents and one of all groups. Now it
/// is read when it moves into the database, and used only while that fails.
///
/// Every change reads and writes a whole list. The previous one is kept as `.bak`.
class JsonLibraryStore implements LibraryStore {
  /// The lists by the names they have in the library folder.
  static const files = [
    'documents.json',
    'documents.json.bak',
    'groups.json',
    'groups.json.bak',
  ];

  final String folder;
  final OnRepair onRepair;

  /// Put before `.json` in the names of the lists.
  final String suffix;

  JsonLibraryStore(this.folder, {required this.onRepair, this.suffix = ''});

  bool get exists => files.any((name) => _file(name).existsSync());

  File _file(String name) =>
      File(p.join(folder, name.replaceFirst('.json', '$suffix.json')));

  /// An unreadable list is never reported as an empty library while its data can still be saved:
  /// the damaged file is kept beside the original and the last backup is used instead.
  /// Read failures (as opposed to damaged content) are thrown, so callers that load, change and
  /// save the list cannot overwrite it with an empty one.
  @override
  Future<List<ScanDocument>> documents() async {
    final file = _file('documents.json');
    var isDamaged = false;
    if (file.existsSync()) {
      final parsed = _parseDocuments(file.readAsBytesSync());
      if (parsed != null) {
        if (parsed.skipped > 0) {
          final isNew = _keepDamagedCopy(file, move: false);
          if (isNew) {
            onRepair(
              '${parsed.skipped} dokumen tidak terbaca. Salinan datanya tetap disimpan.',
            );
          }
        }
        return parsed.documents;
      }

      _keepDamagedCopy(file, move: true);
      isDamaged = true;
    }

    final backup = _file('documents.json.bak');
    final restored = backup.existsSync()
        ? _parseDocuments(backup.readAsBytesSync())
        : null;
    if (restored == null) {
      if (isDamaged) onRepair(damagedNotice);
      return [];
    }
    onRepair(restoredNotice);
    backup.copySync(file.path);
    return restored.documents;
  }

  static const damagedNotice =
      'Daftar dokumen rusak. Salinan datanya tetap disimpan.';

  static const restoredNotice =
      'Daftar dokumen dipulihkan dari cadangan terakhir. '
      'Perubahan paling baru mungkin belum masuk.';

  /// Returns null when the content as a whole is unreadable. Entries that fail on their own
  /// are counted in `skipped` so one bad document cannot hide the others.
  static ({List<ScanDocument> documents, int skipped})? _parseDocuments(
    List<int> bytes,
  ) {
    final List<dynamic> entries;
    try {
      entries = jsonDecode(utf8.decode(bytes)) as List<dynamic>;
    } catch (e) {
      debugPrint('JsonLibraryStore: documents list unreadable: $e');
      return null;
    }
    final documents = <ScanDocument>[];
    int skipped = 0;
    for (final entry in entries) {
      try {
        documents.add(ScanDocument.fromJson(entry as Map<String, dynamic>));
      } catch (e) {
        debugPrint('JsonLibraryStore: skipped unreadable document: $e');
        skipped++;
      }
    }
    return (documents: documents, skipped: skipped);
  }

  /// Keeps [file] as `documents.damaged-<mtime>.json` (or `groups.`...). Returns false if that copy
  /// already exists.
  static bool _keepDamagedCopy(File file, {required bool move}) {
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

  @override
  Future<ScanDocument?> document(String id) async =>
      (await documents()).where((document) => document.id == id).firstOrNull;

  @override
  Future<List<ScanDocument>> places() => documents();

  /// A damaged list is set aside and the backup used instead; documents of a group that is missing
  /// afterwards show on the home screen.
  @override
  Future<List<DocGroup>> groups() async {
    for (final source in [_file('groups.json'), _file('groups.json.bak')]) {
      if (!source.existsSync()) continue;
      final bytes = source.readAsBytesSync();
      try {
        return [
          for (final entry in jsonDecode(utf8.decode(bytes)) as List<dynamic>)
            DocGroup.fromJson(entry as Map<String, dynamic>),
        ];
      } catch (e) {
        debugPrint('JsonLibraryStore: groups unreadable: $e');
        _keepDamagedCopy(source, move: true);
        onRepair(
          'Daftar grup rusak. Isinya tetap ada, tetapi mungkin muncul di beranda.',
        );
      }
    }
    return [];
  }

  @override
  Future<void> write({
    List<ScanDocument> documents = const [],
    Set<String> onTop = const {},
    List<ScanDocument> places = const [],
    Set<String> removed = const {},
    List<DocGroup>? groups,
  }) async {
    List<ScanDocument>? all;
    if (documents.isNotEmpty || places.isNotEmpty || removed.isNotEmpty) {
      final changed = {for (final document in documents) document.id: document};
      final placed = {for (final place in places) place.id: place};
      final known = [
        for (final document in await this.documents())
          if (!removed.contains(document.id))
            changed.remove(document.id) ?? document,
      ];
      for (final document in known) {
        if (placed[document.id] case final place?) {
          document
            ..name = place.name
            ..groupId = place.groupId
            ..number = place.number
            ..updatedAt = place.updatedAt;
        }
      }
      all = [
        ...changed.values,
        for (final document in known)
          if (onTop.contains(document.id)) document,
        for (final document in known)
          if (!onTop.contains(document.id)) document,
      ];
    }
    // If this stops between the lists, nothing may point to a missing group. Someone whose scan is
    // deleted must first be noted in their group.
    if (removed.isNotEmpty) {
      await replace(groups: groups);
      await replace(documents: all);
    } else {
      await replace(documents: all, groups: groups);
    }
  }

  @override
  Future<void> replace({
    List<ScanDocument>? documents,
    List<DocGroup>? groups,
  }) async {
    if (documents != null) {
      await _replaceList('documents.json', [
        for (final document in documents) document.toJson(),
      ]);
    }
    if (groups != null) {
      await _replaceList('groups.json', [
        for (final group in groups) group.toJson(),
      ]);
    }
  }

  Future<void> _replaceList(String name, List<Object> entries) async {
    final target = _file(name);
    final written = File('${target.path}.tmp');
    final raf = await written.open(mode: FileMode.write);
    try {
      await raf.writeString(jsonEncode(entries));
      await raf.flush();
    } finally {
      await raf.close();
    }

    // Reading moves an unreadable list out of the way, so whatever still stands here is readable
    // and safe to keep as the backup.
    if (await target.exists()) {
      try {
        await target.copy(_file('$name.bak').path);
      } catch (e) {
        debugPrint('JsonLibraryStore: backup skipped: $e');
      }
    }

    try {
      await written.rename(target.path);
    } catch (_) {
      await written.copy(target.path);
      if (await written.exists()) await written.delete();
    }
  }

  /// Gives the lists the names they have with [suffix], over older ones. They are kept as a copy
  /// from before the library moved.
  void renameTo(String suffix) {
    for (final name in files) {
      final file = _file(name);
      if (file.existsSync()) {
        file.renameSync(
          p.join(folder, name.replaceFirst('.json', '$suffix.json')),
        );
      }
    }
  }
}
