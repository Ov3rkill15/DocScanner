import 'dart:io';

import 'package:coba_aplikasi_flutter/config/app_theme.dart';
import 'package:coba_aplikasi_flutter/features/home/home_screen.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/settings_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// Walks through the whole course > class > paper > person flow on the real screens, with the real
/// image code; only the scanner itself is replaced.
void main() {
  final dir = Directory.systemTemp.createTempSync('group_flow');
  var scans = 0;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await RustLib.init();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.example.coba_aplikasi_flutter/image_processing'),
      (call) async {
        if (call.method != 'scanDocument') return null;
        final page = img.Image(width: 400, height: 560)
          ..clear(img.ColorRgb8(250, 250, 250));
        img.fillRect(page,
            x1: 40, y1: 60, x2: 300, y2: 70, color: img.ColorRgb8(20, 20, 20));
        return [
          for (var i = 0; i < 4; i++)
            (File(p.join(dir.path, 'photo_${scans++}.jpg'))
                  ..writeAsBytesSync(img.encodeJpg(page)))
                .path,
        ];
      },
    );
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  testWidgets('scanning a class of people into groups', (tester) async {
    SettingsService.notifier.value =
        SettingsService.notifier.value.copyWith(useInAppCamera: false);
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Future<void> settle() async {
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 8)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
    }

    Future<void> tap(String text) async {
      await tester.tap(find.text(text).last);
      await settle();
    }

    Future<void> newGroup(String name) async {
      await tap('Grup baru');
      await tester.enterText(find.byType(TextField).last, name);
      await tap('Buat');
    }

    Future<void> scanNext(String button) async {
      await tap(button);
      await tester.tap(find.text('Simpan').last);
      await settle();
      await tap('Simpan Saja');
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const HomeScreen(enablePlatformChecks: false),
      ),
    );
    await settle();
    await newGroup('Asdos');
    await newGroup('Kelas A');
    await tap('Kelas A');
    await newGroup('Dokumen 1');
    await newGroup('Dokumen 2');
    await tap('Daftar nama');
    await tester.enterText(
      find.byType(TextField),
      [for (var i = 1; i <= 40; i++) '$i\tMahasiswa $i'].join('\n'),
    );
    await tester.pump();
    await tap('Simpan daftar');
    expect(find.text('40 nama'), findsOneWidget);

    await tap('Dokumen 1');
    await scanNext('Scan Mahasiswa 1');
    expect(find.text('4 lembar'), findsOneWidget);
    await scanNext('Scan Mahasiswa 2');
    expect(find.text('4 lembar'), findsNWidgets(2));
    // The third person is absent.
    await scanNext('Mahasiswa 4');
    expect(find.text('Scan Mahasiswa 5'), findsOneWidget);

    await tester.tap(find.byTooltip('Opsi Mahasiswa 2'));
    await settle();
    await tap('Ganti nama');
    await tester.enterText(find.byType(TextField).last, 'Bella');
    await tap('Simpan');
    expect(find.text('Bella'), findsOneWidget);
    await tester.pageBack();
    await settle();
    expect(find.text('3 sudah discan'), findsOneWidget);
    await tap('Dokumen 2');
    expect(find.text('Bella'), findsOneWidget);

    // The app starts again.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const HomeScreen(enablePlatformChecks: false),
      ),
    );
    await settle();
    expect(find.text('1 grup, 3 sudah discan'), findsOneWidget);
    expect(find.text('Terbaru'), findsNothing);
    final saved = await tester.runAsync(() => FileService().loadDocuments());
    expect(saved!.map((d) => (d.name, d.pageCount)).toSet(),
        {('Mahasiswa 1', 4), ('Bella', 4), ('Mahasiswa 4', 4)});
    for (final page in saved.expand((d) => d.pages)) {
      expect(File(page.imagePath).existsSync(), isTrue);
    }
    expect(tester.takeException(), isNull);
  });
}
