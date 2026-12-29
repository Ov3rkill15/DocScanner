import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/app_settings.dart';
import '../models/compression_level.dart';

/// Manages persisted AppSettings in `<appDocs>/DocScanner/settings.json` with atomic .tmp writes
/// and a global ValueNotifier so theme changes reflect immediately across the app.
class SettingsService {
  static const String _docsDirName = 'DocScanner';
  static const String _settingsFileName = 'settings.json';

  static final ValueNotifier<AppSettings> notifier = ValueNotifier<AppSettings>(
    const AppSettings(),
  );

  final Future<Directory> Function()? _baseDirOverride;

  SettingsService({Future<Directory> Function()? baseDirOverride})
    : _baseDirOverride = baseDirOverride;

  Future<File> get _settingsFile async {
    final Directory dir;
    if (_baseDirOverride != null) {
      dir = await _baseDirOverride();
    } else {
      final appDir = await getApplicationDocumentsDirectory();
      dir = Directory(p.join(appDir.path, _docsDirName));
    }
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, _settingsFileName));
  }

  Future<AppSettings> loadSettings() async {
    try {
      final file = await _settingsFile;
      if (!await file.exists()) {
        return const AppSettings();
      }
      final content = await file.readAsString();
      if (content.trim().isEmpty) return const AppSettings();
      final decoded = jsonDecode(content) as Map<String, dynamic>;
      final settings = AppSettings.fromJson(decoded);
      if (_baseDirOverride == null) {
        notifier.value = settings;
      }
      return settings;
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> saveSettings(AppSettings settings) async {
    final targetFile = await _settingsFile;
    final tmpFile = File('${targetFile.path}.tmp');
    final encoded = jsonEncode(settings.toJson());

    final raf = await tmpFile.open(mode: FileMode.write);
    try {
      await raf.writeString(encoded);
      await raf.flush();
    } finally {
      await raf.close();
    }

    try {
      await tmpFile.rename(targetFile.path);
    } catch (_) {
      await tmpFile.copy(targetFile.path);
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
    }

    if (_baseDirOverride == null) {
      notifier.value = settings;
    }
  }

  Future<CompressionLevel> loadCompressionLevel() async =>
      (await loadSettings()).nearestPreset;

  Future<void> saveCompressionLevel(CompressionLevel level) async {
    final current = await loadSettings();
    await saveSettings(current.copyWith(defaultTargetMb: level.targetMb));
  }
}
