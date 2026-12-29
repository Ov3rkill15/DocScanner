import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/camera/captured_page.dart';
import 'package:coba_aplikasi_flutter/features/camera/scan_pages.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_controller.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_screen.dart';
import 'package:coba_aplikasi_flutter/features/groups/group_screen.dart';
import 'package:coba_aplikasi_flutter/features/groups/people_scan.dart';
import 'package:coba_aplikasi_flutter/models/doc_group.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/page_direction.dart';
import 'package:coba_aplikasi_flutter/services/scan_session.dart';
import 'package:coba_aplikasi_flutter/src/rust/api/camera_api.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Channel extends NativeScannerChannel {
  @override
  Future<bool> requestCameraPermission() async => true;

  @override
  Future<({int textureId, bool isUpright})> openCameraPreview({
    required int width,
    required int height,
  }) async =>
      (textureId: 1, isUpright: true);

  @override
  Future<void> closeCameraPreview() async {}
}

/// Plays the Rust side: the test decides when a photo is taken and when it is ready.
class _Rust implements RustLibApi {
  late StreamController<CameraEvent> events;

  @override
  Future<CameraInfo> crateApiCameraApiCameraInfo() async => const CameraInfo(
        previewWidth: 1440,
        previewHeight: 1080,
        sensorOrientation: 90,
        hasTorch: true,
      );

  @override
  Stream<CameraEvent> crateApiCameraApiCameraStart({
    required String outputDir,
    required bool autoCapture,
  }) =>
      (events = StreamController<CameraEvent>()).stream;

  @override
  Future<void> crateApiCameraApiCameraSetAutoCapture({
    required bool enabled,
  }) async {}

  @override
  Future<void> crateApiCameraApiCameraStop() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  final rust = _Rust();
  late Directory dir;
  late FileService files;
  late DocGroup paper;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    RustLib.initMock(api: rust);
  });

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('people_scan');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    PageDirection.readTurns = (_) async => null;
    // The editor uses the default place, so the test must look there too.
    files = FileService();
    final group = await files.createGroup('Kelas A');
    paper = await files.createGroup('Dokumen 1', parentId: group.id);
    await files.saveNames(group.id, ['Aditya', 'Bella', 'Citra', 'Dimas']);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// How long saving takes depends on the disk, so a step that saves something passes what it
  /// waits for as [until].
  Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
    for (var i = 0; i < 100 || (i < 2500 && until?.call() == false); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  void photoStarts() => rust.events.add(_event(CameraEventKind.shotStarted));

  String photoReady(String name, {bool blurry = false}) {
    final folder = Directory(p.join(dir.path, 'scan_session'))
      ..createSync(recursive: true);
    final path = p.join(folder.path, 'scan_page_$name.jpg');
    File(path).writeAsBytesSync(utf8.encode(name));
    rust.events
        .add(_event(CameraEventKind.pageReady, path: path, blurry: blurry));
    return path;
  }

  void photo(String name, {bool blurry = false}) {
    photoStarts();
    photoReady(name, blurry: blurry);
  }

  Future<GroupTree> tree() async =>
      GroupTree(await files.loadGroups(), await files.loadDocuments());

  /// Everyone in the paper with the photos saved for them.
  Future<Map<String, List<String>>> saved(WidgetTester tester) async {
    final all = await tester.runAsync(tree);
    return {
      for (final person in all!.peopleIn(paper.id))
        if (person.document case final document?)
          person.name: [
            for (final page in document.pages)
              File(page.imagePath).readAsStringSync(),
          ]
        else if (person.isAbsent)
          person.name: ['absent'],
    };
  }

  Future<PeopleScan> start(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const Text('Grup');
            },
          ),
        ),
      ),
    );
    final people = PeopleScan(files, (await tester.runAsync(tree))!, paper.id);
    addTearDown(people.dispose);
    unawaited(scanPeople(context, _Channel(), people));
    await settle(tester);
    return people;
  }

  testWidgets('everyone is saved with their own pages in one go',
      (tester) async {
    await start(tester);
    expect(find.text('Aditya'), findsOneWidget);
    photo('a1');
    photo('a2', blurry: true);
    photoStarts();
    await settle(tester);
    expect(find.text('3 lembar'), findsOneWidget);

    // Goes on while the third photo is still being saved.
    await tester.tap(find.text('Orang berikutnya'));
    await tester.pump();
    expect(find.text('Dokumen 1 · 1 orang sudah discan'), findsOneWidget);
    expect(find.text('Tidak hadir'), findsOneWidget);
    photoReady('a3');
    photo('b1');
    await settle(tester);
    expect(find.text('1 lembar'), findsOneWidget);
    await tester.tap(find.text('Orang berikutnya'));
    await settle(tester);

    await tester.tap(find.text('Tidak hadir'));
    await settle(tester);
    photo('d1');
    await settle(tester);
    await tester.tap(find.text('Selesai'));
    await settle(tester, until: () => tester.any(find.text('Grup')));

    expect(find.text('Grup'), findsOneWidget);
    expect(await saved(tester), {
      'Aditya': ['a1', 'a2', 'a3'],
      'Bella': ['b1'],
      'Citra': ['absent'],
      'Dimas': ['d1'],
    });
    final documents = await tester.runAsync(files.loadDocuments);
    final aditya = documents!.firstWhere((doc) => doc.name == 'Aditya');
    expect(aditya.pages.map((page) => page.issue), [null, 'Buram', null]);
    expect(await tester.runAsync(ScanSession.unsaved), isEmpty);
  });

  test('every way into the editor keeps what is wrong with a page', () async {
    final folder = Directory(p.join(dir.path, 'scan_session'))
      ..createSync(recursive: true);
    String photo(String name, String? issue) {
      final path = p.join(folder.path, 'scan_page_$name.jpg');
      File(path).writeAsBytesSync(_pixel);
      ScanSession.remember(path);
      ScanSession.setIssue(path, issue);
      return path;
    }

    final editor = EditorController.fromImagePaths(
      [photo('1', null), photo('2', 'Buram')],
      fileService: files,
      autoRenderPreviews: false,
    );
    editor.appendImagePaths([photo('3', 'Cek tepi')]);
    final saved = await editor.persistToLibrary();
    expect(saved.issueNotes, ['lembar 2 buram', 'lembar 3 cek tepi']);
    editor.dispose();

    // After a crash the marks are still known.
    final path = photo('4', 'Buram');
    final file = File(p.join(folder.path, 'outlines.json'));
    for (var i = 0; i < 50; i++) {
      if (file.existsSync() && file.readAsStringSync().contains('page_4')) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      (jsonDecode(file.readAsStringSync()) as Map)[p.basename(path)]['issue'],
      'Buram',
    );
    expect(CapturedPage.known(path).issue, PageIssue.blurry);
  });

  test('a renamed person keeps their number', () async {
    final group = await files.createGroup('Kelas B');
    ScanDocument scan(int i, String name) => ScanDocument(
          id: '$i',
          name: name,
          folderPath: dir.path,
          groupId: group.id,
          createdAt: DateTime(2026, 12, 25, 9, i),
        );
    final tree = GroupTree(
      [group],
      [scan(1, 'Orang 01'), scan(2, 'Orang 02'), scan(3, 'Alwan')],
    );
    final people = PeopleScan(files, tree, group.id);
    expect(people.current.name, 'Orang 04');
    expect(people.nextName, 'Orang 05');
    people.finishCurrent(Future.value(const []));
    expect(people.current.name, 'Orang 05');
    await people.done;
    people.dispose();
  });

  testWidgets('the editor opens at the marked page and explains the mark',
      (tester) async {
    await start(tester);
    photo('a1');
    photo('a2', blurry: true);
    await settle(tester);
    await tester.tap(find.text('Selesai'));
    await settle(tester, until: () => tester.any(find.text('Grup')));
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: GroupScreen(
          groupId: paper.id,
          fileService: files,
          scannerChannel: _Channel(),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('2 lembar, lembar 2 buram'));
    await settle(tester);
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('Foto ini buram'), findsOneWidget);
    await tester.tap(find.text('Sudah benar'));
    await settle(tester);
    expect(find.text('Foto ini buram'), findsNothing);

    // Saving a document that is in the library asks nothing.
    await tester.tap(find.byTooltip('Opsi dokumen'));
    await settle(tester);
    await tester.tap(find.text('Ganti nama'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Alwan');
    await tester.tap(find.widgetWithText(FilledButton, 'Simpan'));
    await settle(tester);
    await tester.tap(find.text('Simpan'));
    await settle(tester, until: () => tester.any(find.text('Alwan')));
    expect(find.byType(EditorScreen), findsNothing);
    expect(find.text('Alwan'), findsOneWidget);

    // Without its last page the document is gone too.
    await tester.tap(find.text('Alwan'));
    await settle(tester);
    await tester.tap(find.text('Hapus'));
    await settle(tester);
    expect(await saved(tester), contains('Alwan'));
    await tester.tap(find.text('Hapus'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await settle(tester, until: () => !tester.any(find.byType(EditorScreen)));
    expect(find.byType(EditorScreen), findsNothing);
    expect(await saved(tester), isNot(contains('Alwan')));
    expect(find.text('Alwan'), findsOneWidget);
  });

  testWidgets('the button does nothing before the first page', (tester) async {
    final people = await start(tester);
    await tester.tap(find.text('Orang berikutnya'));
    await settle(tester);
    expect(people.current.name, 'Aditya');
  });

  testWidgets('pages of two people are split afterwards', (tester) async {
    await start(tester);
    photo('a1');
    photo('b1');
    photo('b2');
    await settle(tester);
    await tester.tap(find.bySemanticsLabel(RegExp('3 halaman, lihat')));
    await settle(tester);
    await tester.tap(find.text('Orang baru').at(0));
    await settle(tester);
    expect(find.text('Bella'), findsOneWidget);
    expect(find.text('2 lembar'), findsOneWidget);
    await tester.tap(find.text('Selesai'));
    await settle(tester, until: () => tester.any(find.text('Grup')));
    expect(await saved(tester), {
      'Aditya': ['a1'],
      'Bella': ['b1', 'b2'],
    });
  });

  testWidgets('pages can go to someone else, also someone already scanned',
      (tester) async {
    await start(tester);
    photo('a1');
    await settle(tester);
    await tester.tap(find.text('Orang berikutnya'));
    photo('a2');
    await settle(tester);
    await tester.tap(find.text('Bella'));
    await settle(tester);
    expect(find.text('Lembar ini milik siapa?'), findsOneWidget);
    await tester.tap(find.text('Aditya'));
    await settle(tester);
    await tester.tap(find.text('Orang berikutnya'));
    await settle(tester);
    expect(find.text('Bella'), findsOneWidget);
    await tester.tap(find.byTooltip('Tutup'));
    await settle(tester, until: () => tester.any(find.text('Grup')));
    expect(await saved(tester), {
      'Aditya': ['a1', 'a2'],
    });
  });

  testWidgets('leaving drops only the pages of the current person',
      (tester) async {
    await start(tester);
    photo('a1');
    await settle(tester);
    await tester.tap(find.text('Orang berikutnya'));
    photo('b1');
    await settle(tester);
    await tester.tap(find.byTooltip('Tutup'));
    await settle(tester);
    expect(find.text('1 halaman belum disimpan.'), findsOneWidget);
    await tester.tap(find.text('Buang'));
    await settle(tester, until: () => tester.any(find.text('Grup')));
    expect(await saved(tester), {
      'Aditya': ['a1'],
    });
  });

  testWidgets('a scan that was cut short is saved for the right person',
      (tester) async {
    await start(tester);
    photo('a1');
    photo('a2');
    await settle(tester);

    // The app starts again, with only what is on disk.
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    List<String>? loose;
    unawaited(
      resumeUnsavedScan(context, _Channel(), files).then((l) => loose = l),
    );
    await settle(tester);
    expect(find.textContaining('Milik Aditya.'), findsOneWidget);
    await tester.tap(find.text('Lanjutkan'));
    await settle(tester, until: () => loose != null);
    expect(loose, isEmpty);
    expect(await saved(tester), {
      'Aditya': ['a1', 'a2'],
    });
  });
}

CameraEvent _event(
  CameraEventKind kind, {
  String? path,
  bool blurry = false,
}) =>
    CameraEvent(
      kind: kind,
      quad: const [],
      steadiness: 0.5,
      framesPerSecond: 30,
      analysisMs: 8,
      path: path,
      thumbnail: path == null ? null : _pixel,
      doubtful: false,
      blurry: blurry,
      onlyPrint: false,
      repeated: false,
      quarterTurns: 0,
    );
