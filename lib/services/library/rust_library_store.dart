// ignore_for_file: invalid_use_of_internal_member
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../models/doc_group.dart';
import '../../models/scan_document.dart';
import '../../src/rust/api/library_api.dart';
import '../../src/rust/frb_generated.dart';
import 'library_store.dart';

/// The library in one SQLite file, which Rust reads and writes (`rust/src/library`).
class RustLibraryStore implements LibraryStore {
  final String path;
  final OnRepair onRepair;
  final RustLibApi _rust;
  final _unreadable = <String>{};

  RustLibraryStore(String folder, {required this.onRepair, RustLibApi? rust})
    : path = p.join(folder, 'library.db'),
      _rust = rust ?? RustLib.instance.api;

  Future<LibraryState> open() =>
      _rust.crateApiLibraryApiLibraryOpen(path: path);

  /// Notes that everything that belongs in here is saved.
  Future<void> finish() => _rust.crateApiLibraryApiLibraryFinish(path: path);

  Future<void> discard() => _rust.crateApiLibraryApiLibraryDiscard(path: path);

  Future<void> close() => _rust.crateApiLibraryApiLibraryClose(path: path);

  /// Copies the library beside itself, at most once a day.
  Future<bool> backUp() =>
      _rust.crateApiLibraryApiLibraryBackUp(path: path, maxAgeHours: 24);

  @override
  Future<List<ScanDocument>> documents() async {
    final documents = <ScanDocument>[];
    for (final row in await _rust.crateApiLibraryApiLibraryDocuments(
      path: path,
    )) {
      try {
        documents.add(_documentFrom(row));
      } catch (e) {
        // It stays in the library, so a later version may still read it.
        debugPrint('RustLibraryStore: skipped unreadable document: $e');
        if (_unreadable.add(row.place.id)) {
          onRepair(
            'Dokumen "${row.place.name}" tidak terbaca. Datanya tetap disimpan.',
          );
        }
      }
    }
    return documents;
  }

  @override
  Future<ScanDocument?> document(String id) async {
    final row = await _rust.crateApiLibraryApiLibraryDocument(
      path: path,
      id: id,
    );
    return row == null ? null : _documentFrom(row);
  }

  @override
  Future<List<ScanDocument>> places() async => [
    for (final place in await _rust.crateApiLibraryApiLibraryPlaces(path: path))
      ScanDocument(
        id: place.id,
        name: place.name,
        folderPath: '',
        groupId: place.groupId,
        number: place.number,
        createdAt: DateTime.parse(place.createdAt),
        updatedAt: DateTime.parse(place.updatedAt),
      ),
  ];

  @override
  Future<List<DocGroup>> groups() async => [
    for (final group in await _rust.crateApiLibraryApiLibraryGroups(path: path))
      DocGroup.fromJson(jsonDecode(group.json) as Map<String, dynamic>),
  ];

  @override
  Future<void> write({
    List<ScanDocument> documents = const [],
    Set<String> onTop = const {},
    List<ScanDocument> places = const [],
    Set<String> removed = const {},
    List<DocGroup>? groups,
  }) => _rust.crateApiLibraryApiLibraryWrite(
    path: path,
    change: LibraryChange(
      documents: [for (final document in documents) _rowOf(document)],
      onTop: onTop.toList(),
      places: [for (final place in places) _placeOf(place)],
      removed: removed.toList(),
      groups: groups == null ? null : _groupRows(groups),
    ),
  );

  @override
  Future<void> replace({
    List<ScanDocument>? documents,
    List<DocGroup>? groups,
  }) => _rust.crateApiLibraryApiLibraryReplace(
    path: path,
    documents: documents == null
        ? null
        : [for (final document in documents) _rowOf(document)],
    groups: groups == null ? null : _groupRows(groups),
  );

  static List<LibraryGroup> _groupRows(List<DocGroup> groups) => [
    for (final group in groups)
      LibraryGroup(id: group.id, json: jsonEncode(group.toJson())),
  ];

  static LibraryPlace _placeOf(ScanDocument document) => LibraryPlace(
    id: document.id,
    name: document.name,
    groupId: document.groupId,
    // Without a group the number means nothing.
    number: document.groupId == null ? null : document.number,
    createdAt: document.createdAt.toIso8601String(),
    updatedAt: document.updatedAt.toIso8601String(),
  );

  static LibraryDocument _rowOf(ScanDocument document) => LibraryDocument(
    place: _placeOf(document),
    json: jsonEncode(document.toJson(withText: false)),
    texts: [
      for (final page in document.pages)
        if (page.storedText case final text?)
          LibraryText(
            pageId: page.id,
            fullText: text.fullText,
            json: text.json,
          ),
    ],
  );

  static ScanDocument _documentFrom(LibraryDocument row) {
    final place = row.place;
    return ScanDocument.fromJson(
      {
        ...jsonDecode(row.json) as Map<String, dynamic>,
        'name': place.name,
        'groupId': place.groupId,
        'number': place.number,
        'updatedAt': place.updatedAt,
      },
      texts: {
        for (final text in row.texts)
          text.pageId: (fullText: text.fullText, json: text.json),
      },
    );
  }
}
