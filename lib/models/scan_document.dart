import 'dart:io';
import 'scan_page.dart';

/// Supported smart document categories shown on HomeScreen filter pills.
class DocumentCategories {
  DocumentCategories._();

  static const String all = 'Semua';
  static const String document = 'Dokumen';
  static const String pdf = 'PDF';
  static const String idCard = 'KTP & ID';
  static const String receipt = 'Nota';

  /// Tag of an A4 sheet with both sides of a card, which is upright unlike a single card.
  static const String idCardSheetTag = 'KTP 2 Sisi';

  static const List<String> filterOrder = [all, document, pdf, idCard, receipt];
}

/// Represents a multi-page scanned document saved by a LibraryStore (schemaVersion: 2).
/// Supports dynamic multi-tags (`tags`), biometric lock (`isLocked`), and cached on-disk metrics
/// so 120Hz library scrolling performs zero disk I/O.
class ScanDocument {
  static const int currentSchemaVersion = 2;

  final int schemaVersion;
  final String id;
  String name;
  final String folderPath;
  String category;

  /// The [DocGroup] this lies in; null on the home screen.
  String? groupId;

  /// The number of this person in the group; see [GroupTree.peopleIn].
  int? number;
  final List<String> tags;
  bool isLocked;
  bool hasOcr;
  bool hasSignature;
  String? pdfPath;
  String? thumbnailPath;
  final DateTime createdAt;
  DateTime updatedAt;
  final List<ScanPage> pages;

  int? _cachedApproxBytes;
  String? _cachedDisplayThumbnail;
  bool _thumbResolved = false;

  ScanDocument({
    this.schemaVersion = currentSchemaVersion,
    required this.id,
    required this.name,
    required this.folderPath,
    this.category = DocumentCategories.document,
    this.groupId,
    this.number,
    List<String>? tags,
    String? smartTag,
    this.isLocked = false,
    bool? hasOcr,
    bool? hasSignature,
    this.pdfPath,
    this.thumbnailPath,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<ScanPage>? pages,
  }) : tags = _normalizeTags(tags, smartTag),
       pages = pages ?? [],
       createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now(),
       hasOcr = hasOcr ?? false,
       hasSignature = hasSignature ?? false {
    syncMetadataFlags();
  }

  static List<String> _normalizeTags(List<String>? rawTags, String? legacyTag) {
    final result = <String>[];
    final seen = <String>{};
    void addIfValid(String? raw) {
      if (raw == null) return;
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      final key = trimmed.toLowerCase();
      if (seen.add(key)) {
        result.add(trimmed);
      }
    }

    if (rawTags != null) {
      for (final t in rawTags) {
        addIfValid(t);
      }
    }
    addIfValid(legacyTag);
    return result;
  }

  /// Backward-compatible primary tag getter (returns first tag in [tags], or null).
  String? get smartTag => tags.isEmpty ? null : tags.first;

  /// Backward-compatible setter syncing legacy callers with [tags].
  set smartTag(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      tags.clear();
    } else if (tags.isEmpty) {
      tags.add(trimmed);
    } else if (!hasTag(trimmed)) {
      tags[0] = trimmed;
    }
  }

  bool hasTag(String tag) {
    final q = tag.trim().toLowerCase();
    return q.isNotEmpty && tags.any((t) => t.toLowerCase() == q);
  }

  void addTag(String tag) {
    final trimmed = tag.trim();
    if (trimmed.isEmpty || hasTag(trimmed)) return;
    tags.add(trimmed);
  }

  void removeTag(String tag) {
    final q = tag.trim().toLowerCase();
    tags.removeWhere((t) => t.toLowerCase() == q);
  }

  /// Which pages the user should look at again, such as "lembar 2 cek tepi".
  List<String> get issueNotes {
    final issues = <String, List<int>>{};
    for (final (i, page) in pages.indexed) {
      if (page.issue case final issue?) (issues[issue] ??= []).add(i + 1);
    }
    return [
      for (final MapEntry(key: issue, value: numbers) in issues.entries)
        'lembar ${numbers.join(' dan ')} ${issue.toLowerCase()}',
    ];
  }

  int get pageCount => pages.length;

  void invalidateDiskCache() {
    _cachedApproxBytes = null;
    _cachedDisplayThumbnail = null;
    _thumbResolved = false;
  }

  String? get displayThumbnail {
    if (_thumbResolved) return _cachedDisplayThumbnail;
    _thumbResolved = true;
    if (thumbnailPath != null && File(thumbnailPath!).existsSync()) {
      _cachedDisplayThumbnail = thumbnailPath;
      return _cachedDisplayThumbnail;
    }
    final first = pages.firstOrNull;
    if (first == null) {
      _cachedDisplayThumbnail = null;
      return null;
    }
    if (first.thumbnailPath != null &&
        File(first.thumbnailPath!).existsSync()) {
      _cachedDisplayThumbnail = first.thumbnailPath;
      return _cachedDisplayThumbnail;
    }
    _cachedDisplayThumbnail = File(first.recipe.sourcePath).existsSync()
        ? first.recipe.sourcePath
        : null;
    return _cachedDisplayThumbnail;
  }

  /// Concatenates all cached OCR text across pages for instant full-text search on HomeScreen.
  String get searchableOcrText {
    if (pages.isEmpty) return '';
    return pages.map((p) => p.ocrText).where((t) => t.isNotEmpty).join('\n');
  }

  /// Computes total on-disk bytes once and caches it in memory for jank-free 120Hz scrolling.
  int computeApproxBytes() {
    if (_cachedApproxBytes != null) return _cachedApproxBytes!;
    int total = 0;
    if (pdfPath != null) {
      try {
        final f = File(pdfPath!);
        if (f.existsSync()) {
          _cachedApproxBytes = f.lengthSync();
          return _cachedApproxBytes!;
        }
      } catch (_) {}
    }
    for (final page in pages) {
      try {
        final f = File(page.imagePath);
        if (f.existsSync()) {
          total += f.lengthSync();
        }
      } catch (_) {}
    }
    _cachedApproxBytes = total;
    return total;
  }

  void syncMetadataFlags() {
    hasOcr = pages.any((p) => p.ocrText.trim().isNotEmpty);
    hasSignature = pages.any((p) => p.recipe.signatures.isNotEmpty);
    for (int i = 0; i < pages.length; i++) {
      pages[i].orderIndex = i;
    }
    invalidateDiskCache();
  }

  void addPage(ScanPage page) {
    pages.add(page);
    syncMetadataFlags();
    updatedAt = DateTime.now();
  }

  void removePage(int index) {
    if (index >= 0 && index < pages.length) {
      pages.removeAt(index);
      syncMetadataFlags();
      updatedAt = DateTime.now();
    }
  }

  void reorderPage(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= pages.length) return;
    int target = newIndex;
    if (target > oldIndex) target--;
    target = target.clamp(0, pages.length - 1);
    final page = pages.removeAt(oldIndex);
    pages.insert(target, page);
    syncMetadataFlags();
    updatedAt = DateTime.now();
  }

  Map<String, dynamic> toJson({bool withText = true}) {
    syncMetadataFlags();
    return {
      'schemaVersion': currentSchemaVersion,
      'id': id,
      'name': name,
      'folderPath': folderPath,
      'category': category,
      if (groupId != null) 'groupId': groupId,
      if (groupId != null && number != null) 'number': number,
      'tags': List<String>.from(tags),
      'smartTag': smartTag,
      'isLocked': isLocked,
      'hasOcr': hasOcr,
      'hasSignature': hasSignature,
      'pdfPath': pdfPath,
      'thumbnailPath': thumbnailPath,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'pages': [for (final page in pages) page.toJson(withText: withText)],
    };
  }

  /// Deserializes v2 ScanDocument and deterministically migrates legacy v1 entries without data loss.
  /// [texts] has the recognized text by page, where it was saved on its own.
  factory ScanDocument.fromJson(
    Map<String, dynamic> json, {
    Map<String, StoredText> texts = const {},
  }) {
    final pages = [
      for (final page
          in (json['pages'] as List<dynamic>? ?? const [])
              .cast<Map<String, dynamic>>())
        ScanPage.fromJson(page, text: texts[page['id']]),
    ];
    final pdfPath = json['pdfPath'] as String?;
    final rawCategory = json['category'] as String?;
    final migratedCategory = (rawCategory != null && rawCategory.isNotEmpty)
        ? rawCategory
        : (pdfPath != null && pdfPath.isNotEmpty
              ? DocumentCategories.pdf
              : DocumentCategories.document);

    final rawTags = (json['tags'] as List<dynamic>?)
        ?.whereType<String>()
        .toList();

    final hasOcrFlag =
        (json['hasOcr'] as bool?) ??
        pages.any((p) => p.ocrText.trim().isNotEmpty);
    final hasSigFlag =
        (json['hasSignature'] as bool?) ??
        pages.any((p) => p.recipe.signatures.isNotEmpty);

    return ScanDocument(
      schemaVersion:
          (json['schemaVersion'] as num?)?.toInt() ?? currentSchemaVersion,
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Dokumen',
      folderPath: json['folderPath'] as String? ?? '',
      category: migratedCategory,
      groupId: json['groupId'] as String?,
      number: (json['number'] as num?)?.toInt(),
      tags: rawTags,
      smartTag: rawTags == null ? json['smartTag'] as String? : null,
      isLocked: (json['isLocked'] as bool?) ?? false,
      hasOcr: hasOcrFlag,
      hasSignature: hasSigFlag,
      pdfPath: pdfPath,
      thumbnailPath: json['thumbnailPath'] as String?,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
          : DateTime.now(),
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'] as String) ?? DateTime.now()
          : DateTime.now(),
      pages: pages,
    );
  }
}
