import 'dart:io';

import 'package:coba_aplikasi_flutter/services/scan_session.dart';
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _corners = [
  Point2D(x: 0.1, y: 0.1),
  Point2D(x: 0.9, y: 0.12),
  Point2D(x: 0.92, y: 0.9),
  Point2D(x: 0.08, y: 0.88),
];

// Not in the camera test: file writes started inside testWidgets never finish.
void main() {
  final folder = Directory.systemTemp.createTempSync('scan_session_test');
  tearDownAll(() => folder.deleteSync(recursive: true));
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => folder.path,
        );
  });

  late Directory dir;
  String photo(String name) => '${dir.path}/$name';
  setUp(() async {
    dir = await ScanSession.folder();
    for (final entry in dir.listSync()) {
      entry.deleteSync();
    }
  });

  test('are found again with their outline after a restart', () async {
    File(photo('scan_page_2.jpg')).writeAsStringSync('b');
    File(photo('scan_page_1.jpg')).writeAsStringSync('a');
    File(photo('scan_page_1.jpg.view.jpg')).writeAsStringSync('small');
    File(photo('scan_page_9.jpg.view.jpg')).writeAsStringSync('lost');
    File(photo('scan_page_3.part')).writeAsStringSync('half');
    File(photo('outlines.json')).writeAsStringSync(
      '{"scan_page_1.jpg":{"turns":3,"corners":'
      '[[0.1,0.1],[0.9,0.1],[0.9,0.9],[0.1,0.9]]}}',
    );
    expect(await ScanSession.unsaved(), [
      photo('scan_page_1.jpg'),
      photo('scan_page_2.jpg'),
    ]);
    expect(ScanSession.cropOf(photo('scan_page_1.jpg'))!.quarterTurns, 3);
    expect(ScanSession.cropOf(photo('scan_page_1.jpg'))!.corners![2].x, 0.9);
    expect(ScanSession.cropOf(photo('scan_page_2.jpg'))!.corners, isNull);
    expect(File(photo('scan_page_1.jpg.view.jpg')).existsSync(), isTrue);
    expect(File(photo('scan_page_9.jpg.view.jpg')).existsSync(), isFalse);
    expect(File(photo('scan_page_3.part')).existsSync(), isFalse);
  });

  test('are not offered once saved, and are deleted when released', () async {
    for (final name in ['scan_page_1.jpg', 'scan_page_2.jpg']) {
      File(photo(name)).writeAsStringSync('x');
      ScanSession.remember(photo(name), corners: _corners);
    }
    final gallery = File('${folder.path}/gallery.jpg')..writeAsStringSync('g');
    await ScanSession.markSaved([photo('scan_page_1.jpg')]);
    expect(File(photo('scan_page_1.jpg')).existsSync(), isTrue);
    expect(await ScanSession.unsaved(), [photo('scan_page_2.jpg')]);
    expect(File(photo('scan_page_1.jpg')).existsSync(), isFalse);

    await ScanSession.release([photo('scan_page_2.jpg'), gallery.path]);
    expect(await ScanSession.unsaved(), isEmpty);
    expect(gallery.existsSync(), isTrue);
  });

  test('pages the scanner delivers late are added once', () async {
    File(photo('scan_page_1.jpg')).writeAsStringSync('early');
    final search = ScanSession.unsaved();
    final early = ScanSession.addRecovered([photo('scan_page_1.jpg')]);
    expect(await search, [photo('scan_page_1.jpg')]);
    expect(await early, isEmpty);

    // A scan is in progress: this photo is half-written and that one is not known yet.
    File(photo('scan_page_2.part')).writeAsStringSync('half');
    File(photo('scan_page_3.jpg')).writeAsStringSync('camera');
    File(photo('scan_page_4.jpg')).writeAsStringSync('late');
    final late = [photo('scan_page_4.jpg'), photo('scan_page_5.jpg')];
    expect(await ScanSession.addRecovered(late), [photo('scan_page_4.jpg')]);
    expect(await ScanSession.addRecovered(late), isEmpty);
    expect(File(photo('scan_page_2.part')).existsSync(), isTrue);

    // Thrown away like any other scanned page.
    await ScanSession.release([photo('scan_page_1.jpg'), ...late]);
    expect(await ScanSession.unsaved(), [photo('scan_page_3.jpg')]);
  });
}
