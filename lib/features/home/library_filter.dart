import '../../models/doc_group.dart';
import '../../models/scan_document.dart';

enum DocumentSortBy { date, name, size }

extension DocumentSortByExt on DocumentSortBy {
  String get label {
    switch (this) {
      case DocumentSortBy.date:
        return 'Tanggal';
      case DocumentSortBy.name:
        return 'Nama';
      case DocumentSortBy.size:
        return 'Ukuran';
    }
  }
}

/// Which documents of the library are shown, and in what order.
class LibraryFilter {
  String query = '';
  String category = DocumentCategories.all;
  String? tag;
  DocumentSortBy sortBy = DocumentSortBy.date;

  /// Whether the library is narrowed down. That looks inside the groups too; otherwise only the
  /// documents outside them are listed.
  bool get isActive =>
      query.trim().isNotEmpty ||
      category != DocumentCategories.all ||
      tag != null;

  /// Shows everything again, in the same order.
  void reset() {
    query = '';
    category = DocumentCategories.all;
    tag = null;
  }

  /// The documents to show out of [found], the ones that match [query].
  List<ScanDocument> visibleOf(List<ScanDocument> found, GroupTree groups) {
    final tag = this.tag;
    final visible = [
      for (final document in found)
        if ((isActive || !groups.holds(document)) &&
            isInCategory(document, category) &&
            (tag == null || document.hasTag(tag)))
          document,
    ];
    return visible..sort(switch (sortBy) {
      DocumentSortBy.date => (a, b) => b.updatedAt.compareTo(a.updatedAt),
      DocumentSortBy.name => (a, b) => a.name.toLowerCase().compareTo(
        b.name.toLowerCase(),
      ),
      DocumentSortBy.size => (a, b) => b.computeApproxBytes().compareTo(
        a.computeApproxBytes(),
      ),
    });
  }

  /// A document of any category that also has a PDF counts as one.
  static bool isInCategory(ScanDocument document, String category) =>
      switch (category) {
        DocumentCategories.all => true,
        DocumentCategories.pdf =>
          document.category == category ||
              (document.pdfPath?.isNotEmpty ?? false),
        _ => document.category == category,
      };
}
