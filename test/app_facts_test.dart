// What the app says about itself, and the font it brings along.
import 'dart:io';

import 'package:coba_aplikasi_flutter/config/app_theme.dart';
import 'package:coba_aplikasi_flutter/config/app_version.dart';
import 'package:coba_aplikasi_flutter/features/settings/settings_screen.dart';
import 'package:coba_aplikasi_flutter/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final pubspec = File('pubspec.yaml').readAsStringSync();

  test('the version shown is the version in pubspec.yaml', () {
    final version = RegExp(
      r'^version: ([\d.]+)',
      multiLine: true,
    ).firstMatch(pubspec)!;
    expect(appVersion, version[1]);
  });

  test('the shortcut opens this app', () {
    final id = RegExp(
      'applicationId = "([^"]+)"',
    ).firstMatch(File('android/app/build.gradle.kts').readAsStringSync())!;
    final target = RegExp('targetPackage="([^"]+)"').firstMatch(
      File('android/app/src/main/res/xml/shortcuts.xml').readAsStringSync(),
    )!;
    expect(target[1], id[1]);
  });

  testWidgets('Settings shows it', (tester) async {
    tester.view.physicalSize = const Size(411, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('app_facts');
    addTearDown(() => dir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(find.text('DocScanner $appVersion'), findsOne);
    expect(find.textContaining('tidak punya izin internet'), findsOne);
  });

  test('the font is in the app, with the weight that is asked for', () async {
    expect(pubspec, isNot(contains('google_fonts')));
    final fonts = RegExp(
      r'asset: (assets/fonts/\S+\.ttf)\s+weight: (\d+)',
    ).allMatches(pubspec);
    expect(
      [for (final font in fonts) font[2]],
      ['400', '500', '600', '700', '800'],
    );
    for (final font in fonts) {
      final data = ByteData.sublistView(File(font[1]!).readAsBytesSync());
      expect(_weightOf(data), int.parse(font[2]!), reason: font[1]);
    }
    final style = AppTheme.jakarta(tabular: true);
    expect(style.fontFamily, 'PlusJakartaSans');
    expect(style.fontFeatures, const [FontFeature.tabularFigures()]);
  });

  test('the license of the font can be read in the app', () async {
    final entry = await fontLicense().single;
    expect(entry.packages, ['Plus Jakarta Sans']);
    expect(
      entry.paragraphs.map((paragraph) => paragraph.text).join(' '),
      contains('SIL OPEN FONT LICENSE'),
    );
  });
}

/// usWeightClass in the OS/2 table.
int _weightOf(ByteData font) {
  for (var i = 0; i < font.getUint16(4); i++) {
    final record = 12 + i * 16;
    if (font.getUint32(record) == 0x4F532F32) {
      return font.getUint16(font.getUint32(record + 8) + 4);
    }
  }
  throw StateError('no OS/2 table');
}
