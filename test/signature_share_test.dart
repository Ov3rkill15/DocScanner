import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:coba_aplikasi_flutter/config/app_theme.dart';
import 'package:coba_aplikasi_flutter/features/signature/signature_library_screen.dart';
import 'package:coba_aplikasi_flutter/models/recipe_extensions.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/signature_export_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:signature/signature.dart';

const _ink = Color(0xFF1C1917);

class _FakeShare extends SharePlatform {
  final List<ShareParams> calls = [];

  @override
  Future<ShareResult> share(ShareParams params) async {
    calls.add(params);
    return const ShareResult('ok', ShareResultStatus.success);
  }
}

/// A diagonal stroke on a phone-sized pad, taller than the old 360 px export.
List<Point> _tallStroke() => [
  Point(const Offset(40, 20), PointType.tap, 1),
  Point(const Offset(150, 300), PointType.move, 1),
  Point(const Offset(300, 520), PointType.move, 1),
];

Future<({int width, int height, Uint8List rgba})> _decode(List<int> png) async {
  final codec = await ui.instantiateImageCodec(Uint8List.fromList(png));
  final image = (await codec.getNextFrame()).image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return (
    width: image.width,
    height: image.height,
    rgba: data!.buffer.asUint8List(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FileService files;
  late SignatureExportService exporter;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('docscanner_sig_');
    files = FileService(baseDirOverride: () async => dir);
    exporter = SignatureExportService(
      outputDirOverride: () async => Directory(p.join(dir.path, 'tmp')),
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<File> saveSignature([int stamp = 1700000000000]) async {
    final png = await SignatureExportService.renderDrawing(
      points: _tallStroke(),
      penColor: _ink,
      penWidth: 2.4,
    );
    final sigDir = await files.getSignaturesDirectory();
    return File(p.join(sigDir.path, 'signature_$stamp.png')).writeAsBytes(png!);
  }

  test(
    'drawing taller than the frame is saved whole inside the 2:1 frame',
    () async {
      final img = await _decode(await (await saveSignature()).readAsBytes());
      expect((img.width, img.height), (1440, 720));

      var top = img.height, bottom = -1;
      for (var y = 0; y < img.height; y++) {
        for (var x = 0; x < img.width; x++) {
          if (img.rgba[(y * img.width + x) * 4 + 3] != 0) {
            if (y < top) top = y;
            bottom = y;
          }
        }
      }
      expect(top, greaterThan(0));
      expect(bottom, lessThan(img.height - 1));
      expect(bottom - top, greaterThan(690));
    },
  );

  test(
    'export crops to ink and honours the background, original untouched',
    () async {
      final source = await saveSignature();
      final before = await source.readAsBytes();

      final clear = await exporter.exportPng(source);
      final white = await exporter.exportPng(
        source,
        background: SignatureBackground.white,
      );
      expect(clear.path, isNot(white.path));

      final clearImg = await _decode(await clear.readAsBytes());
      final whiteImg = await _decode(await white.readAsBytes());
      expect(clearImg.width, lessThan(1440));
      expect(clearImg.rgba.sublist(0, 4), [0, 0, 0, 0]);
      expect(whiteImg.rgba.sublist(0, 4), [255, 255, 255, 255]);
      for (var i = 3; i < whiteImg.rgba.length; i += 4) {
        if (whiteImg.rgba[i] != 255) {
          fail('white export has transparent pixels');
        }
      }
      expect(await source.readAsBytes(), before);
    },
  );

  test(
    'isSignatureInUse detects signatures placed on saved documents',
    () async {
      final used = await saveSignature();
      final unused = await saveSignature(1700000001000);
      await files.saveDocuments([
        ScanDocument(
          id: 'doc_1',
          name: 'Kontrak',
          folderPath: dir.path,
          pages: [
            ScanPage(
              id: 'p_1',
              imagePath: 'a.jpg',
              orderIndex: 0,
              recipe: PageEditRecipeExt.defaultsForSource('a.jpg').copyWith(
                signatures: [
                  SignaturePlacement(
                    id: 's',
                    signaturePngPath: used.path,
                    centerX: 0.5,
                    centerY: 0.5,
                    widthRatio: 0.3,
                    rotationDeg: 0,
                    opacity: 1,
                  ),
                ],
              ),
            ),
          ],
        ),
      ]);
      expect(await files.isSignatureInUse(used.path), isTrue);
      expect(await files.isSignatureInUse(unused.path), isFalse);
    },
  );

  testWidgets('library shares the chosen PNG and deletes after confirmation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final share = _FakeShare();
    SharePlatform.instance = share;

    final source = (await tester.runAsync(saveSignature))!;

    // Each real file/image step needs its own pump to hand control back.
    Future<void> settle() async {
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: SignatureLibraryScreen(
          fileService: files,
          exportService: exporter,
        ),
      ),
    );
    await settle();

    await tester.tap(find.byKey(ValueKey(source.path)));
    await settle();
    await tester.tap(find.text('Latar putih'));
    await tester.pump();
    await tester.ensureVisible(find.text('Bagikan PNG'));
    await tester.tap(find.text('Bagikan PNG'));
    await settle();
    final sharedFile = share.calls.single.files!.single;
    expect(sharedFile.path, endsWith('_putih.png'));
    expect(sharedFile.mimeType, 'image/png');
    expect(File(sharedFile.path).existsSync(), isTrue);
    expect(source.existsSync(), isTrue);

    await tester.ensureVisible(find.byTooltip('Hapus tanda tangan'));
    await tester.tap(find.byTooltip('Hapus tanda tangan'));
    await settle();
    await tester.tap(find.text('Hapus'));
    await settle();
    expect(source.existsSync(), isFalse);
    expect(find.textContaining('Belum ada tanda tangan'), findsOneWidget);
  });
}
