import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/camera/scan_pages.dart';
import 'package:coba_aplikasi_flutter/features/editor/editor_controller.dart';
import 'package:coba_aplikasi_flutter/features/id_card/id_card_mode_screen.dart';
import 'package:coba_aplikasi_flutter/models/app_settings.dart';
import 'package:coba_aplikasi_flutter/models/recipe_extensions.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/ocr_service.dart';
import 'package:coba_aplikasi_flutter/services/page_direction.dart';
import 'package:coba_aplikasi_flutter/services/scan_session.dart';
import 'package:coba_aplikasi_flutter/services/settings_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/api/camera_api.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeChannel extends NativeScannerChannel {
  bool permission = false;
  int permissionRequests = 0;
  int googleScans = 0;
  bool previewClosed = false;

  @override
  Future<bool> requestCameraPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  Future<({int textureId, bool isUpright})> openCameraPreview({
    required int width,
    required int height,
  }) async =>
      (textureId: 1, isUpright: false);

  @override
  Future<void> closeCameraPreview() async => previewClosed = true;

  @override
  Future<List<String>> scanDocument() async {
    googleScans++;
    return ['google.jpg'];
  }
}

/// Plays the Rust side: the test decides which events the camera sends.
class _FakeRust implements RustLibApi {
  late StreamController<CameraEvent> events;
  int captures = 0;
  int stops = 0;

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
  Future<bool> crateApiCameraApiCameraCapture() async {
    captures++;
    send(CameraEventKind.shotStarted);
    return true;
  }

  final List<bool> autoCaptures = [];

  @override
  Future<void> crateApiCameraApiCameraSetAutoCapture({
    required bool enabled,
  }) async =>
      autoCaptures.add(enabled);

  @override
  Future<void> crateApiCameraApiCameraStop() async => stops++;

  void send(
    CameraEventKind kind, {
    String? path,
    List<Point2D> quad = const [],
    bool doubtful = false,
    bool blurry = false,
    bool onlyPrint = false,
    bool repeated = false,
    int quarterTurns = 0,
  }) {
    events.add(
      CameraEvent(
        kind: kind,
        quad: quad,
        steadiness: 0.5,
        framesPerSecond: 30,
        analysisMs: 8,
        path: path,
        doubtful: doubtful,
        blurry: blurry,
        onlyPrint: onlyPrint,
        repeated: repeated,
        quarterTurns: quarterTurns,
      ),
    );
  }

  @override
  Future<(int, int)> crateApiImagingApiGetImageDimensions({
    required String path,
  }) async =>
      (1200, 1600);

  @override
  Future<Uint8List> crateApiImagingApiRenderPagePreview({
    required PageEditRecipe recipe,
    required int maxDimension,
    required int jpegQuality,
  }) async {
    previews.add(recipe);
    return _pixel;
  }

  final List<PageEditRecipe> previews = [];

  @override
  Future<String> crateApiImagingApiComposeIdCardA4({
    required PageEditRecipe frontRecipe,
    PageEditRecipe? backRecipe,
    required String outputPath,
  }) async {
    sheets.add((frontRecipe.sourcePath, backRecipe?.sourcePath));
    sheetTurns = (frontRecipe.rotationQuarters, backRecipe?.rotationQuarters);
    return outputPath;
  }

  final List<(String, String?)> sheets = [];
  (int, int?)? sheetTurns;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Reads the front card as lying on its side, and finds no text on the back.
class _FakeOcr extends OcrService {
  @override
  Future<int?> turnsToUpright(PageEditRecipe recipe) async =>
      recipe.sourcePath.endsWith('front.jpg') ? 3 : null;
}

class _FakeLibrary extends FileService {
  List<ScanDocument> documents = [];

  @override
  Future<String> createDocumentFolder(String documentId) async => '/none';

  @override
  Future<List<ScanDocument>> loadDocuments() async => List.of(documents);

  @override
  Future<void> saveDocument(ScanDocument document) async => documents = [
        document,
        for (final other in documents)
          if (other.id != document.id) other,
      ];

  @override
  Future<bool> deleteFile(String filePath) async => true;
}

/// A 1x1 PNG.
final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

const _corners = [
  Point2D(x: 0.1, y: 0.1),
  Point2D(x: 0.9, y: 0.12),
  Point2D(x: 0.92, y: 0.9),
  Point2D(x: 0.08, y: 0.88),
];

void main() {
  final rust = _FakeRust();
  final folder = Directory.systemTemp.createTempSync('camera_test');
  tearDownAll(() => folder.deleteSync(recursive: true));
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    RustLib.initMock(api: rust);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
  });

  setUp(() => PageDirection.readTurns = (_) async => null);
  tearDown(() => SettingsService.notifier.value = const AppSettings());

  Future<List<String>? Function()> startScan(
    WidgetTester tester,
    _FakeChannel channel,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    List<String>? pages;
    scanPages(context, channel).then((p) => pages = p);
    await tester.pumpAndSettle();
    return () => pages;
  }

  testWidgets('Google scanner is used when the own camera is turned off', (
    tester,
  ) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: false);
    final channel = _FakeChannel();
    expect((await startScan(tester, channel))(), ['google.jpg']);
    expect(channel.permissionRequests, 0);
  });

  testWidgets('falls back to Google and says why when the camera cannot open', (
    tester,
  ) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel();
    expect((await startScan(tester, channel))(), ['google.jpg']);
    expect(channel.permissionRequests, 1);
    expect(channel.googleScans, 1);
    expect(find.textContaining('Izin kamera belum diberikan'), findsOneWidget);
  });

  testWidgets('a page still being saved is waited for, then returned cropped', (
    tester,
  ) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    final pages = await startScan(tester, channel);

    rust.send(CameraEventKind.frame, quad: _corners);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Ambil foto'));
    await tester.pumpAndSettle();
    expect(rust.captures, 1);

    await tester.tap(find.text('Selesai'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(pages(), isNull);
    expect(rust.stops, 0);

    rust.send(CameraEventKind.pageReady, path: 'taken.jpg', quad: _corners);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Periksa halaman'), findsOneWidget);
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(pages(), ['taken.jpg']);
    expect(rust.stops, 1);
    expect(channel.previewClosed, isTrue);
    expect(ScanSession.cropOf('taken.jpg')!.corners!.toList(), _corners);
    expect(channel.googleScans, 0);
  });

  testWidgets('leaving with pages asks first', (tester) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    final pages = await startScan(tester, channel);
    rust
      ..send(CameraEventKind.shotStarted)
      ..send(CameraEventKind.pageReady, path: 'unsaved.jpg');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Tutup'));
    await tester.pumpAndSettle();
    expect(find.text('Buang hasil pindaian?'), findsOneWidget);
    await tester.tap(find.text('Buang'));
    await tester.pumpAndSettle();
    expect(pages(), isEmpty);
  });

  testWidgets('a doubtful page is marked and its outline can be set by hand', (
    tester,
  ) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    final pages = await startScan(tester, channel);
    rust
      ..send(CameraEventKind.shotStarted)
      ..send(CameraEventKind.pageReady, path: 'good.jpg', quad: _corners)
      ..send(CameraEventKind.shotStarted)
      ..send(CameraEventKind.pageReady, path: 'unsure.jpg', doubtful: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(find.textContaining('1 halaman perlu dicek'), findsOneWidget);
    await tester.tap(find.text('2. Cek tepi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Atur tepi'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Putar 90 derajat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terapkan'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Kembali'));
    await tester.pumpAndSettle();

    expect(find.textContaining('perlu dicek'), findsNothing);
    expect(find.text('2. Cek tepi'), findsNothing);
    expect(rust.previews.last.cropQuad, isNotNull);
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(pages(), ['good.jpg', 'unsure.jpg']);
    final recipe = PageEditRecipeExt.defaultsForSource('unsure.jpg');
    expect(recipe.cropQuad, isNotNull);
    expect(recipe.rotationQuarters, 1);
  });

  testWidgets(
    'a tapped page opens as it will be saved, not as the whole photo',
    (tester) async {
      SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
      final channel = _FakeChannel()..permission = true;
      await startScan(tester, channel);
      for (final path in ['first.jpg', 'second.jpg']) {
        rust
          ..send(CameraEventKind.shotStarted)
          ..send(CameraEventKind.pageReady, path: path, quad: _corners);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Selesai'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      rust.previews.clear();
      await tester.tap(find.text('1'));
      await tester.pumpAndSettle();
      expect(find.text('Halaman 1 dari 2'), findsOneWidget);
      expect(rust.previews.last.sourcePath, 'first.jpg');
      expect(rust.previews.last.cropQuad!.toList(), _corners);

      await tester.tap(find.text('Putar'));
      await tester.pumpAndSettle();
      expect(rust.previews.last.rotationQuarters, 1);
      expect(ScanSession.cropOf('first.jpg')!.quarterTurns, 1);

      await tester.drag(find.byType(PageView), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Halaman 2 dari 2'), findsOneWidget);
      await tester.tap(find.text('Hapus'));
      await tester.pumpAndSettle();
      expect(find.text('Halaman 1 dari 1'), findsOneWidget);

      await tester.tap(find.text('Hapus'));
      await tester.pumpAndSettle();
      expect(find.text('Buang hasil pindaian?'), findsOneWidget);
      await tester.tap(find.text('Kembali'));
      await tester.pumpAndSettle();
      expect(find.text('Periksa halaman'), findsOneWidget);
    },
  );

  testWidgets('pages turn the way their text reads', (tester) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    PageDirection.readTurns =
        (page) async => page.sourcePath == 'sideways.jpg' ? 1 : null;
    final channel = _FakeChannel()..permission = true;
    final pages = await startScan(tester, channel);
    for (final path in ['sideways.jpg', 'drawing.jpg']) {
      rust
        ..send(CameraEventKind.shotStarted)
        ..send(
          CameraEventKind.pageReady,
          path: path,
          quad: _corners,
          quarterTurns: 3,
        );
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(pages(), ['sideways.jpg', 'drawing.jpg']);
    int turnsOf(String path) =>
        PageEditRecipeExt.defaultsForSource(path).rotationQuarters;
    expect(turnsOf('sideways.jpg'), 0);
    expect(turnsOf('drawing.jpg'), 3);
  });

  testWidgets('a page taken twice can be dropped while scanning', (
    tester,
  ) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    await startScan(tester, channel);
    rust
      ..send(CameraEventKind.shotStarted)
      ..send(CameraEventKind.pageReady, path: 'once.jpg', quad: _corners)
      ..send(CameraEventKind.shotStarted)
      ..send(
        CameraEventKind.pageReady,
        path: 'twice.jpg',
        quad: _corners,
        repeated: true,
      );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('^2 halaman, lihat')), findsOneWidget);
    await tester.tap(find.textContaining('Mirip halaman sebelumnya'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('^1 halaman, lihat')), findsOneWidget);
    expect(find.textContaining('Mirip'), findsNothing);
  });

  testWidgets('a table without page edges asks for more distance', (
    tester,
  ) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    await startScan(tester, channel);
    for (var i = 0; i < 20; i++) {
      rust.send(CameraEventKind.frame, onlyPrint: true);
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('mundurkan sedikit'), findsOneWidget);
    rust.send(CameraEventKind.frame, quad: _corners);
    await tester.pumpAndSettle();
    expect(find.textContaining('mundurkan sedikit'), findsNothing);
  });

  testWidgets('a photo opens in full while scanning, and none is taken then',
      (tester) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    await startScan(tester, channel);
    for (final path in ['one.jpg', 'two.jpg']) {
      rust
        ..send(CameraEventKind.shotStarted)
        ..send(CameraEventKind.pageReady, path: path, quad: _corners);
    }
    await tester.pumpAndSettle();
    rust.autoCaptures.clear();
    await tester.tap(find.bySemanticsLabel(RegExp('^2 halaman, lihat')));
    await tester.pumpAndSettle();
    expect(rust.autoCaptures, [false]);

    await tester.tap(find.bySemanticsLabel('Lihat halaman 2'));
    await tester.pumpAndSettle();
    expect(find.text('Halaman 2 dari 2'), findsOneWidget);
    expect(find.text('Atur tepi'), findsNothing);
    await tester.tap(find.text('Putar'));
    await tester.pumpAndSettle();
    expect(ScanSession.cropOf('two.jpg')!.quarterTurns, 1);

    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(find.text('Halaman 1 dari 1'), findsOneWidget);
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Ambil foto'), findsOneWidget);
    expect(find.text('Hapus 1'), findsNothing);
    expect(rust.autoCaptures, [false, true]);
  });

  testWidgets('pages are dragged into another order, and every place is felt',
      (tester) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    final pages = await startScan(tester, channel);
    for (final path in ['one.jpg', 'two.jpg', 'three.jpg']) {
      rust
        ..send(CameraEventKind.shotStarted)
        ..send(CameraEventKind.pageReady, path: path, quad: _corners);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    final felt = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
        return null;
      },
    );
    final first = tester.getCenter(find.text('1'));
    final third = tester.getCenter(find.text('3'));
    final finger = await tester.startGesture(first);
    await tester.pump(const Duration(milliseconds: 400));
    await finger.moveTo((first + third) / 2);
    await tester.pump(const Duration(milliseconds: 50));
    await finger.moveTo(third);
    await tester.pump(const Duration(milliseconds: 50));
    await finger.up();
    await tester.pumpAndSettle();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    expect(felt, [
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
    ]);

    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(pages(), ['two.jpg', 'three.jpg', 'one.jpg']);
  });

  testWidgets('a page can be removed, brought back, taken again and added', (
    tester,
  ) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    final pages = await startScan(tester, channel);
    void takePage(String path, {bool blurry = false}) => rust
      ..send(CameraEventKind.shotStarted)
      ..send(
        CameraEventKind.pageReady,
        path: path,
        quad: _corners,
        blurry: blurry,
      );
    Future<void> finishScan() async {
      await tester.tap(find.text('Selesai'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
    }

    Future<void> choose(int page, String action) async {
      await tester.tap(find.byTooltip('Pilihan halaman $page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    takePage('one.jpg');
    takePage('blurred.jpg', blurry: true);
    await tester.pumpAndSettle();
    await finishScan();
    expect(find.text('2. Buram'), findsOneWidget);

    await choose(1, 'Hapus halaman');
    expect(find.text('1. Buram'), findsOneWidget);
    await tester.tap(find.text('Urungkan'));
    await tester.pumpAndSettle();
    expect(find.text('2. Buram'), findsOneWidget);

    await choose(2, 'Foto ulang');
    takePage('sharp.jpg');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Periksa halaman'), findsOneWidget);
    expect(find.textContaining('Buram'), findsNothing);

    await tester.tap(find.text('Tambah halaman'));
    await tester.pumpAndSettle();
    takePage('three.jpg');
    await tester.pumpAndSettle();
    await finishScan();

    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(pages(), ['one.jpg', 'sharp.jpg', 'three.jpg']);
    expect(ScanSession.cropOf('blurred.jpg'), isNull);
  });

  test('a fresh scan opens with its cropped picture, not the whole photo', () {
    ScanSession.remember(
      'fresh.jpg',
      corners: _corners,
      quarterTurns: 1,
      thumbnail: _pixel,
    );
    final editor = EditorController.fromImagePaths([
      'fresh.jpg',
    ], autoRenderPreviews: false);
    expect(editor.currentRecipe.showsWholePhoto, isFalse);
    expect(editor.currentRecipe.rotationQuarters, 1);
    expect(editor.quickPictureFor(editor.currentPage), _pixel);
    editor.rotateClockwise();
    expect(editor.quickPictureFor(editor.currentPage), isNull);
    editor.dispose();
  });

  testWidgets(
    'both sides of a card come from one scan and are saved on request',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      addTearDown(tester.view.reset);
      SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
      final library = _FakeLibrary();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                child: const Text('Mulai'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => IdCardModeScreen(
                      fileService: library,
                      ocrService: _FakeOcr(),
                      scannerChannel: _FakeChannel()..permission = true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Mulai'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan').first);
      await tester.pumpAndSettle();
      final front = '${folder.path}/front.jpg';
      final back = '${folder.path}/back.jpg';
      for (final path in [front, back]) {
        rust
          ..send(CameraEventKind.shotStarted)
          ..send(
            CameraEventKind.pageReady,
            path: path,
            quad: _corners,
            blurry: path == back,
          );
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      // The camera closed by itself after two photos.
      expect(find.text('2. Buram'), findsOneWidget);
      expect(find.text('Tambah halaman'), findsNothing);
      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Kembali'));
      await tester.pumpAndSettle();
      expect(find.text('Buang hasil pindaian?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Kembali'));
      await tester.pumpAndSettle();
      expect(library.documents, isEmpty);

      await tester.tap(find.widgetWithText(FilledButton, 'Simpan'));
      // Real file writes only move on outside the test's own clock.
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(rust.sheets.single, (front, back));
      expect(rust.sheetTurns, (3, 0));
      expect(library.documents, hasLength(1));
      expect(find.text('KTP tersimpan di Beranda'), findsOneWidget);
      expect(find.byType(IdCardModeScreen), findsNothing);
    },
  );

  testWidgets('leaving the review asks before discarding', (tester) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel()..permission = true;
    final pages = await startScan(tester, channel);
    rust
      ..send(CameraEventKind.shotStarted)
      ..send(CameraEventKind.pageReady, path: 'page.jpg', quad: _corners);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Tutup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kembali'));
    await tester.pumpAndSettle();
    expect(find.text('Periksa halaman'), findsOneWidget);
    expect(pages(), isNull);

    await tester.tap(find.byTooltip('Tutup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buang'));
    await tester.pumpAndSettle();
    expect(pages(), isEmpty);
  });

  test('the camera setting is saved and is on for existing users', () {
    expect(AppSettings.fromJson(const {}).useInAppCamera, isTrue);
    final saved = const AppSettings(useInAppCamera: false).toJson();
    expect(AppSettings.fromJson(saved).useInAppCamera, isFalse);
  });

  test('a scanned page starts cropped to the outline the camera found', () {
    ScanSession.remember('scanned.jpg', corners: _corners);
    ScanSession.remember('no_page_found.jpg');
    expect(
      PageEditRecipeExt.defaultsForSource('scanned.jpg').cropQuad!.toList(),
      _corners,
    );
    expect(
      PageEditRecipeExt.defaultsForSource('no_page_found.jpg').cropQuad,
      isNull,
    );
  });
}
