// What the tests of whole screens share: an empty library in a temporary folder, documents to put
// in it, and taps that wait for the files as well as the animations.
import 'dart:convert';
import 'dart:io';

import 'package:coba_aplikasi_flutter/config/app_theme.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _NoRust implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A picture of one pixel that Flutter can decode.
final onePixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

late Directory libraryFolder;

/// Gives every test its own empty library. Call it first in `main`.
void useTemporaryLibrary() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The letters of the test font are so wide that nothing fits.
    final font = FontLoader('PlusJakartaSans');
    for (final weight in [
      'Regular',
      'Medium',
      'SemiBold',
      'Bold',
      'ExtraBold',
    ]) {
      font.addFont(rootBundle.load('assets/fonts/PlusJakartaSans-$weight.ttf'));
    }
    await font.load();
    RustLib.initMock(api: _NoRust());
  });
  setUp(() {
    libraryFolder = Directory.systemTemp.createTempSync('screens');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => libraryFolder.path,
        );
  });
  tearDown(() => libraryFolder.deleteSync(recursive: true));
}

Future<ScanDocument> makeDocument(
  FileService files,
  String name, {
  int pages = 1,
  int bytes = 10,
  String category = DocumentCategories.document,
  List<String> tags = const [],
  String? groupId,
  bool isLocked = false,
  DateTime? updatedAt,
}) async {
  final id = 'doc_${name.replaceAll(' ', '_')}';
  final folder = await files.createDocumentFolder(id);
  return ScanDocument(
    id: id,
    name: name,
    folderPath: folder,
    category: category,
    tags: tags,
    groupId: groupId,
    isLocked: isLocked,
    updatedAt: updatedAt,
    pages: [
      for (var i = 0; i < pages; i++)
        ScanPage(
          id: 'p_${id}_$i',
          imagePath: (File(
            p.join(folder, 'orig_$i.jpg'),
          )..writeAsBytesSync(List.filled(bytes, 0))).path,
        ),
    ],
  );
}

extension ScreenTester on WidgetTester {
  /// Lets files be read and written, and animations end.
  Future<void> settle() async {
    for (var i = 0; i < 45; i++) {
      await runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> show(
    Widget screen, {
    Size size = const Size(620, 1600),
    ThemeData? theme,
  }) async {
    view.physicalSize = size;
    view.devicePixelRatio = 1;
    addTearDown(view.reset);
    await pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: theme ?? AppTheme.lightTheme,
        home: screen,
      ),
    );
    await settle();
  }

  Future<void> tapOn(Finder target) async {
    await tap(target);
    await settle();
  }

  /// The top edge of [text] on the screen, to compare what is above what.
  double topOf(String text) => getTopLeft(find.text(text)).dy;
}
