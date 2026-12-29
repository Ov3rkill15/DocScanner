import '../../models/doc_group.dart';
import '../../models/scan_document.dart';

/// Where the documents and groups of the library are saved. What the names and numbers mean is up
/// to [GroupTree].
abstract class LibraryStore {
  /// All documents, the newest first.
  Future<List<ScanDocument>> documents();

  Future<ScanDocument?> document(String id);

  /// All documents, but only their id, name, group, number and dates can be relied on. Everything
  /// else may be missing, so these can be saved with [write] only as `places`.
  Future<List<ScanDocument>> places();

  Future<List<DocGroup>> groups();

  /// Saves everything that one action changes. Unknown [documents] and those in [onTop] go on top;
  /// the others stay where they are. Of [places] only what [places] promises is saved. [groups] are
  /// all groups, or null when none of them changed.
  Future<void> write({
    List<ScanDocument> documents = const [],
    Set<String> onTop = const {},
    List<ScanDocument> places = const [],
    Set<String> removed = const {},
    List<DocGroup>? groups,
  });

  /// Replaces all documents, all groups, or both.
  Future<void> replace({List<ScanDocument>? documents, List<DocGroup>? groups});
}

/// Is told about a repair that the user should know of.
typedef OnRepair = void Function(String notice);
