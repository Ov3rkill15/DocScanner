import 'package:coba_aplikasi_flutter/features/camera/scan_pages.dart';
import 'package:coba_aplikasi_flutter/models/app_settings.dart';
import 'package:coba_aplikasi_flutter/models/recipe_extensions.dart';
import 'package:coba_aplikasi_flutter/services/native_scanner_channel.dart';
import 'package:coba_aplikasi_flutter/services/scan_outlines.dart';
import 'package:coba_aplikasi_flutter/services/settings_service.dart';
import 'package:coba_aplikasi_flutter/src/rust/pipeline/recipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeChannel extends NativeScannerChannel {
  bool permission = false;
  int permissionRequests = 0;
  int googleScans = 0;

  @override
  Future<bool> requestCameraPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  Future<void> closeCameraPreview() async {}

  @override
  Future<List<String>> scanDocument() async {
    googleScans++;
    return ['google.jpg'];
  }
}

void main() {
  tearDown(() => SettingsService.notifier.value = const AppSettings());

  Future<List<String>> scan(WidgetTester tester, _FakeChannel channel) async {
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
    return pages!;
  }

  testWidgets('Google scanner stays the default', (tester) async {
    final channel = _FakeChannel();
    expect(await scan(tester, channel), ['google.jpg']);
    expect(channel.permissionRequests, 0);
  });

  testWidgets('falls back to Google and says why when the camera cannot open',
      (tester) async {
    SettingsService.notifier.value = const AppSettings(useInAppCamera: true);
    final channel = _FakeChannel();
    expect(await scan(tester, channel), ['google.jpg']);
    expect(channel.permissionRequests, 1);
    expect(channel.googleScans, 1);
    expect(find.textContaining('Izin kamera belum diberikan'), findsOneWidget);
  });

  test('the camera setting is saved and is off for existing users', () {
    expect(AppSettings.fromJson(const {}).useInAppCamera, isFalse);
    final saved = const AppSettings(useInAppCamera: true).toJson();
    expect(AppSettings.fromJson(saved).useInAppCamera, isTrue);
  });

  test('a scanned page starts cropped to the outline the camera found', () {
    const corners = [
      Point2D(x: 0.1, y: 0.1),
      Point2D(x: 0.9, y: 0.1),
      Point2D(x: 0.9, y: 0.9),
      Point2D(x: 0.1, y: 0.9),
    ];
    ScanOutlines.remember('scanned.jpg', corners);
    ScanOutlines.remember('no_page_found.jpg', const []);
    expect(
      PageEditRecipeExt.defaultsForSource('scanned.jpg').cropQuad!.toList(),
      corners,
    );
    expect(
      PageEditRecipeExt.defaultsForSource('no_page_found.jpg').cropQuad,
      isNull,
    );
  });
}
