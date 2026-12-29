import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../models/doc_group.dart';
import '../../services/file_service.dart';
import '../../services/page_direction.dart';
import '../../services/rust_imaging_service.dart';
import '../../services/scan_session.dart';
import '../../services/settings_service.dart';
import '../camera/captured_page.dart';
import '../editor/editor_controller.dart';

/// Someone whose pages are being scanned, or can be.
class ScanPerson {
  final String name;
  final bool isListed;

  /// Their number in the group; null for someone new, who gets one when saved.
  final int? number;
  final String documentId;
  bool isScanned;
  bool isAbsent;

  /// Whether their scan opens only with a fingerprint.
  final bool isLocked;

  ScanPerson(
    this.name, {
    this.isListed = false,
    this.number,
    String? documentId,
    this.isAbsent = false,
    this.isLocked = false,
  }) : isScanned = documentId != null,
       documentId =
           documentId ??
           'doc_${const Uuid().v4().replaceAll('-', '').substring(0, 12)}';

  PersonKey get key => (name: name, number: number);
}

/// Scans one person after another in a group, without leaving the camera in between.
///
/// Whoever is finished is saved in the background, one at a time and in order, while the camera
/// goes on with the next.
class PeopleScan extends ChangeNotifier {
  final FileService _files;
  final String groupId;
  final String groupName;
  final List<ScanPerson> people;
  late ScanPerson current;

  /// Where on the list the last person was, so that going on continues from there.
  int _position = -1;
  Future<void> _saving = Future.value();
  bool _disposed = false;

  /// People whose pages could not be saved. Their photos are kept and offered at the next start.
  final List<String> failed = [];

  /// Whether anyone was handed over to be saved.
  bool hasWork = false;

  /// Starts with [start], or else with whoever is next.
  PeopleScan(this._files, GroupTree tree, this.groupId, {Person? start})
    : groupName = tree[groupId]?.name ?? '',
      people = [
        for (final person in tree.peopleIn(groupId))
          ScanPerson(
            person.name,
            isListed: person.isListed,
            number: person.number,
            documentId: person.document?.id,
            isAbsent: person.isAbsent,
            isLocked: person.document?.isLocked ?? false,
          ),
      ] {
    final first = start ?? tree.nextIn(groupId);
    final index = first == null ? -1 : tree.peopleIn(groupId).indexOf(first);
    _position = index;
    current = index < 0 ? ScanPerson(_unnamed()) : people[index];
  }

  int get scanned => people.where((person) => person.isScanned).length;

  /// Who comes after [current].
  String get nextName => _next()?.name ?? _unnamed(besides: current);

  ScanOwner get owner => _ownerOf(current);

  ScanOwner _ownerOf(ScanPerson person) => (
    groupId: groupId,
    name: person.name,
    number: person.number,
    documentId: person.documentId,
  );

  /// Done once everyone handed over so far is saved.
  Future<void> get done => _saving;

  /// Saves [pages] for the current person and goes on with the next.
  void finishCurrent(Future<List<CapturedPage>> pages) {
    final person = current;
    final wasScanned = person.isScanned;
    final wasAbsent = person.isAbsent;
    person
      ..isScanned = true
      ..isAbsent = false;
    if (!people.contains(person)) people.add(person);
    hasWork = true;
    _advance();
    _enqueue(() async {
      final taken = await pages;
      if (taken.isEmpty) {
        person.isScanned = wasScanned;
        return;
      }
      try {
        await savePerson(_files, _ownerOf(person), taken);
        if (wasAbsent) await _files.setAbsent(groupId, person.key, false);
        // Scanned again, so a later change of name must not bring the old one back.
        if (!wasScanned) await _files.forgetPerson(groupId, person.key);
      } catch (e) {
        debugPrint('PeopleScan: $e');
        person.isScanned = wasScanned;
        failed.add(person.name);
      }
    });
  }

  /// Skips the current person, who did not hand anything in.
  void markAbsent() {
    final person = current..isAbsent = true;
    hasWork = true;
    _advance();
    _enqueue(() => _files.setAbsent(groupId, person.key, true));
  }

  /// Goes on with [person]. The pages taken since the last one are theirs then.
  void choose(ScanPerson person) {
    current = person;
    final index = people.indexOf(person);
    if (index >= 0) _position = index;
    _changed();
  }

  /// Someone by name, who may not be on the list.
  ScanPerson personNamed(String name) {
    final known = people.where((p) => GroupTree.sameName(p.name, name));
    return known.where((p) => !p.isScanned).firstOrNull ??
        known.firstOrNull ??
        ScanPerson(name);
  }

  void _advance() {
    final next = _next();
    current = next ?? ScanPerson(_unnamed());
    if (next != null) _position = people.indexOf(next);
    _changed();
  }

  /// The first person on the list after this place who is still missing, or else the first one.
  ScanPerson? _next() {
    final order = [
      ...people.skip(_position + 1),
      ...people.take(_position + 1),
    ];
    for (final person in order) {
      final isMissing =
          person.isListed && !person.isScanned && !person.isAbsent;
      if (isMissing && person != current) return person;
    }
    return null;
  }

  String _unnamed({ScanPerson? besides}) => GroupTree.unnamedAfter([
    for (final person in people) person.name,
    besides?.name ?? '',
  ], scanned: scanned + (besides != null && !besides.isScanned ? 1 : 0));

  void _enqueue(Future<void> Function() step) {
    _saving = _saving
        .then((_) => step())
        .catchError((Object e) {
          debugPrint('PeopleScan: $e');
        })
        .then((_) => _changed());
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Saves scanned pages as the document of [owner], or adds them to it when it exists.
Future<void> savePerson(
  FileService files,
  ScanOwner owner,
  List<CapturedPage> pages,
) async {
  final paths = [for (final page in pages) page.path];
  for (final page in pages) {
    ScanSession.setIssue(page.path, page.issue?.label);
  }
  // A page that takes this long to read keeps the direction the phone was held in.
  await PageDirection.checked(
    paths,
  ).timeout(const Duration(seconds: 8), onTimeout: () {});
  final exists = await files.hasDocument(owner.documentId);
  final editor = EditorController.fromImagePaths(
    paths,
    documentId: owner.documentId,
    documentName: owner.name,
    groupId: owner.groupId,
    number: owner.number,
    initialFilter: SettingsService.notifier.value.defaultFilter,
    fileService: files,
    imagingService: RustImagingService(fileService: files),
    autoRenderPreviews: false,
  );
  try {
    if (exists) {
      await editor.savePagesIntoExistingGroup(
        targetDocumentId: owner.documentId,
      );
    } else {
      await editor.persistToLibrary();
    }
  } finally {
    editor.dispose();
  }
  await ScanSession.release(paths);
}
