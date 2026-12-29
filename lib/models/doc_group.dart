import 'dart:collection';

import 'package:flutter/foundation.dart' show listEquals;

import 'scan_document.dart';

/// Someone in a group by name and by their number there. The number tells people with the same
/// name apart. It is null when it was never written down.
typedef PersonKey = ({String name, int? number});

/// A folder in the library. It holds documents ([ScanDocument.groupId]) and other groups.
class DocGroup {
  final String id;
  String name;

  /// Null for a group that lies on the home screen.
  String? parentId;

  /// Names of the people expected in this group and in every group inside it.
  List<String> names;

  /// The people on the list who handed in nothing here.
  List<PersonKey> absent;

  /// People who are on no list and whose scan was deleted. They stay in the group.
  List<PersonKey> kept;
  final DateTime createdAt;

  /// False for a group from before people kept their number when an earlier one was renamed.
  bool isNumbered;

  DocGroup({
    required this.id,
    required this.name,
    this.parentId,
    List<String>? names,
    List<PersonKey>? absent,
    List<PersonKey>? kept,
    DateTime? createdAt,
    this.isNumbered = true,
  }) : names = names ?? [],
       absent = absent ?? [],
       kept = kept ?? [],
       createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (parentId != null) 'parentId': parentId,
    if (names.isNotEmpty) 'names': names,
    if (absent.isNotEmpty) 'absent': absent.map(_keyToJson).toList(),
    if (kept.isNotEmpty) 'kept': kept.map(_keyToJson).toList(),
    'createdAt': createdAt.toIso8601String(),
    if (isNumbered) 'isNumbered': true,
  };

  factory DocGroup.fromJson(Map<String, dynamic> json) => DocGroup(
    id: json['id'] as String,
    name: json['name'] as String? ?? 'Grup',
    parentId: json['parentId'] as String?,
    names: (json['names'] as List<dynamic>?)?.whereType<String>().toList(),
    absent: _keysFrom(json['absent']),
    kept: _keysFrom(json['kept']),
    createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
    isNumbered: json['isNumbered'] == true,
  );

  static Object _keyToJson(PersonKey person) => {
    'name': person.name,
    'number': ?person.number,
  };

  /// Before people had a number of their own, this was a list of plain names.
  static List<PersonKey> _keysFrom(Object? json) => [
    for (final entry in json as List<dynamic>? ?? const [])
      if (entry case final String name)
        (name: name, number: null)
      else if (entry case {'name': final String name})
        (name: name, number: entry['number'] as int?),
  ];
}

/// Someone in a group: on its list of names, scanned, or both.
///
/// [number] is theirs for good: it does not depend on who else was scanned, or when.
typedef Person = ({
  int number,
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

  int countDocuments(String id) => withDescendants(
    id,
  ).fold(0, (sum, group) => sum + (_documents[group]?.length ?? 0));

  /// From the home screen down to [id] itself.
  List<DocGroup> pathTo(String? id) {
    final path = <DocGroup>[];
    for (
      var group = _byId[id];
      group != null && !path.contains(group);
      group = _byId[group.parentId]
    ) {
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

  /// The names expected in [id]. None in a group that holds groups, because the list is meant for
  /// the groups inside.
  List<String> namesFor(String id) =>
      inside(id).isEmpty ? listOwner(id)?.names ?? const [] : const [];

  /// The people of [id] by number.
  ///
  /// Everyone on the list has the number of their place on it, scanned or not. Others who were
  /// scanned, or whose scan was deleted, come after the list and keep the number they were given
  /// first.
  List<Person> peopleIn(String id) {
    final group = _byId[id];
    final expected = namesFor(id);
    final plain = [for (final name in expected) _plain(name)];

    // Whoever has the number of a place on the list belongs there. Others without a number of their
    // own go by name.
    final onList = List<ScanDocument?>.filled(expected.length, null);
    final others = <ScanDocument>[];
    for (final document in documentsIn(id)) {
      final place = (document.number ?? 0) - 1;
      final isTheirs =
          place >= 0 &&
          place < expected.length &&
          onList[place] == null &&
          plain[place] == _plain(document.name);
      if (isTheirs) {
        onList[place] = document;
      } else {
        others.add(document);
      }
    }
    final free = <String, Queue<int>>{};
    for (final (place, name) in plain.indexed) {
      if (onList[place] == null) (free[name] ??= Queue()).add(place);
    }
    final extras = <ScanDocument>[];
    for (final document in others) {
      final hasOwn = (document.number ?? 0) > expected.length;
      final places = hasOwn ? null : free[_plain(document.name)];
      if (places != null && places.isNotEmpty) {
        onList[places.removeFirst()] = document;
      } else {
        extras.add(document);
      }
    }

    final absent = <String, Set<int?>>{};
    for (final person in group?.absent ?? const <PersonKey>[]) {
      (absent[_plain(person.name)] ??= {}).add(person.number);
    }
    return [
      for (final (place, name) in expected.indexed)
        (
          number: place + 1,
          name: name,
          document: onList[place],
          isListed: true,
          isAbsent:
              onList[place] == null &&
              switch (absent[plain[place]]) {
                null => false,
                final numbers =>
                  numbers.contains(null) || numbers.contains(place + 1),
              },
        ),
      ..._peopleAfterList(plain, extras, group?.kept ?? const []),
    ];
  }

  /// People who are not on the list. Whoever has no number yet, or one that belongs to someone
  /// else, gets the next one after all others.
  static List<Person> _peopleAfterList(
    List<String> listed,
    List<ScanDocument> documents,
    List<PersonKey> kept,
  ) {
    final onList = listed.toSet();
    final waiting = [
      for (final person in kept)
        if (!onList.contains(_plain(person.name))) person,
    ];
    final entries = <({int? number, String name, ScanDocument? document})>[];
    for (final document in documents) {
      final name = _plain(document.name);
      // Someone who comes back takes their old place again.
      final before = waiting.indexWhere(
        (person) =>
            _plain(person.name) == name &&
            (document.number == null ||
                person.number == null ||
                person.number == document.number),
      );
      final number =
          document.number ?? (before < 0 ? null : waiting[before].number);
      if (before >= 0) waiting.removeAt(before);
      entries.add((number: number, name: document.name, document: document));
    }
    for (final person in waiting) {
      entries.add((number: person.number, name: person.name, document: null));
    }

    final taken = <int>{};
    final people = <Person>[];
    final unnumbered = <({int? number, String name, ScanDocument? document})>[];
    void add(int number, String name, ScanDocument? document) => people.add((
      number: number,
      name: name,
      document: document,
      isListed: false,
      isAbsent: false,
    ));
    for (final entry in entries) {
      final number = entry.number;
      if (number != null && number > listed.length && taken.add(number)) {
        add(number, entry.name, entry.document);
      } else {
        unnumbered.add(entry);
      }
    }
    var last = taken.fold(listed.length, (a, b) => a > b ? a : b);
    for (final entry in unnumbered) {
      add(++last, entry.name, entry.document);
    }
    return people..sort((a, b) => a.number.compareTo(b.number));
  }

  /// Writes the numbers of the people in [id] down, so that they stay when someone else comes or
  /// goes. Returns whether that changed anything.
  bool keepNumbers(String id) {
    var changed = false;
    final kept = <PersonKey>[];
    for (final person in peopleIn(id)) {
      final document = person.document;
      if (document == null) {
        if (!person.isListed) {
          kept.add((name: person.name, number: person.number));
        }
      } else if (document.number != person.number) {
        document.number = person.number;
        changed = true;
      }
    }
    final group = _byId[id]!;
    if (!listEquals(group.kept, kept)) {
      group.kept = kept;
      changed = true;
    }
    return changed;
  }

  /// Moves the people of [id] to their places on a new list, by the place they had on
  /// the old one. Whoever is on no list any more keeps their number if it is still free.
  void followList(String id, List<String> before, List<String> after) {
    final places = <String, List<int>>{};
    for (final (i, name) in after.indexed) {
      (places[_plain(name)] ??= []).add(i + 1);
    }
    final seen = <String, int>{};
    final moved = <int, int>{};
    for (final (i, name) in before.indexed) {
      final plain = _plain(name);
      final nth = seen.update(plain, (n) => n + 1, ifAbsent: () => 0);
      final now = places[plain];
      if (now != null && nth < now.length) moved[i + 1] = now[nth];
    }

    final group = _byId[id]!;
    final documents = documentsIn(id);
    // People after the old list stay in their order after the new one.
    final first = [
      for (final number in [
        for (final document in documents) document.number,
        for (final person in group.kept) person.number,
      ])
        if (number != null && number > before.length) number,
    ].fold<int?>(null, (a, b) => a == null || b < a ? b : a);
    final shift = first == null || first > after.length
        ? 0
        : after.length + 1 - first;
    int? next(int? number) {
      if (number == null) return null;
      if (number > before.length) return number + shift;
      return moved[number] ?? (number > after.length ? number : null);
    }

    // Someone after the old list whose name was added takes the new place.
    final added = {
      for (final MapEntry(key: name, value: now) in places.entries)
        if (now.length > (seen[name] ?? 0)) name,
    };
    for (final document in documents) {
      final wasAfter = (document.number ?? 0) > before.length;
      document.number = wasAfter && added.contains(_plain(document.name))
          ? null
          : next(document.number);
    }
    group
      ..kept = [
        for (final person in group.kept)
          (name: person.name, number: next(person.number)),
      ]
      ..absent = [
        for (final person in group.absent)
          if (person.number == null)
            person
          else if (moved[person.number] case final number?)
            (name: person.name, number: number),
      ];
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
  final headed = rows.first.indexWhere(
    (cell) => _heading.hasMatch(cell.trim()),
  );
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
