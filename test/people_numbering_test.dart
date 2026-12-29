// Reproduces the numbering bug: whoever was skipped as absent and scanned later gets the last
// number instead of their own, and everyone after them has the wrong number until then.
// See B-01 in docs/AUDIT.md.
import 'dart:convert';
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/camera/captured_page.dart';
import 'package:coba_aplikasi_flutter/features/groups/people_export.dart';
import 'package:coba_aplikasi_flutter/features/groups/people_scan.dart';
import 'package:coba_aplikasi_flutter/models/doc_group.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/library/json_library_store.dart';
import 'package:coba_aplikasi_flutter/services/page_direction.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/stores.dart';

/// Thumbnails are not needed here, so every call into Rust may fail.
class _NoRust implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

void main() => forEachStore(() {
  late Directory dir;
  late FileService files;
  late DocGroup paper;
  var photos = 0;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockRust(_NoRust());
  });

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('people_numbering');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    PageDirection.readTurns = (_) async => null;
    files = FileService();
    paper = await files.createGroup('Dokumen 1');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<GroupTree> tree() async =>
      GroupTree(await files.loadGroups(), await files.loadDocuments());

  Future<void> list(List<String> names) => files.saveNames(paper.id, names);

  /// One visit to the camera. Each step scans or skips whoever the app says is next, or first
  /// chooses the person named in it: "scan", "skip", "scan Bella", "skip Bella".
  Future<void> visit(List<String> steps) async {
    final people = PeopleScan(files, await tree(), paper.id);
    for (final step in steps) {
      final [action, ...name] = step.split(' ');
      if (name.isNotEmpty) people.choose(people.personNamed(name.join(' ')));
      if (action == 'skip') {
        people.markAbsent();
      } else {
        final folder = Directory(p.join(dir.path, 'scan_session'))
          ..createSync(recursive: true);
        final path = p.join(folder.path, 'scan_page_${photos++}.jpg');
        File(path).writeAsBytesSync(_pixel);
        people.finishCurrent(Future.value([CapturedPage(path, null)]));
      }
      await people.done;
    }
    expect(people.failed, isEmpty);
    people.dispose();
  }

  /// Deletes the scan of someone from the group screen.
  Future<void> delete(String name) async {
    final document = (await files.loadDocuments()).firstWhere(
      (doc) => doc.name == name,
    );
    await files.removeDocument(document.id);
  }

  Future<List<String>> exported() async => [
    for (final folder in pdfFolders(await tree(), paper.id))
      for (final person in folder.people) person.label,
  ];

  Future<List<String>> shown() async => [
    for (final person in (await tree()).peopleIn(paper.id)) person.name,
  ];

  group('someone who was skipped', () {
    test('gets their own number when scanned after everyone else', () async {
      await list(['Aditya', 'Bella', 'Citra', 'Dimas']);
      await visit(['scan', 'skip', 'scan', 'scan']);
      await visit(['scan Bella']);
      expect(await exported(), [
        '1. Aditya',
        '2. Bella',
        '3. Citra',
        '4. Dimas',
      ]);
    });

    test('leaves a gap, so nobody else moves when they come', () async {
      await list(['Aditya', 'Bella', 'Citra', 'Dimas']);
      await visit(['scan', 'skip', 'scan', 'scan']);
      expect(await exported(), ['1. Aditya', '3. Citra', '4. Dimas']);
    });

    test(
      'gets their own number, also with several of them in any order',
      () async {
        await list(['Aditya', 'Bella', 'Citra', 'Dimas', 'Eka']);
        await visit(['scan', 'skip', 'skip', 'scan', 'skip']);
        await visit(['scan Eka', 'scan Citra']);
        expect(await exported(), [
          '1. Aditya',
          '3. Citra',
          '4. Dimas',
          '5. Eka',
        ]);
        await visit(['scan Bella']);
        expect(await exported(), [
          '1. Aditya',
          '2. Bella',
          '3. Citra',
          '4. Dimas',
          '5. Eka',
        ]);
      },
    );

    test(
      'is still first when the first on the list comes last of all',
      () async {
        await list(['Aditya', 'Bella', 'Citra']);
        await visit(['skip', 'scan', 'scan']);
        await visit(['scan Aditya']);
        expect(await exported(), ['1. Aditya', '2. Bella', '3. Citra']);
      },
    );

    test(
      'does not take a number from someone who is not on the list',
      () async {
        await list(['Aditya', 'Bella']);
        await visit(['scan', 'skip', 'scan Tamu']);
        expect(await exported(), ['1. Aditya', '3. Tamu']);
        await visit(['scan Bella']);
        expect(await exported(), ['1. Aditya', '2. Bella', '3. Tamu']);
      },
    );

    test('is not mixed up with someone of the same name', () async {
      await list(['Budi', 'Citra', 'Budi']);
      await visit(['skip', 'scan', 'scan']);
      expect(await exported(), ['2. Citra', '3. Budi']);
      expect(
        [
          for (final person in (await tree()).peopleIn(paper.id))
            (person.name, person.isAbsent),
        ],
        [('Budi', true), ('Citra', false), ('Budi', false)],
      );
    });
  });

  group('someone who is scanned again', () {
    test('keeps their number after deleting and scanning twice', () async {
      await list(['Aditya', 'Bella', 'Citra']);
      await visit(['scan', 'scan', 'scan']);
      for (var i = 0; i < 2; i++) {
        await delete('Bella');
        await visit(['scan Bella']);
        expect(await exported(), ['1. Aditya', '2. Bella', '3. Citra']);
      }
    });

    test('keeps their place and number in a group without a list', () async {
      await visit(['scan Aditya', 'scan Bella', 'scan Citra']);
      await delete('Aditya');
      expect(await shown(), ['Aditya', 'Bella', 'Citra']);
      expect(await exported(), ['2. Bella', '3. Citra']);
      await visit(['scan Aditya']);
      expect(await shown(), ['Aditya', 'Bella', 'Citra']);
      expect(await exported(), ['1. Aditya', '2. Bella', '3. Citra']);
    });

    // This one passes already and has to stay that way.
    test('keeps their number when sheets are added twice', () async {
      await list(['Aditya', 'Bella', 'Citra']);
      await visit(['scan', 'scan', 'scan']);
      await visit(['scan Aditya']);
      await visit(['scan Aditya']);
      expect(await exported(), ['1. Aditya', '2. Bella', '3. Citra']);
      final documents = await files.loadDocuments();
      expect(documents, hasLength(3));
      expect(documents.firstWhere((doc) => doc.name == 'Aditya').pageCount, 3);
    });
  });

  group('changing the list', () {
    setUp(() async {
      await list(['Aditya', 'Bella', 'Citra']);
      await visit(['scan', 'skip', 'scan', 'scan Tamu', 'scan Umi']);
    });

    test('moves only those after a name that is put in between', () async {
      await list(['Aditya', 'Bagas', 'Bella', 'Citra']);
      expect(await exported(), ['1. Aditya', '4. Citra', '5. Tamu', '6. Umi']);
      expect(
        [
          for (final person in (await tree()).peopleIn(paper.id))
            if (person.isAbsent) person.name,
        ],
        ['Bella'],
      );
    });

    test('moves nobody when a name at the end goes', () async {
      await list(['Aditya', 'Bella']);
      expect(await exported(), ['1. Aditya', '3. Citra', '4. Tamu', '5. Umi']);
    });

    test('moves nobody when the whole list goes', () async {
      await list([]);
      expect(await exported(), ['1. Aditya', '3. Citra', '4. Tamu', '5. Umi']);
    });

    test('gives a guest who gets on the list their place there', () async {
      await list(['Aditya', 'Bella', 'Citra', 'Umi']);
      expect(await exported(), ['1. Aditya', '3. Citra', '4. Umi', '5. Tamu']);
    });

    test('leaves everyone in place when a name is corrected', () async {
      await list(['Aditya', 'Bella', 'Citra Dewi']);
      expect(await exported(), [
        '1. Aditya',
        '3. Citra Dewi',
        '4. Tamu',
        '5. Umi',
      ]);
    });
  });

  test('renaming someone moves nobody', () async {
    await visit(['scan A', 'scan B', 'scan C']);
    final b = (await files.loadDocuments()).firstWhere((d) => d.name == 'B');
    await files.renamePerson(b, from: 'B', to: 'Budi');
    expect(await exported(), ['1. A', '2. Budi', '3. C']);
  });

  test('of two people with one name only the chosen one is renamed', () async {
    await list(['Budi', 'Citra', 'Budi']);
    await visit(['scan', 'scan', 'scan']);
    final last = (await tree()).peopleIn(paper.id).last.document!;
    await files.renamePerson(last, from: 'Budi', to: 'Budi Santoso');
    expect(await exported(), ['1. Budi', '2. Citra', '3. Budi Santoso']);
    expect((await tree()).listOwner(paper.id)!.names, [
      'Budi',
      'Citra',
      'Budi Santoso',
    ]);
  });

  test('moving someone out leaves the others their numbers', () async {
    final other = await files.createGroup('Dokumen 2');
    await visit(['scan A', 'scan B', 'scan C']);
    final a = (await files.loadDocuments()).firstWhere((d) => d.name == 'A');
    await files.moveToGroup({a.id}, other.id);
    expect(await exported(), ['2. B', '3. C']);
    await files.moveToGroup({a.id}, paper.id);
    expect(await exported(), ['2. B', '3. C', '4. A']);
  });

  test('a second person of the same name keeps their number', () async {
    await list(['A', 'B', 'C']);
    await visit(['scan A']);
    final people = PeopleScan(files, await tree(), paper.id)
      ..choose(ScanPerson('A'));
    final path = p.join(dir.path, 'second.jpg');
    File(path).writeAsBytesSync(_pixel);
    people.finishCurrent(Future.value([CapturedPage(path, null)]));
    await people.done;
    people.dispose();
    expect(await exported(), ['1. A', '4. A']);
    final first = (await files.loadDocuments()).firstWhere(
      (doc) => doc.number == 1,
    );
    await files.removeDocument(first.id);
    expect(await exported(), ['4. A']);
    await visit(['scan A']);
    expect(await exported(), ['1. A', '4. A']);
  });

  test('someone whose name is added to the list takes that place', () async {
    await list(['A', 'B']);
    await visit(['scan A', 'scan B', 'scan Tamu']);
    expect(await exported(), ['1. A', '2. B', '3. Tamu']);
    await list(['A', 'Tamu', 'B', 'C']);
    expect(await exported(), ['1. A', '2. Tamu', '3. B']);
  });

  test('someone renamed to a free name on the list takes that place', () async {
    await list(['A', 'B', 'C']);
    await visit(['scan A', 'scan Orang 9']);
    final guest = (await files.loadDocuments()).firstWhere(
      (doc) => doc.name == 'Orang 9',
    );
    await files.renamePerson(guest, from: 'Orang 9', to: 'B');
    expect(await exported(), ['1. A', '2. B']);
  });

  test('a group from before gets its numbers once', () async {
    await visit(['scan A', 'scan B', 'scan C']);
    await delete('C');
    // As it was saved by 2.2.0: no numbers, and plain names for people without a scan.
    final folder = p.join(dir.path, 'DocScanner');
    final asSaved = JsonLibraryStore(folder, onRepair: fail);
    await asSaved.replace(
      documents: await files.loadDocuments(),
      groups: await files.loadGroups(),
    );
    final database = File(p.join(folder, 'library.db'));
    if (database.existsSync()) {
      await realRust.crateApiLibraryApiLibraryDiscard(path: database.path);
    }
    FileService.forgetStores();
    for (final name in ['documents.json', 'groups.json']) {
      final file = File(p.join(folder, name));
      final entries = jsonDecode(file.readAsStringSync()) as List<dynamic>;
      for (final entry in entries.cast<Map<String, dynamic>>()) {
        entry.remove('number');
        if (entry['kept'] != null) entry['kept'] = ['C'];
      }
      file.writeAsStringSync(jsonEncode(entries));
    }
    await files.repairNumbers();
    await delete('A');
    expect(await exported(), ['2. B']);
    expect(await shown(), ['A', 'B', 'C']);
    await visit(['scan C', 'scan A']);
    expect(await exported(), ['1. A', '2. B', '3. C']);
  });
});
