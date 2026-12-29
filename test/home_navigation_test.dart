import 'dart:async';
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/home/home_screen.dart';
import 'package:coba_aplikasi_flutter/features/pdf_gallery/merge_pdf_sheet.dart';
import 'package:coba_aplikasi_flutter/main.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _SlowLibrary extends FileService {
  final pdfs = Completer<List<File>>();

  @override
  Future<List<File>> listSavedPdfs() => pdfs.future;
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

  testWidgets('only one home screen exists after the app starts', (
    tester,
  ) async {
    await tester.pumpWidget(const DocScannerApp());
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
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
