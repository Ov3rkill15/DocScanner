import 'scan_document.dart';

/// A folder in the library. It holds documents ([ScanDocument.groupId]) and other groups.
class DocGroup {
  final String id;
  String name;

  /// Null for a group that lies on the home screen.
  String? parentId;

  /// Names of the people expected in this group and in every group inside it.
  List<String> names;

  /// Names of the people on the list who handed in nothing here.
  List<String> absent;

  /// Names of people who are on no list and whose scan was deleted. They stay in the group.
  List<String> kept;
  final DateTime createdAt;

  /// False for a group from before people kept their number when an earlier one was renamed.
  bool isNumbered;

  DocGroup({
    required this.id,
    required this.name,
    this.parentId,
    List<String>? names,
    List<String>? absent,
    List<String>? kept,
    DateTime? createdAt,
    this.isNumbered = true,
  })  : names = names ?? [],
        absent = absent ?? [],
        kept = kept ?? [],
        createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (parentId != null) 'parentId': parentId,
        if (names.isNotEmpty) 'names': names,
        if (absent.isNotEmpty) 'absent': absent,
        if (kept.isNotEmpty) 'kept': kept,
        'createdAt': createdAt.toIso8601String(),
        if (isNumbered) 'isNumbered': true,
      };

  factory DocGroup.fromJson(Map<String, dynamic> json) => DocGroup(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Grup',
        parentId: json['parentId'] as String?,
        names: (json['names'] as List<dynamic>?)?.whereType<String>().toList(),
        absent:
            (json['absent'] as List<dynamic>?)?.whereType<String>().toList(),
        kept: (json['kept'] as List<dynamic>?)?.whereType<String>().toList(),
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
        isNumbered: json['isNumbered'] == true,
      );
}

/// Someone in a group: on its list of names, scanned, or both.
typedef Person = ({
  String name,
  ScanDocument? document,
  bool isListed,
  bool isAbsent,
});

/// All groups with the documents in them.
class GroupTree {
  final List<DocGroup> groups;
  final Map<String, DocGroup> _byId;
  final Map<String, List<ScanDocument>> _documents = {};

  GroupTree(this.groups, List<ScanDocument> documents)
      : _byId = {for (final group in groups) group.id: group} {
    for (final document in documents) {
      if (_byId.containsKey(document.groupId)) {
        (_documents[document.groupId!] ??= []).add(document);
      }
    }
  }

  DocGroup? operator [](String? id) => _byId[id];

  /// A document whose group is gone counts as lying on the home screen, so it is never lost.
  bool holds(ScanDocument document) => _byId.containsKey(document.groupId);

  /// The groups directly inside [id], or those on the home screen for null.
  List<DocGroup> inside(String? id) => [
        for (final group in groups)
          if (group.id != id && _parentOf(group) == id) group,
      ];

  /// The documents directly inside [id], in the order they were made.
  List<ScanDocument> documentsIn(String id) =>
      List.of(_documents[id] ?? const <ScanDocument>[])
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  /// [id] and every group below it.
  Set<String> withDescendants(String id) {
    final found = {id};
    final open = [id];
    while (open.isNotEmpty) {
      for (final group in inside(open.removeLast())) {
        if (found.add(group.id)) open.add(group.id);
      }
    }
    return found;
  }

  int countDocuments(String id) => withDescendants(id)
      .fold(0, (sum, group) => sum + (_documents[group]?.length ?? 0));

  /// From the home screen down to [id] itself.
  List<DocGroup> pathTo(String? id) {
    final path = <DocGroup>[];
    for (var group = _byId[id];
        group != null && !path.contains(group);
        group = _byId[group.parentId]) {
      path.insert(0, group);
    }
    return path;
  }

  /// The nearest group, from [id] upwards, that has a list of names.
  DocGroup? listOwner(String id) {
    for (final group in pathTo(id).reversed) {
      if (group.names.isNotEmpty) return group;
    }
    return null;
  }

  /// The people of [id]: first everyone on the list in its order, then the others who were
  /// scanned, and last those whose scan was deleted. A group that holds groups shows only its own documents, because the list is meant
  /// for the groups inside.
  List<Person> peopleIn(String id) {
    final left = documentsIn(id);
    final expected = inside(id).isEmpty
        ? listOwner(id)?.names ?? const <String>[]
        : const <String>[];
    final people = <Person>[];
    for (final name in expected) {
      final at = left.indexWhere((doc) => sameName(doc.name, name));
      final document = at < 0 ? null : left.removeAt(at);
      people.add((
        name: name,
        document: document,
        isListed: true,
        isAbsent: document == null &&
            _byId[id]!.absent.any((other) => sameName(other, name)),
      ));
    }
    for (final document in left) {
      people.add((
        name: document.name,
        document: document,
        isListed: false,
        isAbsent: false,
      ));
    }
    for (final name in _byId[id]?.kept ?? const <String>[]) {
      if (people.any((person) => sameName(person.name, name))) continue;
      people.add((
        name: name,
        document: null,
        isListed: false,
        isAbsent: false,
      ));
    }
    return people;
  }

  /// Who to scan next in [id]: the first person after the one scanned last who is still missing,
  /// or else the first one missing. Null when nobody on the list is left.
  Person? nextIn(String id) {
    final people = peopleIn(id).where((person) => person.isListed).toList();
    var last = -1;
    DateTime? newest;
    for (final (i, person) in people.indexed) {
      final made = person.document?.createdAt;
      if (made != null && (newest == null || !made.isBefore(newest))) {
        newest = made;
        last = i;
      }
    }
    for (final person in [...people.skip(last + 1), ...people.take(last + 1)]) {
      if (person.document == null && !person.isAbsent) return person;
    }
    return null;
  }

  /// How many pages most people in [id] have; null while that is not clear.
  int? usualPages(String id) {
    final counts = <int, int>{};
    final documents = documentsIn(id);
    for (final document in documents) {
      counts[document.pageCount] = (counts[document.pageCount] ?? 0) + 1;
    }
    for (final MapEntry(key: pages, value: people) in counts.entries) {
      if (people >= 3 && people * 2 > documents.length) return pages;
    }
    return null;
  }

  /// "Orang 01", "Orang 02" and so on, for people without a name. Of [scanned] people some may
  /// have been renamed since; they keep their number, so the next one goes on after them.
  static String unnamedAfter(Iterable<String> names, {int scanned = 0}) {
    final last = names
        .map((name) => _numberOf(name) ?? 0)
        .fold(scanned, (a, b) => a > b ? a : b);
    return _unnamed(last + 1);
  }

  /// The new names, by document id, of people in [id] whose number was already given to someone
  /// before them.
  Map<String, String> renumbered(String id) {
    final changed = <String, String>{};
    var last = 0;
    for (final (i, document) in documentsIn(id).indexed) {
      final number = _numberOf(document.name);
      if (number == null) continue;
      final isTaken = number <= i || number <= last;
      last = isTaken ? (last > i ? last : i) + 1 : number;
      if (isTaken) changed[document.id] = _unnamed(last);
    }
    return changed;
  }

  static int? _numberOf(String name) =>
      int.tryParse(RegExp(r'^Orang (\d+)$').firstMatch(name)?[1] ?? '');

  static String _unnamed(int number) => 'Orang ${'$number'.padLeft(2, '0')}';

  /// A group that points to a missing one, or to itself through others, lies on the home screen.
  String? _parentOf(DocGroup group) {
    final seen = {group.id};
    for (var up = _byId[group.parentId]; up != null; up = _byId[up.parentId]) {
      if (!seen.add(up.id)) return null;
    }
    return _byId[group.parentId]?.id;
  }

  static bool sameName(String a, String b) => _plain(a) == _plain(b);

  static String _plain(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

/// Reads names pasted from a chat or a spreadsheet, one person per line.
///
/// Numbering and bullets are dropped. Of the columns of a spreadsheet only the one with the names
/// is kept.
List<String> parseNames(String text) {
  final rows = [
    for (final line in text.split(RegExp(r'[\r\n]+')))
      if (line.trim().isNotEmpty) line.split('\t'),
  ];
  final column = _nameColumn(rows);
  final marker = RegExp(r'^\s*(?:\d+\s*[.):-]\s*|\d+\s+|[-*•·]\s*)+');
  final names = <String>[];
  for (final row in rows) {
    if (column >= row.length) continue;
    final name = row[column]
        .replaceFirst(marker, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (_letter.hasMatch(name)) names.add(name);
  }
  if (names.isNotEmpty && _heading.hasMatch(names.first)) names.removeAt(0);
  return names;
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _heading = RegExp(
  r'^(nama|name)( (lengkap|mahasiswa|siswa|peserta))?\s*:?$',
  caseSensitive: false,
);

/// The column under a heading like "Nama". Without one, the column with the most different texts,
/// since a class or a study programme repeats and a student number has no letters.
int _nameColumn(List<List<String>> rows) {
  if (rows.isEmpty) return 0;
  final headed =
      rows.first.indexWhere((cell) => _heading.hasMatch(cell.trim()));
  if (headed >= 0) return headed;
  final texts = <int, Set<String>>{};
  for (final row in rows) {
    for (final (i, cell) in row.indexed) {
      if (_letter.hasMatch(cell) && !cell.contains('@')) {
        (texts[i] ??= {}).add(cell.trim());
      }
    }
  }
  var column = 0;
  for (final MapEntry(key: i, value: found) in texts.entries) {
    final best = texts[column]?.length ?? 0;
    if (found.length > best || found.length == best && i < column) column = i;
  }
  return column;
}
