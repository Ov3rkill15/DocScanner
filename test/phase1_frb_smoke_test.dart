import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:coba_aplikasi_flutter/src/rust/api/imaging_api.dart';

// Minimal valid 1x1 PNG header + data bytes for header dimension FFI test.
final Uint8List _kOneByOnePng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR chunk len 13
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, // 1x1 dimensions
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE,
  0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54,
  0x08, 0xD7, 0x63, 0xF8, 0xFF, 0xFF, 0x3F, 0x00, 0x05, 0xFE, 0x02, 0xFE,
  0xDC, 0xCC, 0x59, 0xE7,
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  setUpAll(() async {
    await RustLib.init();
  });

  test(
    'Phase 1 FFI smoke: getImageDimensions reads header dimensions via Rust',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'docscanner_frb_test_',
      );
      try {
        final pngFile = File('${tempDir.path}${Platform.pathSeparator}one.png');
        await pngFile.writeAsBytes(_kOneByOnePng);

        final dims = await getImageDimensions(path: pngFile.path);
        expect(dims.$1, 1);
        expect(dims.$2, 1);
      } finally {
        await tempDir.delete(recursive: true);
      }
    },
  );
}
