// Everything done to a locked document asks for a fingerprint first, and pages of a locked
// document stay locked wherever they go.
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/editor/editor_controller.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_screen.dart';
import 'package:coba_aplikasi_flutter/features/groups/group_screen.dart';
import 'package:coba_aplikasi_flutter/features/home/home_screen.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

class _NoRust implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Fingerprint extends NativeScannerChannel {
  bool accepts = false;
  final List<String> asked = [];

  @override
  Future<bool> authenticateBiometric({
    String title = '',
    String subtitle = '',
  }) async {
    asked.add(title);
    return accepts;
  }
}

String _idOf(String name) => 'doc_${name.replaceAll(' ', '_')}';

void main() {
  late Directory dir;
  late _Fingerprint finger;
  final files = FileService();

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    RustLib.initMock(api: _NoRust());
  });

  setUp(() {
    finger = _Fingerprint();
    dir = Directory.systemTemp.createTempSync('locked_documents');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<ScanDocument> document(
    String name, {
    bool isLocked = false,
    String? groupId,
    int pages = 1,
  }) async {
    final folder = await files.createDocumentFolder(_idOf(name));
    return ScanDocument(
      id: _idOf(name),
      name: name,
      folderPath: folder,
      isLocked: isLocked,
      groupId: groupId,
      pages: [
        for (var i = 0; i < pages; i++)
          ScanPage(
            id: 'p_${_idOf(name)}_$i',
            imagePath: (File(
              p.join(folder, 'orig_$i.jpg'),
            )..writeAsStringSync(name)).path,
          ),
      ],
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(411, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: screen));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await settle(tester);
  }

  /// The pages of every document that is left, by name.
  Future<Map<String, int>> left(WidgetTester tester) async => {
    for (final doc in (await tester.runAsync(files.loadDocuments))!)
      doc.name: doc.pageCount,
  };

  group('home', () {
    Widget home() => HomeScreen(
      fileService: files,
      scannerChannel: finger,
      enablePlatformChecks: false,
    );

    Future<void> library(WidgetTester tester, List<bool> locks) async {
      await tester.runAsync(
        () async => files.saveDocuments([
          for (final (i, isLocked) in locks.indexed)
            await document('Surat $i', isLocked: isLocked),
        ]),
      );
      await show(tester, home());
    }

    Future<void> select(WidgetTester tester, List<int> numbers) async {
      await tap(tester, find.text('Pilih'));
      for (final number in numbers) {
        await tap(tester, find.text('Surat $number'));
      }
    }

    testWidgets('one fingerprint deletes several locked documents', (
      tester,
    ) async {
      await library(tester, [true, true, false]);
      finger.accepts = true;
      await select(tester, [0, 1]);
      await tap(tester, find.byTooltip('Hapus pilihan'));
      await tap(tester, find.widgetWithText(FilledButton, 'Hapus'));
      expect(finger.asked, ['Buka 2 dokumen terkunci']);
      expect(await left(tester), {'Surat 2': 1});
    });

    testWidgets('documents that are not locked ask for nothing', (
      tester,
    ) async {
      await library(tester, [false, true]);
      await select(tester, [0]);
      await tap(tester, find.byTooltip('Hapus pilihan'));
      await tap(tester, find.widgetWithText(FilledButton, 'Hapus'));
      expect(finger.asked, isEmpty);
      expect(await left(tester), {'Surat 1': 1});
    });

    testWidgets('a joint export needs the fingerprint', (tester) async {
      await library(tester, [true, false]);
      await select(tester, [0, 1]);
      await tap(tester, find.byTooltip('Ekspor Gabungan'));
      expect(finger.asked, ['Buka "Surat 0"']);
      expect(find.text('Ekspor Dokumen'), findsNothing);
      finger.accepts = true;
      await tap(tester, find.byTooltip('Ekspor Gabungan'));
      expect(find.text('Ekspor Dokumen'), findsOne);
    });

    testWidgets('moving to a group needs the fingerprint', (tester) async {
      await library(tester, [true, false]);
      await select(tester, [0]);
      await tap(tester, find.byTooltip('Pindahkan ke grup'));
      expect(finger.asked, hasLength(1));
      expect(find.text('Pindahkan ke mana?'), findsNothing);
    });

    testWidgets('merging asks for the source and the target', (tester) async {
      await library(tester, [false, true]);
      await select(tester, [0]);
      await tap(tester, find.byTooltip('Gabungkan ke dokumen lain'));
      await tap(tester, find.text('Surat 1').last);
      expect(finger.asked, ['Buka "Surat 1"']);
      expect(await left(tester), {'Surat 0': 1, 'Surat 1': 1});

      await library(tester, [true, false]);
      await select(tester, [0]);
      await tap(tester, find.byTooltip('Gabungkan ke dokumen lain'));
      await tap(tester, find.text('Surat 1').last);
      expect(finger.asked.last, 'Buka "Surat 0"');
      expect(await left(tester), {'Surat 0': 1, 'Surat 1': 1});

      finger.accepts = true;
      await tap(tester, find.byTooltip('Gabungkan ke dokumen lain'));
      await tap(tester, find.text('Surat 1').last);
      expect(await left(tester), {'Surat 1': 2});
      final merged = (await tester.runAsync(files.loadDocuments))!.single;
      expect(merged.isLocked, isTrue);
    });

    testWidgets('dragging to merge asks for both documents', (tester) async {
      for (final locks in [
        [true, false],
        [false, true],
      ]) {
        await library(tester, locks);
        finger.asked.clear();
        final drag = await tester.startGesture(
          tester.getCenter(find.text('Surat 0')),
        );
        await tester.pump(const Duration(milliseconds: 500));
        await drag.moveTo(tester.getCenter(find.text('Surat 1')));
        await tester.pump();
        await drag.up();
        await settle(tester);
        await tap(tester, find.widgetWithText(FilledButton, 'Gabungkan'));
        expect(finger.asked, hasLength(1));
        expect(await left(tester), {'Surat 0': 1, 'Surat 1': 1});
      }
    });
  });

  group('group', () {
    late String id;

    Future<void> open(WidgetTester tester) async {
      await tester.runAsync(() async {
        id = (await files.createGroup('Kelas A')).id;
        await files.saveDocument(
          await document('Alwan', isLocked: true, groupId: id),
        );
        await files.saveDocument(
          await document('Budi', isLocked: true, groupId: id),
        );
      });
      await show(
        tester,
        GroupScreen(groupId: id, fileService: files, scannerChannel: finger),
      );
    }

    testWidgets('every action on a person needs the fingerprint', (
      tester,
    ) async {
      await open(tester);
      final person = find.ancestor(
        of: find.text('Alwan'),
        matching: find.byType(InkWell),
      );
      for (final (i, action) in [
        'Tambah lembar',
        'Ganti nama',
        'Ekspor',
        'Pindahkan',
        'Hapus',
      ].indexed) {
        await tap(
          tester,
          find.descendant(of: person, matching: find.byType(IconButton)).first,
        );
        await tap(tester, find.widgetWithText(ListTile, action));
        expect(finger.asked, hasLength(i + 1), reason: action);
        expect(find.byType(AlertDialog), findsNothing, reason: action);
        expect(find.byType(BottomSheet), findsNothing, reason: action);
      }
      expect(await left(tester), {'Alwan': 1, 'Budi': 1});
    });

    testWidgets('a group with locked documents needs one fingerprint', (
      tester,
    ) async {
      await open(tester);
      Future<void> delete() async {
        await tap(tester, find.byTooltip('Opsi grup'));
        await tap(tester, find.text('Hapus grup'));
        await tap(tester, find.text('Hapus beserta isinya'));
      }

      await delete();
      expect(finger.asked, ['Buka 2 dokumen terkunci']);
      expect(find.byType(AlertDialog), findsNothing);
      expect(await left(tester), {'Alwan': 1, 'Budi': 1});

      finger.accepts = true;
      await delete();
      await tap(tester, find.widgetWithText(FilledButton, 'Hapus'));
      expect(finger.asked, hasLength(2));
      expect(await left(tester), isEmpty);
    });
  });

  testWidgets('the editor asks before adding to a locked document', (
    tester,
  ) async {
    const channel = MethodChannel(
      'com.example.coba_aplikasi_flutter/image_processing',
    );
    var asked = 0;
    var accepts = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(channel, (call) async {
            if (call.method != 'authenticateBiometric') return null;
            asked++;
            return accepts;
          });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    late ScanDocument open;
    await tester.runAsync(() async {
      open = await document('Biasa', pages: 2);
      await files.saveDocuments([
        open,
        await document('Rahasia', isLocked: true),
      ]);
    });
    await show(tester, EditorScreen(document: open));

    Future<void> move() async {
      await tap(tester, find.byIcon(LucideIcons.ellipsis));
      await tap(tester, find.text('Pindahkan ke dokumen lain'));
      await tap(tester, find.text('Rahasia'));
    }

    await move();
    expect(asked, 1);
    expect(await left(tester), {'Biasa': 2, 'Rahasia': 1});
    accepts = true;
    await move();
    expect(asked, 2);
    expect(await left(tester), {'Rahasia': 3});
  });

  test('a page taken out of a locked document is locked as well', () async {
    final secret = await document('Rahasia', isLocked: true, pages: 3);
    await files.saveDocuments([secret, await document('Biasa')]);
    final editor = EditorController.fromDocument(
      secret,
      fileService: files,
      autoRenderPreviews: false,
    );
    addTearDown(editor.dispose);
    final moved = await editor.savePagesIntoExistingGroup(
      targetDocumentId: 'doc_Biasa',
      onlyCurrentPage: true,
    );
    expect(moved.isLocked, isTrue);
    final separate = await editor.extractCurrentPageToNewGroup('Sendiri');
    expect(separate!.isLocked, isTrue);
    expect([
      for (final saved in await files.loadDocuments()) saved.isLocked,
    ], everyElement(isTrue));
  });
}
