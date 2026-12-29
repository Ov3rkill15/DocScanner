import 'dart:async';
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/home/home_screen.dart';
import 'package:coba_aplikasi_flutter/features/pdf_gallery/merge_pdf_sheet.dart';
import 'package:coba_aplikasi_flutter/main.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _SlowLibrary extends FileService {
  final pdfs = Completer<List<File>>();

  @override
  Future<List<File>> listSavedPdfs() => pdfs.future;
}

/// Google's scanner delivered [recovered] while no scan was waiting for it.
class _Channel extends NativeScannerChannel {
  List<String> recovered = [];

  @override
  Future<List<String>> getRecoveredScan() async {
    final paths = recovered;
    recovered = [];
    return paths;
  }
}

void main() {
  final folder = Directory.systemTemp.createTempSync('home_test');
  tearDownAll(() => folder.deleteSync(recursive: true));
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => folder.path,
        );
  });

  // The app of an earlier test may have been taken down while it opened the library.
  setUp(FileService.forgetStores);

  testWidgets('only one home screen exists after the app starts', (
    tester,
  ) async {
    await tester.pumpWidget(const DocScannerApp());
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets('pages scanned while Android closed the app are offered', (
    tester,
  ) async {
    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    String photo(String name) =>
        (File('${folder.path}/scan_session/$name')
              ..createSync(recursive: true)
              ..writeAsStringSync('x'))
            .path;

    final channel = _Channel()
      ..recovered = [photo('scan_page_1.jpg'), photo('scan_page_2.jpg')];
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(scannerChannel: channel)),
    );
    await settle();
    expect(find.text('Lanjutkan scan terakhir?'), findsOneWidget);
    expect(find.text('2 halaman belum sempat disimpan.'), findsOneWidget);
    await tester.tap(find.text('Buang'));
    await settle();
    expect(
      File('${folder.path}/scan_session/scan_page_1.jpg').existsSync(),
      isFalse,
    );

    // Coming back without anything new asks nothing, whatever the camera left in the folder.
    photo('scan_page_3.jpg');
    void resume() {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    resume();
    await settle();
    expect(find.text('Lanjutkan scan terakhir?'), findsNothing);

    // The result came after the first check.
    channel.recovered = [photo('scan_page_4.jpg')];
    resume();
    await settle();
    expect(find.text('1 halaman belum sempat disimpan.'), findsOneWidget);
    await tester.tap(find.text('Buang'));
    await settle();
    expect(
      File('${folder.path}/scan_session/scan_page_3.jpg').existsSync(),
      isTrue,
    );
  });

  testWidgets('the merge menu opens before the PDF list is read', (
    tester,
  ) async {
    final library = _SlowLibrary();
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    List<String>? picked;
    unawaited(showMergePdfSheet(context, library).then((p) => picked = p));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Gabung PDF'), findsOneWidget);

    library.pdfs.complete([File('/a.pdf'), File('/b.pdf')]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('b.pdf'));
    await tester.tap(find.text('a.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gabungkan (2 PDF)'));
    await tester.pumpAndSettle();
    expect(picked, ['/b.pdf', '/a.pdf']);
  });
}
