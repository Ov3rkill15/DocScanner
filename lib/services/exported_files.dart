import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'file_service.dart';

/// Keeps files in `DocScanner/exports/` from taking each other's place.
///
/// `exports/owners.json` notes which document each file was made from. A document replaces its own
/// earlier export; everything else gets a name of its own, like "Tugas (2).pdf".
class ExportedFiles {
  final FileService _files;

  ExportedFiles(this._files);

  /// The file in [folder] that has the same name as [fileName], also in other capitals: the public
  /// Download folder does not tell those apart.
  static File? findTaken(Directory folder, String fileName) {
    final wanted = fileName.toLowerCase();
    for (final file in folder.listSync().whereType<File>()) {
      if (p.basename(file.path).toLowerCase() == wanted) return file;
    }
    return null;
  }

  /// Where to write [base] followed by each of [endings] (".pdf", or "_1.jpg" and "_2.jpg"): over
  /// the files that [documentId] made before, otherwise under names that are still free.
  Future<List<String>> pathsFor(
    Directory folder,
    String base,
    List<String> endings, {
    String? documentId,
  }) async {
    final present = {
      for (final file in folder.listSync().whereType<File>())
        p.basename(file.path).toLowerCase(): file.path,
    };
    final owned = documentId == null
        ? const <String>{}
        : await _ownedBy(documentId);
    List<String>? free;
    // One of these is always free: no file is in the way of two of them.
    for (var n = 1; n <= present.length + 1; n++) {
      final names = [
        for (final ending in endings) '$base${n == 1 ? '' : ' ($n)'}$ending',
      ];
      final taken = [for (final name in names) ?present[name.toLowerCase()]];
      if (taken.isEmpty) {
        free ??= [for (final name in names) p.join(folder.path, name)];
      } else if (taken.every(owned.contains)) {
        return [
          for (final name in names)
            present[name.toLowerCase()] ?? p.join(folder.path, name),
        ];
      }
    }
    return free!;
  }

  /// Notes that [paths] were made from [documentId], or from no single document.
  Future<void> claim(List<String> paths, String? documentId) async {
    final root = await _root;
    final owners = await _owners();
    for (final path in paths) {
      final key = _key(root, path);
      if (documentId == null) {
        owners.remove(key);
      } else {
        owners[key] = documentId;
      }
    }
    await _save(owners);
  }

  /// Renames an exported file. Its document goes on replacing it under the new name.
  Future<void> rename(File file, String newPath) async {
    await file.rename(newPath);
    await _moved(file.path, newPath);
  }

  /// Deletes an exported file, so that its document no longer claims a later file of that name.
  Future<void> delete(String path) async {
    if (await _files.deleteFile(path)) await _moved(path, null);
  }

  Future<void> _moved(String from, String? to) async {
    final root = await _root;
    final owners = await _owners();
    final owner = owners.remove(_key(root, from));
    if (owner != null && to != null) owners[_key(root, to)] = owner;
    await _save(owners);
    for (final document in await _files.loadDocuments()) {
      if (document.pdfPath != from) continue;
      await _files.updateDocument(document.id, (saved) => saved.pdfPath = to);
    }
  }

  /// The files of [documentId]. PDFs from before there was a list of owners are known by the
  /// document that points to them, unless several do.
  Future<Set<String>> _ownedBy(String documentId) async {
    final root = await _root;
    final owners = await _owners();
    final documents = await _files.loadDocuments();
    final pdf = documents
        .where((document) => document.id == documentId)
        .firstOrNull
        ?.pdfPath;
    return {
      for (final MapEntry(:key, :value) in owners.entries)
        if (value == documentId) p.joinAll([root, ...p.posix.split(key)]),
      if (pdf != null &&
          !owners.containsKey(_key(root, pdf)) &&
          documents.where((document) => document.pdfPath == pdf).length == 1)
        pdf,
    };
  }

  Future<String> get _root async =>
      (await _files.getExportedPdfsDirectory()).parent.path;

  static String _key(String root, String path) =>
      p.posix.joinAll(p.split(p.relative(path, from: root)));

  Future<File> get _file async => File(p.join(await _root, 'owners.json'));

  /// An unreadable list only means that the next exports get names of their own.
  Future<Map<String, String>> _owners() async {
    try {
      final list = jsonDecode(await (await _file).readAsString()) as Map;
      return list.cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  Future<void> _save(Map<String, String> owners) async {
    final file = await _file;
    final next = File('${file.path}.tmp');
    await next.writeAsString(jsonEncode(owners), flush: true);
    await next.rename(file.path);
  }
}
