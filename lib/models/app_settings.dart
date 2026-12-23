import 'package:flutter/material.dart';
import '../src/rust/pipeline/recipe.dart';
import 'compression_level.dart';
import 'recipe_extensions.dart';

/// Persisted v2 user preferences stored in settings.json with full v1 migration support.
class AppSettings {
  final double defaultTargetMb;
  final DocumentFilter defaultFilter;
  final bool showPageNumbers;
  final String? watermarkText;
  final bool autoOcrOnExport;
  final String themePreference; // 'system' | 'light' | 'dark'

  /// Scan with the app's own camera. Off means Google's scanner, which is also used when the own
  /// camera cannot open.
  final bool useInAppCamera;

  const AppSettings({
    this.defaultTargetMb = 2.0,
    this.defaultFilter = DocumentFilter.original,
    this.showPageNumbers = false,
    this.watermarkText,
    this.autoOcrOnExport = true,
    this.themePreference = 'system',
    this.useInAppCamera = true,
  });

  CompressionLevel get nearestPreset =>
      CompressionLevel.fromTargetMb(defaultTargetMb);

  ThemeMode get flutterThemeMode {
    switch (themePreference) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  AppSettings copyWith({
    double? defaultTargetMb,
    DocumentFilter? defaultFilter,
    bool? showPageNumbers,
    String? watermarkText,
    bool clearWatermarkText = false,
    bool? autoOcrOnExport,
    String? themePreference,
    bool? useInAppCamera,
  }) {
    return AppSettings(
      defaultTargetMb:
          (defaultTargetMb ?? this.defaultTargetMb).clamp(0.5, 8.0),
      defaultFilter: defaultFilter ?? this.defaultFilter,
      showPageNumbers: showPageNumbers ?? this.showPageNumbers,
      watermarkText:
          clearWatermarkText ? null : (watermarkText ?? this.watermarkText),
      autoOcrOnExport: autoOcrOnExport ?? this.autoOcrOnExport,
      themePreference: themePreference ?? this.themePreference,
      useInAppCamera: useInAppCamera ?? this.useInAppCamera,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': 2,
        'defaultTargetMb': defaultTargetMb,
        'defaultFilter': defaultFilter.toJsonKey(),
        'showPageNumbers': showPageNumbers,
        'watermarkText': watermarkText,
        'autoOcrOnExport': autoOcrOnExport,
        'themePreference': themePreference,
        'useInAppCamera': useInAppCamera,
      };

  /// Deserializes v2 settings.json and deterministically migrates legacy v1 CompressionLevel keys.
  factory AppSettings.fromJson(Map<String, dynamic> json) {
    double migratedTargetMb = 2.0;
    if (json['defaultTargetMb'] is num) {
      migratedTargetMb = (json['defaultTargetMb'] as num).toDouble();
    } else if (json['useCustomSizeTarget'] == true &&
        json['targetSizeMb'] is num) {
      migratedTargetMb = (json['targetSizeMb'] as num).toDouble();
    } else if (json['compressionLevel'] is String) {
      migratedTargetMb =
          CompressionLevel.fromName(json['compressionLevel'] as String)
              .targetMb;
    }

    final rawTheme = json['themePreference'] as String?;
    final safeTheme =
        (rawTheme == 'light' || rawTheme == 'dark' || rawTheme == 'system')
            ? rawTheme!
            : 'system';

    return AppSettings(
      defaultTargetMb: migratedTargetMb.clamp(0.5, 8.0),
      defaultFilter: parseDocumentFilter(json['defaultFilter'] as String?),
      showPageNumbers: json['showPageNumbers'] as bool? ?? false,
      watermarkText: json['watermarkText'] as String?,
      autoOcrOnExport: json['autoOcrOnExport'] as bool? ?? true,
      themePreference: safeTheme,
      useInAppCamera: json['useInAppCamera'] as bool? ?? true,
    );
  }
}
