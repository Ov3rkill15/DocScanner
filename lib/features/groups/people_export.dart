import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/compression_level.dart';
import '../../models/doc_group.dart';
import '../../models/scan_document.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/pdf_service.dart';
import '../../services/settings_service.dart';
import '../../src/rust/api/pdf_api.dart' as rust_pdf;

/// The PDF of one person: "1. Alwan.pdf".
typedef PersonPdf = ({String label, ScanDocument document});

/// One group with its people, each with their own number (see [GroupTree.peopleIn]). [folder] is the way to it
/// from the exported group, empty for that group itself.
typedef PdfFolder = ({DocGroup group, String folder, List<PersonPdf> people});

/// What becomes a PDF when [id] is exported: the people in it and in every group below it.
List<PdfFolder> pdfFolders(GroupTree tree, String id) {
  final folders = <PdfFolder>[];
  void add(DocGroup group, String folder) {
    final people = tree.peopleIn(group.id);
    if (people.any((person) => person.document != null)) {
      final digits = '${people.last.number}'.length;
      folders.add((
        group: group,
        folder: folder,
        people: [
          for (final person in people)
            if (person.document case final document?)
              (
                label:
                    '${'${person.number}'.padLeft(digits, '0')}. '
                    '${safeName(document.name)}',
                document: document,
              ),
        ],
      ));
    }
    final used = <String>{};
    for (final inner in tree.inside(group.id)) {
      final name = safeName(inner.name);
      var unique = name;
      for (var n = 2; !used.add(unique.toLowerCase()); n++) {
        unique = '$name ($n)';
      }
      add(inner, p.join(folder, unique));
    }
  }

  add(tree[id]!, '');
  return folders;
}

/// [name] as a file or folder name. Spaces stay, so it reads like the name in the app.
String safeName(String name) {
  final clean = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .characters
      .take(60)
      .string
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  return clean.isEmpty ? 'Tanpa nama' : clean;
}

/// Makes the PDFs of a group in a temporary folder, then saves or shares them.
class PeopleExport {
  final PdfService _pdf;
  final NativeScannerChannel _channel;
  final Future<Directory> Function() _tempDir;

  PeopleExport({
    PdfService? pdf,
    NativeScannerChannel? channel,
    Future<Directory> Function()? tempDir,
  }) : _pdf = pdf ?? PdfService(),
       _channel = channel ?? NativeScannerChannel(),
       _tempDir = tempDir ?? getTemporaryDirectory;

  bool _isCancelled = false;

  /// The labels of the people whose PDF could not be made.
  final List<String> failed = [];

  /// The labels of the people whose PDF is larger than the chosen size.
  final List<String> tooLarge = [];
  int made = 0;

  /// Stops after the person who is being worked on.
  void cancel() => _isCancelled = true;

  Future<Directory> get _root async =>
      Directory(p.join((await _tempDir()).path, 'pdf_per_orang'));

  Future<Directory> get _files async =>
      Directory(p.join((await _root).path, 'files'));

  /// Makes all PDFs and calls [onProgress] after each. Returns false when cancelled.
  Future<bool> make(
    List<PdfFolder> folders, {
    required CompressionLevel size,
    required bool isSearchable,
    required void Function(int done) onProgress,
  }) async {
    _isCancelled = false;
    failed.clear();
    tooLarge.clear();
    made = 0;
    await clean();
    final files = await _files;
    await files.create(recursive: true);
    final settings = SettingsService.notifier.value;
    for (final (:group, :folder, :people) in folders) {
      for (final (:label, :document) in people) {
        if (_isCancelled) return false;
        final name = folder.isEmpty ? label : '${group.name}: $label';
        try {
          final built = await _pdf.buildPdfFromPages(
            pages: document.pages,
            title: document.name,
            targetSizeMb: size.targetMb,
            showPageNumbers: settings.showPageNumbers,
            watermarkText: settings.watermarkText,
            makeSearchable: isSearchable,
            outputPath: p.join(files.path, folder, '$label.pdf'),
          );
          made++;
          if (CompressionLevel.isOver(
            size.targetMb,
            built.finalBytes.toInt(),
          )) {
            tooLarge.add(name);
          }
        } catch (_) {
          failed.add(name);
        }
        onProgress(made + failed.length);
      }
    }
    return !_isCancelled;
  }

  /// Saves the PDFs on the phone, in folders named like the groups. Returns where they are, or
  /// null when the person chose no place for them.
  Future<String?> save(List<DocGroup> path) async {
    final folder = path.map((group) => safeName(group.name)).join('/');
    final saved = await _channel.saveFolderToDownloads(
      sourceDir: (await _files).path,
      folder: folder,
    );
    if (saved != null) return saved;
    // Android 9 and older ask where to put every single file, so it becomes one.
    final zip = await this.zip(path);
    final name = p.basename(zip.path);
    try {
      await _channel.saveToDownloads(
        sourcePath: zip.path,
        fileName: name,
        mimeType: 'application/zip',
      );
    } on PlatformException catch (e) {
      if (e.code == 'SAF_CANCELLED') return null;
      rethrow;
    }
    return name;
  }

  /// All PDFs in one ZIP, named after the groups they are from.
  Future<File> zip(List<DocGroup> path) async {
    final name = path.map((group) => safeName(group.name)).join(' - ');
    final file = File(p.join((await _root).path, '${safeZipName(name)}.zip'));
    await rust_pdf.zipFolder(
      sourceDir: (await _files).path,
      outputPath: file.path,
    );
    return file;
  }

  /// The end of a long name says the most: "Kelas A - Dokumen 2".
  static String safeZipName(String name) {
    final letters = name.characters;
    return letters.length <= 60
        ? name
        : letters.takeLast(60).string.replaceAll(RegExp(r'^[ .-]+'), '');
  }

  Future<void> clean() async {
    final root = await _root;
    if (await root.exists()) await root.delete(recursive: true);
  }
}
