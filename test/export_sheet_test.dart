import 'package:coba_aplikasi_flutter/features/export/export_sheet.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/pdf_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/api/pdf_api.dart' as rust;
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Pdf extends PdfService {
  int bytes = 1024;
  List<String> pages = [];
  String title = '';

  @override
  Future<rust.PdfSizeEstimate> estimatePdfSize({
    required List<PageEditRecipe> recipes,
    required double targetSizeMb,
    required bool makeSearchable,
  }) async => rust.PdfSizeEstimate(
    estimatedBytes: BigInt.from(1024 * 1024 * recipes.length),
    effectiveDpi: 140,
    pageCount: recipes.length,
  );

  @override
  Future<rust.PdfBuildResult> buildPdfFromPages({
    required List<ScanPage> pages,
    required String title,
    required double targetSizeMb,
    bool showPageNumbers = false,
    String? watermarkText,
    bool makeSearchable = false,
    String? outputPath,
  }) async {
    this.pages = [for (final page in pages) page.id];
    this.title = title;
    return rust.PdfBuildResult(
      outputPath: '/tmp/$title.pdf',
      finalBytes: BigInt.from(bytes),
      pageCount: pages.length,
      elapsedMs: BigInt.zero,
    );
  }
}

class _Channel extends NativeScannerChannel {
  @override
  Future<String> saveToDownloads({
    required String sourcePath,
    required String fileName,
    String mimeType = 'application/pdf',
  }) async => 'Download';
}

void main() {
  late _Pdf pdf;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    pdf = _Pdf();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExportSheet(
            pages: [
              for (var i = 1; i <= 4; i++)
                ScanPage(id: '$i', imagePath: '$i.jpg'),
            ],
            initialTitle: 'Alwan',
            pdfService: pdf,
            nativeChannel: _Channel(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Simpan ke Perangkat'));
    await tester.pump();
  }

  testWidgets('all pages are exported unless a part is chosen', (tester) async {
    await open(tester);
    await save(tester);
    expect(pdf.pages, ['1', '2', '3', '4']);
    expect(pdf.title, 'Alwan');
  });

  testWidgets('a part of the pages gets its own file', (tester) async {
    await open(tester);
    await tester.tap(find.text('Pilih halaman'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Dari'), '2');
    await tester.enterText(find.widgetWithText(TextField, 'Sampai'), '3');
    await tester.pumpAndSettle();
    expect(find.textContaining('2 dari 4 halaman'), findsOneWidget);
    expect(find.textContaining('2.00 MB'), findsOneWidget);
    await save(tester);
    expect(pdf.pages, ['2', '3']);
    expect(pdf.title, 'Alwan_hal_2-3');
  });

  testWidgets('a PDF above the chosen size says so', (tester) async {
    await open(tester);
    pdf.bytes = 4 * 1024 * 1024;
    await save(tester);
    await tester.pump();
    expect(
      find.textContaining('4.0 MB, lebih besar dari pilihanmu'),
      findsOneWidget,
    );
  });

  testWidgets('the size slider follows the finger', (tester) async {
    await open(tester);
    final slider = find.byType(Slider);
    final before = tester.widget<Slider>(slider).value;
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(37, 0));
    await tester.pump();
    final after = tester.widget<Slider>(slider);
    expect(after.value, greaterThan(before));
    expect(after.divisions, isNull);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
