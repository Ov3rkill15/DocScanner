// How the library moves from the JSON lists into the database, and what comes back after damage.
import 'dart:convert';
import 'dart:io';

import 'package:coba_aplikasi_flutter/models/doc_group.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/library/json_library_store.dart';
import 'package:coba_aplikasi_flutter/services/library/library_store.dart';
import 'package:coba_aplikasi_flutter/services/library/open_library.dart';
import 'package:coba_aplikasi_flutter/services/library/rust_library_store.dart';
import 'package:coba_aplikasi_flutter/services/ocr_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/api/library_api.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/stores.dart';

/// Read back once, because that also makes blocks of the lines.
final _ocr = OcrResult.fromJson(
  const OcrResult(
    fullText: 'laporan praktikum',
    lines: [
      OcrLine(
        text: 'laporan praktikum',
        left: 1.5,
        top: 2,
        width: 3,
        height: 4,
      ),
    ],
    imageWidth: 100,
    imageHeight: 200,
  ).toJson(),
);

/// The real library, but with steps that fail or lose something.
class _Faulty implements RustLibApi {
  bool canReplace = true;
  bool canFinish = true;
  bool canDiscard = true;
  bool losesOne = false;

  /// SQLite makes the file before it notices that there is no space.
  bool isFull = false;

  void _check(bool works) {
    if (!works) throw StateError('no space');
  }

  @override
  Future<LibraryState> crateApiLibraryApiLibraryOpen({required String path}) {
    if (!isFull) return realRust.crateApiLibraryApiLibraryOpen(path: path);
    File(path).createSync();
    throw StateError('database or disk is full');
  }

  @override
  Future<void> crateApiLibraryApiLibraryReplace({
    required String path,
    List<LibraryDocument>? documents,
    List<LibraryGroup>? groups,
  }) async {
    _check(canReplace);
    await realRust.crateApiLibraryApiLibraryReplace(
      path: path,
      documents: documents,
      groups: groups,
    );
  }

  @override
  Future<List<LibraryDocument>> crateApiLibraryApiLibraryDocuments({
    required String path,
  }) async {
    final all = await realRust.crateApiLibraryApiLibraryDocuments(path: path);
    return losesOne ? all.sublist(1) : all;
  }

  @override
  Future<List<LibraryGroup>> crateApiLibraryApiLibraryGroups({
    required String path,
  }) => realRust.crateApiLibraryApiLibraryGroups(path: path);

  @override
  Future<void> crateApiLibraryApiLibraryFinish({required String path}) async {
    _check(canFinish);
    await realRust.crateApiLibraryApiLibraryFinish(path: path);
  }

  @override
  Future<void> crateApiLibraryApiLibraryDiscard({required String path}) async {
    _check(canDiscard);
    await realRust.crateApiLibraryApiLibraryDiscard(path: path);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late FileService files;
  File file(String name) => File(p.join(dir.path, name));
  bool isThere(String name) => file(name).existsSync();

  setUp(() {
    dir = Directory.systemTemp.createTempSync('library_store');
    files = FileService(baseDirOverride: () async => dir);
    FileService.takeRecoveryNotice();
  });
  tearDown(() async {
    await useRustStore();
    dir.deleteSync(recursive: true);
  });

  /// The app is closed and started again.
  Future<void> restart() async {
    await realRust.crateApiLibraryApiLibraryClose(
      path: file('library.db').path,
    );
    await useRustStore();
  }

  void useFaulty(RustLibApi rust) {
    FileService.forgetStores();
    FileService.openStore = (folder, onRepair) =>
        openLibrary(folder, onRepair, rust: rust, backsUp: false);
  }

  ScanDocument document(String id, {String? name, bool hasText = false}) {
    final folder = Directory(p.join(dir.path, id))..createSync();
    final photo = File(p.join(folder.path, 'orig_p_$id.jpg'))
      ..writeAsStringSync(id);
    return ScanDocument(
      id: id,
      name: name ?? 'Dokumen $id',
      folderPath: folder.path,
      pages: [
        ScanPage(
          id: 'p_$id',
          imagePath: photo.path,
          cachedOcr: hasText ? _ocr : null,
        ),
      ],
    );
  }

  /// Entries as 1.0 and 2.x saved them.
  Future<List<ScanDocument>> writeLists() async {
    final group = DocGroup(
      id: 'g',
      name: 'Kelas',
      names: ['A', 'B', 'C'],
      absent: [(name: 'B', number: 2)],
      kept: [(name: 'Tamu', number: 4)],
    );
    final documents = [
      document('a', name: 'A', hasText: true)
        ..groupId = 'g'
        ..number = 1
        ..isLocked = true,
      document('b')..tags.addAll(['Fisika', 'Kelas A']),
    ];
    await JsonLibraryStore(
      dir.path,
      onRepair: fail,
    ).replace(documents: documents, groups: [group]);
    final entries = jsonDecode(file('documents.json').readAsStringSync());
    (entries as List).add({
      'id': 'v1',
      'name': 'KTP lama',
      'folderPath': dir.path,
      'createdAt': '2026-08-01T10:00:00.000',
      'updatedAt': '2026-08-01T10:05:00.000',
      'pages': [
        {
          'id': 'p1',
          'imagePath': '${dir.path}/orig_1.jpg',
          'filterApplied': 'Magic',
          'rotation': 180,
        },
      ],
    });
    file('documents.json').writeAsStringSync(jsonEncode(entries));
    file('orig_1.jpg').writeAsStringSync('v1');
    return documents;
  }

  Future<List<String>> names() async => [
    for (final saved in await files.loadDocuments()) saved.name,
  ];

  void corrupt(String name) {
    final size = file(name).lengthSync();
    final raf = file(name).openSync(mode: FileMode.append);
    raf
      ..setPositionSync(0)
      ..writeFromSync(List.filled(size, 7))
      ..closeSync();
    for (final ending in ['-wal', '-shm']) {
      if (isThere('$name$ending')) file('$name$ending').deleteSync();
    }
  }

  group('moving in', () {
    test('keeps every document, group and text', () async {
      final [a, b] = await writeLists();
      for (var start = 0; start < 2; start++) {
        final all = await files.loadDocuments();
        expect(all.map((d) => d.id), ['a', 'b', 'v1']);
        expect(jsonEncode(all[0]), jsonEncode(a));
        expect(jsonEncode(all[1]), jsonEncode(b));
        expect(all[2].pages.single.recipe.rotationQuarters, 2);
        final group = (await files.loadGroups()).single;
        expect(group.names, ['A', 'B', 'C']);
        expect(group.absent, [(name: 'B', number: 2)]);
        expect(group.kept, [(name: 'Tamu', number: 4)]);
        expect(isThere('library.db'), isTrue);
        expect(isThere('documents.json'), isFalse);
        expect(isThere('groups.json'), isFalse);
        expect(isThere('documents.before-sqlite.json'), isTrue);
        expect(isThere('groups.before-sqlite.json'), isTrue);
        expect(FileService.takeRecoveryNotice(), isNull);
        await restart();
      }
    });

    test('goes on from the backup of a damaged list', () async {
      await writeLists();
      file('documents.json').copySync(file('documents.json.bak').path);
      file('documents.json').writeAsStringSync('[{"id":"a"');
      expect(await names(), ['A', 'Dokumen b', 'KTP lama']);
      expect(FileService.takeRecoveryNotice(), contains('cadangan'));
      expect(
        dir.listSync().where((f) => f.path.contains('documents.damaged-')),
        hasLength(1),
      );
    });

    test('an entry that cannot be read comes back from its photos', () async {
      await writeLists();
      final entries = jsonDecode(file('documents.json').readAsStringSync());
      (entries as List)[1]['pages'] = 'rusak';
      final text = jsonEncode(entries);
      file('documents.json').writeAsStringSync(text);

      expect(await names(), ['Dipulihkan 1', 'A', 'KTP lama']);
      final kept = dir.listSync().whereType<File>().singleWhere(
        (f) => f.path.contains('documents.damaged-'),
      );
      expect(kept.readAsStringSync(), text);
      final notice = FileService.takeRecoveryNotice();
      expect(notice, contains('1 dokumen tidak terbaca'));
      expect(notice, contains('Dipulihkan'));
      await restart();
      expect(await names(), ['Dipulihkan 1', 'A', 'KTP lama']);
    });

    for (final (what, faulty) in [
      ('a write that fails', () => _Faulty()..canReplace = false),
      ('a document that does not arrive', () => _Faulty()..losesOne = true),
      ('a stop just before the end', () => _Faulty()..canFinish = false),
      (
        'a database that cannot be deleted either',
        () => _Faulty()
          ..canFinish = false
          ..canDiscard = false,
      ),
    ]) {
      test('$what leaves the lists in use until the next start', () async {
        await writeLists();
        useFaulty(faulty());
        await files.updateDocument('b', (saved) => saved.name = 'Baru');
        expect(await names(), ['A', 'Baru', 'KTP lama']);
        expect(isThere('documents.json'), isTrue);

        await restart();
        expect(await names(), ['A', 'Baru', 'KTP lama']);
        expect((await files.loadGroups()).single.id, 'g');
        expect(isThere('documents.json'), isFalse);
      });
    }

    test(
      'a full phone keeps using the lists, also at the next start',
      () async {
        await writeLists();
        final faulty = _Faulty()..isFull = true;
        for (var start = 0; start < 2; start++) {
          useFaulty(faulty);
          expect(await names(), ['A', 'Dokumen b', 'KTP lama']);
          expect(isThere('library.db'), isFalse);
        }
        useFaulty(faulty..isFull = false);
        expect(await names(), ['A', 'Dokumen b', 'KTP lama']);
        expect(isThere('library.db'), isTrue);
      },
    );

    test('a stop before the lists are renamed keeps later changes', () async {
      await writeLists();
      await files.loadDocuments();
      await files.updateDocument('b', (saved) => saved.name = 'Baru');
      for (final kind in ['documents', 'groups']) {
        file('$kind.before-sqlite.json').renameSync(file('$kind.json').path);
      }
      await restart();
      expect(await names(), ['A', 'Baru', 'KTP lama']);
      expect(isThere('documents.json'), isFalse);
    });
  });

  test('recognized text is kept by every kind of change', () async {
    await writeLists();
    final asdos = await files.createGroup('Asdos');
    await files.renamePerson(
      (await files.loadDocuments()).first,
      from: 'A',
      to: 'Aditya',
    );
    await files.moveGroup('g', asdos.id);
    await files.moveToGroup({'a'}, asdos.id);
    await files.saveThumbnails((await files.loadDocuments()).first);
    await files.saveDocument((await files.loadDocuments()).first);
    await files.appendPagesToDocument(
      targetDocumentId: 'b',
      sourcePages: (await files.loadDocuments()).first.pages,
      removeSourceDocumentId: 'a',
    );
    final saved = (await files.loadDocuments()).first;
    expect(saved.id, 'b');
    expect(saved.pages, hasLength(2));
    expect(saved.isLocked, isTrue);
    expect(saved.hasOcr, isTrue);
    expect(saved.searchableOcrText, 'laporan praktikum');
    expect(jsonEncode(saved.pages.last.cachedOcr), jsonEncode(_ocr));

    await files.updateDocument('b', (b) => b.pages.last.cachedOcr = null);
    expect((await files.loadDocuments()).first.hasOcr, isFalse);
  });

  test('saving someone does not read the others', () async {
    await writeLists();
    await files.loadDocuments();
    FileService.forgetStores();
    FileService.openStore = (folder, onRepair) async =>
        _OnlyOne(folder, onRepair);
    await files.saveDocument(document('c', name: 'C')..groupId = 'g');
    await files.appendPagesToDocument(targetDocumentId: 'c', sourcePages: []);
    await files.repairNumbers();
    await useRustStore();
    final c = (await files.loadDocuments()).first;
    expect((c.name, c.number), ('C', 3));
  });

  group('after damage', () {
    Future<void> prepare() async {
      await files.saveDocument(document('a'));
      await files.saveDocument(document('b', name: 'Rapor', hasText: true));
    }

    test('the backup is used, without what was deleted since', () async {
      await prepare();
      final store = RustLibraryStore(dir.path, onRepair: fail, rust: realRust);
      expect(await store.backUp(), isTrue);
      await files.removeDocument('a');
      await files.saveDocument(document('c')..isLocked = true);
      await restart();
      corrupt('library.db');

      expect(await names(), ['Dipulihkan 1', 'Rapor']);
      final [c, b] = await files.loadDocuments();
      expect(c.id, 'c');
      expect(File(c.pages.single.imagePath).readAsStringSync(), 'c');
      expect(b.hasOcr, isTrue);
      expect(FileService.takeRecoveryNotice(), contains('Dipulihkan'));

      await files.updateDocument('c', (saved) => saved.name = 'Nilai');
      await restart();
      expect(await names(), ['Nilai', 'Rapor']);
      expect(FileService.takeRecoveryNotice(), isNull);
    });

    test(
      'pages added since the backup come back, deleted ones do not',
      () async {
        await prepare();
        File(p.join(dir.path, 'a', 'orig_deleted.jpg'))
          ..writeAsStringSync('x')
          ..setLastModifiedSync(DateTime(2026));
        final store = RustLibraryStore(
          dir.path,
          onRepair: fail,
          rust: realRust,
        );
        expect(await store.backUp(), isTrue);
        File(p.join(dir.path, 'a', 'orig_new.jpg'))
          ..writeAsStringSync('new')
          ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
        await restart();
        corrupt('library.db');

        final a = (await files.loadDocuments()).firstWhere((d) => d.id == 'a');
        expect([for (final page in a.pages) page.id], ['p_a', 'new']);
        expect(
          FileService.takeRecoveryNotice(),
          contains('1 foto ditambahkan lagi'),
        );
      },
    );

    test('photos bring documents back when there is no backup', () async {
      await prepare();
      final photos = Directory(p.join(dir.path, 'b'));
      final first = File(p.join(photos.path, 'orig_p_b.jpg'))
        ..setLastModifiedSync(DateTime(2026, 1, 1, 8));
      File(p.join(photos.path, 'orig_p_0.jpg'))
        ..writeAsStringSync('second')
        ..setLastModifiedSync(DateTime(2026, 1, 1, 9));
      File('${first.path}.view.jpg').writeAsStringSync('small');
      Directory(p.join(dir.path, 'thumbs')).createSync();
      await restart();
      corrupt('library.db');

      expect(await names(), ['Dipulihkan 2', 'Dipulihkan 1']);
      final b = (await files.loadDocuments()).last;
      expect(b.id, 'b');
      expect(b.pages.map((page) => page.id), ['p_b', 'p_0']);
      expect(FileService.takeRecoveryNotice(), contains('rusak'));
      expect(
        dir.listSync().where((f) => f.path.contains('library.damaged-')),
        hasLength(1),
      );
    });

    test('the lists from before the move still give names', () async {
      await writeLists();
      await files.removeDocument('b');
      await files.saveDocument(document('c'));
      await restart();
      corrupt('library.db');
      expect(await names(), ['Dipulihkan 1', 'A', 'KTP lama']);
      expect((await files.loadGroups()).single.names, ['A', 'B', 'C']);
    });
  });

  test(
    'clearing the cache keeps exported files, whatever their name',
    () async {
      final folder = await files.getExportedPdfsDirectory();
      final own = File(p.join(folder.path, 'skripsi_compressed.pdf'))
        ..writeAsStringSync('own');
      final left = File(p.join(folder.path, 'x_compressed.tmp'))
        ..writeAsStringSync('left');
      await files.cleanupOrphanedCache();
      expect(own.existsSync(), isTrue);
      expect(left.existsSync(), isFalse);
    },
  );

  test('a folder left by a deleted document stays away', () async {
    await files.saveDocument(document('a'));
    document('left');
    await restart();
    expect(await names(), ['Dokumen a']);
    expect(FileService.takeRecoveryNotice(), isNull);
  });
}

/// Fails when all documents are read.
class _OnlyOne extends RustLibraryStore {
  _OnlyOne(super.folder, OnRepair onRepair)
    : super(onRepair: onRepair, rust: realRust);

  @override
  Future<List<ScanDocument>> documents() => throw StateError('reads all');
}
