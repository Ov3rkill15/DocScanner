import 'dart:io';

import 'package:coba_aplikasi_flutter/config/app_theme.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_controller.dart';
import 'package:coba_aplikasi_flutter/features/groups/group_screen.dart';
import 'package:coba_aplikasi_flutter/features/home/home_screen.dart';
import 'package:coba_aplikasi_flutter/models/doc_group.dart';
import 'package:coba_aplikasi_flutter/models/recipe_extensions.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/stores.dart';

void main() => forEachStore(() {
  late Directory dir;
  late FileService files;
  late DocGroup asdos;
  late DocGroup kelas;
  late DocGroup first;
  late DocGroup second;

  ScanDocument scan(String id, String name, String? groupId, {int minute = 0}) {
    final image = p.join(dir.path, '$id.jpg');
    return ScanDocument(
      id: id,
      name: name,
      folderPath: p.join(dir.path, id),
      groupId: groupId,
      createdAt: DateTime(2026, 1, 1, 8, minute),
      pages: [
        for (var i = 0; i < 4; i++)
          ScanPage(
            id: '${id}_$i',
            imagePath: image,
            orderIndex: i,
            recipe: PageEditRecipeExt.defaultsForSource(image),
          ),
      ],
    );
  }

  Future<GroupTree> tree() async =>
      GroupTree(await files.loadGroups(), await files.loadDocuments());

  Future<Map<String, String>> namesById() async => {
    for (final doc in await files.loadDocuments()) doc.id: doc.name,
  };

  /// Asdos > Kelas A, with three names > two documents with two and one people scanned.
  Future<void> fill() async {
    asdos = await files.createGroup('Asdos');
    kelas = await files.createGroup('Kelas A', parentId: asdos.id);
    first = await files.createGroup('Dokumen 1', parentId: kelas.id);
    second = await files.createGroup('Dokumen 2', parentId: kelas.id);
    await files.saveNames(kelas.id, ['Aditya', 'Bella', 'Citra']);
    await files.saveDocuments([
      scan('a1', 'Aditya', first.id),
      scan('b1', ' bella', first.id, minute: 1),
      scan('b2', 'Bella', second.id),
      scan('lama', 'Nota lama', null),
    ]);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('groups_test');
    files = FileService(baseDirOverride: () async => dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'a deleted scan leaves the person in the group but not at home',
    () async {
      final group = await files.createGroup('Dokumen 1');
      await files.saveNames(group.id, ['Aditya']);
      await files.saveDocuments([
        scan('a', 'Aditya', group.id),
        scan('b', 'Orang 02', group.id, minute: 1),
        scan('c', 'Nota', null),
      ]);
      for (final id in ['a', 'b', 'c']) {
        Directory(p.join(dir.path, id)).createSync();
        await files.removeDocument(id);
        expect(Directory(p.join(dir.path, id)).existsSync(), isFalse);
      }
      final after = await tree();
      expect(await files.loadDocuments(), isEmpty);
      expect(
        [for (final person in after.peopleIn(group.id)) person.name],
        ['Aditya', 'Orang 02'],
      );
      expect(after[group.id]!.kept, [(name: 'Orang 02', number: 2)]);

      await files.forgetPerson(group.id, (name: 'orang 02', number: null));
      expect((await tree()).peopleIn(group.id).single.name, 'Aditya');
    },
  );

  group('pasted names', () {
    test('numbering, bullets and empty lines are dropped', () {
      expect(
        parseNames('1. Aditya  Nugroho\r\n\r\n2) Bella\n- Citra\n4 Dimas\n5\n'),
        ['Aditya Nugroho', 'Bella', 'Citra', 'Dimas'],
      );
    });

    test('from a spreadsheet only the column with names is kept', () {
      expect(
        parseNames(
          'No\tNIM\tNama Mahasiswa\tProdi\n'
          '1\t2101\tAditya\tTeknik Informatika\n'
          '2\t2102\tBella\tTeknik Informatika',
        ),
        ['Aditya', 'Bella'],
      );
      expect(
        parseNames(
          '1\tA2101\tAditya\tTeknik Informatika\ta@kampus.id\n'
          '2\t2102\tBella\tTeknik Informatika\tb@kampus.id',
        ),
        ['Aditya', 'Bella'],
      );
    });
  });

  test('a document keeps its group, and an old one lies outside groups', () {
    final saved = scan('x', 'X', 'grp').toJson();
    expect(ScanDocument.fromJson(saved).groupId, 'grp');
    expect(ScanDocument.fromJson(saved..remove('groupId')).groupId, isNull);
  });

  test('editing and saving a document leaves it in its group', () async {
    await fill();
    final a1 = (await files.loadDocuments()).firstWhere((d) => d.id == 'a1');
    a1.pages.first.issue = 'Buram';
    final editor = EditorController.fromDocument(
      a1,
      fileService: files,
      autoRenderPreviews: false,
    )..setDocumentMetadata(name: 'Aditya N');
    addTearDown(editor.dispose);
    await editor.persistToLibrary();
    final saved = (await files.loadDocuments()).firstWhere((d) => d.id == 'a1');
    expect((saved.name, saved.groupId), ('Aditya N', first.id));
    expect(saved.pages.first.issue, 'Buram', reason: 'nobody said it is fine');
    await editor.acceptCurrentPage();
    final accepted = (await files.loadDocuments()).firstWhere(
      (d) => d.id == 'a1',
    );
    expect(accepted.pages.first.issue, isNull);
  });

  test('people follow the list of the class', () async {
    await fill();
    final all = await tree();
    expect(all.listOwner(first.id)?.name, 'Kelas A');
    expect(
      [for (final p in all.peopleIn(first.id)) (p.name, p.document?.id)],
      [('Aditya', 'a1'), ('Bella', 'b1'), ('Citra', null)],
    );
    expect(all.countDocuments(asdos.id), 3);
    expect(all.nextIn(first.id)?.name, 'Citra');
    // Aditya was skipped, so the next one is after Bella.
    expect(all.nextIn(second.id)?.name, 'Citra');
    expect(all.peopleIn(kelas.id), isEmpty);
  });

  test('two people with the same name each get their own scan', () {
    final all = GroupTree(
      [
        DocGroup(id: 'g', name: 'G', names: ['Putri', 'Putri']),
      ],
      [scan('p1', 'Putri', 'g'), scan('p3', 'Tamu', 'g')],
    );
    expect(
      [for (final p in all.peopleIn('g')) (p.name, p.document?.id, p.isListed)],
      [('Putri', 'p1', true), ('Putri', null, true), ('Tamu', 'p3', false)],
    );
  });

  test('people without a list are numbered after the highest number', () {
    final all = GroupTree(
      [DocGroup(id: 'g', name: 'G')],
      [scan('1', 'Orang 01', 'g'), scan('7', 'Orang 07', 'g')],
    );
    expect(
      GroupTree.unnamedAfter(all.documentsIn('g').map((d) => d.name)),
      'Orang 08',
    );
    expect(
      GroupTree.unnamedAfter(['Orang 01', 'Orang 02', 'Alwan'], scanned: 3),
      'Orang 04',
    );
    expect(all.nextIn('g'), isNull);
  });

  test('numbers given twice before are repaired once', () async {
    final group = await files.createGroup('Kelas');
    await files.updateGroup(group.id, (saved) => saved.isNumbered = false);
    final names = ['Orang 01', 'Orang 02', 'Alwan', 'Orang 03', 'Orang 04'];
    await files.saveDocuments([
      for (final (i, name) in names.indexed) scan('${i + 1}', name, group.id),
    ]);
    Future<List<String>> saved() async => GroupTree(
      await files.loadGroups(),
      await files.loadDocuments(),
    ).documentsIn(group.id).map((d) => d.name).toList();

    await files.repairNumbers();
    expect(await saved(), [
      'Orang 01',
      'Orang 02',
      'Alwan',
      'Orang 04',
      'Orang 05',
    ]);

    // Later on the names are the user's own.
    final last = (await files.loadDocuments()).firstWhere((d) => d.id == '5');
    await files.renamePerson(last, from: last.name, to: 'Orang 01');
    await files.repairNumbers();
    expect((await saved()).last, 'Orang 01');
  });

  test('someone absent is skipped, and most people decide the usual count', () {
    final all = GroupTree(
      [
        DocGroup(
          id: 'g',
          name: 'G',
          names: ['A', 'B', 'C'],
          absent: [(name: 'b', number: null)],
        ),
      ],
      [
        scan('a', 'A', 'g'),
        scan('x', 'X', 'g'),
        scan('y', 'Y', 'g'),
        scan('z', 'Z', 'g')..pages.removeLast(),
      ],
    );
    expect(all.peopleIn('g')[1].isAbsent, isTrue);
    expect(all.nextIn('g')?.name, 'C');
    expect(all.usualPages('g'), 4);
  });

  test('groups that point to a missing one or in a circle stay reachable', () {
    final all = GroupTree(
      [
        DocGroup(id: 'lost', name: 'Lost', parentId: 'gone'),
        DocGroup(id: 'a', name: 'A', parentId: 'b'),
        DocGroup(id: 'b', name: 'B', parentId: 'a'),
      ],
      [scan('x', 'X', 'gone')],
    );
    expect(all.inside(null).map((g) => g.id), ['lost', 'a', 'b']);
    expect(all.withDescendants('a'), {'a'});
    expect(all.pathTo('a').length, 2);
    expect(all.holds(scan('x', 'X', 'gone')), isFalse);
  });

  group('renaming', () {
    test('a listed person changes in every document of the class', () async {
      await fill();
      final b1 = (await files.loadDocuments()).firstWhere((d) => d.id == 'b1');
      await files.renamePerson(b1, from: 'Bella', to: 'Bella Safitri');
      expect((await tree())[kelas.id]!.names, [
        'Aditya',
        'Bella Safitri',
        'Citra',
      ]);
      expect(await namesById(), {
        'a1': 'Aditya',
        'b1': 'Bella Safitri',
        'b2': 'Bella Safitri',
        'lama': 'Nota lama',
      });
    });

    test('to someone else on the list changes only that scan', () async {
      await fill();
      final b1 = (await files.loadDocuments()).firstWhere((d) => d.id == 'b1');
      await files.renamePerson(b1, from: 'Bella', to: 'Citra');
      expect((await tree())[kelas.id]!.names, ['Aditya', 'Bella', 'Citra']);
      expect((await namesById())['b1'], 'Citra');
      expect((await namesById())['b2'], 'Bella');
    });

    test('in the list keeps the scans matched, sorting changes none', () async {
      await fill();
      await files.saveNames(kelas.id, ['Aditya N', 'Bella', 'Citra']);
      expect((await namesById())['a1'], 'Aditya N');
      final before = await namesById();
      await files.saveNames(kelas.id, ['Citra', 'Bella', 'Aditya N']);
      expect(await namesById(), before);
    });
  });

  group('deleting a group', () {
    test('can keep what is inside', () async {
      await fill();
      await files.dissolveGroup(kelas.id);
      final all = await tree();
      expect(all.inside(asdos.id).map((g) => g.name), [
        'Dokumen 1',
        'Dokumen 2',
      ]);
      expect(all.countDocuments(asdos.id), 3);
      expect(all.peopleIn(first.id).length, 3, reason: 'the list is kept');
    });

    test('can take everything inside with it, and nothing else', () async {
      await fill();
      Directory(p.join(dir.path, 'a1')).createSync();
      await files.deleteGroupWithContents(asdos.id);
      expect((await tree()).groups, isEmpty);
      expect((await namesById()).keys, ['lama']);
      expect(Directory(p.join(dir.path, 'a1')).existsSync(), isFalse);
    });
  });

  test(
    'a damaged JSON list of groups falls back to the one before it',
    () async {
      final open = FileService.openStore;
      addTearDown(() => FileService.openStore = open);
      useJsonStore();
      await fill();
      File(p.join(dir.path, 'groups.json')).writeAsStringSync('[{"id":');
      expect((await files.loadGroups()).length, 4);
      expect((await files.loadDocuments()).length, 4);
      expect(FileService.takeRecoveryNotice(), contains('grup'));
    },
  );

  group('screens', () {
    /// Files are read outside the test's fake clock. How long writing them takes depends on the
    /// disk, so a step that saves something passes what it waits for as [until].
    Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
      for (var i = 0; i < 30 || (i < 1000 && until?.call() == false); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
    }

    Future<void> show(WidgetTester tester, Widget screen) async {
      tester.view
        ..physicalSize = const Size(1080, 2340)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.lightTheme, home: screen),
      );
      await settle(tester);
    }

    testWidgets('home shows groups and only the documents outside them', (
      tester,
    ) async {
      await tester.runAsync(fill);
      await show(
        tester,
        HomeScreen(fileService: files, enablePlatformChecks: false),
      );
      expect(find.text('Asdos'), findsOneWidget);
      expect(find.text('1 grup, 3 sudah discan'), findsOneWidget);
      expect(find.text('Aditya'), findsNothing);
      expect(find.text('4'), findsWidgets, reason: 'all are counted');
      await tester.scrollUntilVisible(
        find.text('Nota lama'),
        200,
        scrollable: find.byType(Scrollable).first,
      );

      await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'Aditya');
      await tester.pump();
      expect(find.text('Aditya'), findsNWidgets(2), reason: 'field and card');
    });

    testWidgets('names are pasted for a class and seen in its documents', (
      tester,
    ) async {
      await tester.runAsync(fill);
      await tester.runAsync(() => files.saveNames(kelas.id, []));
      await show(
        tester,
        GroupScreen(
          groupId: kelas.id,
          fileService: files,
          scannerChannel: NativeScannerChannel(),
        ),
      );
      await tester.tap(find.text('Daftar nama'));
      await settle(tester);
      await tester.enterText(
        find.byType(TextField),
        '1. Aditya\n2. Bella\n3. Citra\n4. Dimas',
      );
      await tester.pump();
      expect(find.text('4 nama'), findsOneWidget);
      await tester.tap(find.text('Simpan daftar'));
      await settle(tester);
      expect(find.text('4 nama'), findsOneWidget);

      await tester.tap(find.text('Dokumen 1'));
      await settle(tester);
      expect(
        find.text('Asdos / Kelas A · 2 orang sudah discan'),
        findsOneWidget,
      );
      expect(find.text('Belum discan'), findsNWidgets(2));
      expect(find.text('Lanjut scan Citra'), findsOneWidget);
    });

    testWidgets('deleting a group first offers to keep what is inside', (
      tester,
    ) async {
      await tester.runAsync(fill);
      await show(
        tester,
        GroupScreen(
          groupId: kelas.id,
          fileService: files,
          scannerChannel: NativeScannerChannel(),
        ),
      );
      await tester.tap(find.byTooltip('Opsi Dokumen 1'));
      await settle(tester);
      await tester.tap(find.text('Hapus grup'));
      await settle(tester);
      expect(
        find.textContaining('Isinya bisa dipindahkan ke Kelas A'),
        findsOneWidget,
      );
      await tester.tap(find.text('Pindahkan isinya'));
      await settle(tester, until: () => !tester.any(find.text('Dokumen 1')));
      expect(find.text('Dokumen 1'), findsNothing);
      expect(find.text('Dokumen 2'), findsOneWidget);
      final left = await tester.runAsync(namesById);
      expect(left!.length, 4);
    });
  });
});
