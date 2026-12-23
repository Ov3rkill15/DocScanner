import '../src/rust/lib.dart';
import '../services/scan_session.dart';
import '../src/rust/pipeline/recipe.dart';

extension DocumentFilterExt on DocumentFilter {
  String get uiLabel {
    switch (this) {
      case DocumentFilter.original:
        return 'Asli';
      case DocumentFilter.bwPro:
        return 'B&W Pro';
      case DocumentFilter.magicColor:
        return 'Magic Color';
      case DocumentFilter.shadowRemoval:
        return 'Hapus Bayangan';
      case DocumentFilter.grayscale:
        return 'Abu-abu';
    }
  }

  String toJsonKey() => name;
}

/// Parses both v2 camelCase enum names and legacy v1 filterApplied strings.
DocumentFilter parseDocumentFilter(String? raw) {
  if (raw == null || raw.isEmpty) return DocumentFilter.original;
  switch (raw.trim().toLowerCase()) {
    case 'bwpro':
    case 'bw_pro':
    case 'b&w pro':
    case 'b&w':
    case 'bw':
      return DocumentFilter.bwPro;
    case 'magiccolor':
    case 'magic_color':
    case 'magic color':
    case 'magic':
      return DocumentFilter.magicColor;
    case 'shadowremoval':
    case 'shadow_removal':
    case 'hapus bayangan':
      return DocumentFilter.shadowRemoval;
    case 'grayscale':
    case 'gray':
    case 'abu-abu':
      return DocumentFilter.grayscale;
    case 'original':
    case 'asli':
    default:
      return DocumentFilter.original;
  }
}

extension Point2DJsonExt on Point2D {
  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  static Point2D fromJson(Map<String, dynamic> json) => Point2D(
        x: (json['x'] as num?)?.toDouble() ?? 0.0,
        y: (json['y'] as num?)?.toDouble() ?? 0.0,
      );
}

Point2DArray4 makeQuadFromList(List<Point2D> pts) {
  assert(pts.length == 4, 'cropQuad requires 4 corner points');
  return Point2DArray4(List<Point2D>.unmodifiable(pts));
}

List<Map<String, dynamic>>? quadToJson(Point2DArray4? quad) {
  if (quad == null) return null;
  return quad.map((pt) => pt.toJson()).toList();
}

Point2DArray4? quadFromJson(dynamic raw) {
  if (raw is! List || raw.length != 4) return null;
  final pts = raw
      .map((item) => Point2DJsonExt.fromJson(item as Map<String, dynamic>))
      .toList();
  return makeQuadFromList(pts);
}

extension SignaturePlacementJsonExt on SignaturePlacement {
  SignaturePlacement copyWith({
    String? id,
    String? signaturePngPath,
    double? centerX,
    double? centerY,
    double? widthRatio,
    double? rotationDeg,
    int? tintArgb,
    bool clearTint = false,
    double? opacity,
  }) {
    return SignaturePlacement(
      id: id ?? this.id,
      signaturePngPath: signaturePngPath ?? this.signaturePngPath,
      centerX: centerX ?? this.centerX,
      centerY: centerY ?? this.centerY,
      widthRatio: widthRatio ?? this.widthRatio,
      rotationDeg: rotationDeg ?? this.rotationDeg,
      tintArgb: clearTint ? null : (tintArgb ?? this.tintArgb),
      opacity: opacity ?? this.opacity,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'signaturePngPath': signaturePngPath,
        'centerX': centerX,
        'centerY': centerY,
        'widthRatio': widthRatio,
        'rotationDeg': rotationDeg,
        'tintArgb': tintArgb,
        'opacity': opacity,
      };

  static SignaturePlacement fromJson(Map<String, dynamic> json) =>
      SignaturePlacement(
        id: json['id'] as String? ?? 'sig',
        signaturePngPath: json['signaturePngPath'] as String? ?? '',
        centerX: (json['centerX'] as num?)?.toDouble() ?? 0.5,
        centerY: (json['centerY'] as num?)?.toDouble() ?? 0.75,
        widthRatio: (json['widthRatio'] as num?)?.toDouble() ?? 0.30,
        rotationDeg: (json['rotationDeg'] as num?)?.toDouble() ?? 0.0,
        tintArgb: (json['tintArgb'] as num?)?.toInt(),
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      );
}

extension PageEditRecipeExt on PageEditRecipe {
  static PageEditRecipe defaultsForSource(
    String sourcePath, {
    DocumentFilter filter = DocumentFilter.original,
  }) {
    final scanned = ScanSession.cropOf(sourcePath);
    return PageEditRecipe(
      sourcePath: sourcePath,
      cropQuad: scanned?.corners,
      rotationQuarters: scanned?.quarterTurns ?? 0,
      fineAngleDeg: 0.0,
      filter: filter,
      brightness: 0.0,
      contrast: 1.0,
      signatures: const [],
    );
  }

  /// Whether the page looks like the untouched photo, apart from its colours.
  bool get showsWholePhoto =>
      cropQuad == null && rotationQuarters == 0 && fineAngleDeg == 0;

  PageEditRecipe copyWith({
    String? sourcePath,
    Point2DArray4? cropQuad,
    bool clearCropQuad = false,
    int? rotationQuarters,
    double? fineAngleDeg,
    DocumentFilter? filter,
    double? brightness,
    double? contrast,
    List<SignaturePlacement>? signatures,
  }) {
    return PageEditRecipe(
      sourcePath: sourcePath ?? this.sourcePath,
      cropQuad: clearCropQuad ? null : (cropQuad ?? this.cropQuad),
      rotationQuarters: (rotationQuarters ?? this.rotationQuarters) % 4,
      fineAngleDeg: fineAngleDeg ?? this.fineAngleDeg,
      filter: filter ?? this.filter,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      signatures: signatures ?? List<SignaturePlacement>.from(this.signatures),
    );
  }

  Map<String, dynamic> toJson() => {
        'sourcePath': sourcePath,
        'cropQuad': quadToJson(cropQuad),
        'rotationQuarters': rotationQuarters % 4,
        'fineAngleDeg': fineAngleDeg,
        'filter': filter.toJsonKey(),
        'brightness': brightness,
        'contrast': contrast,
        'signatures': signatures.map((s) => s.toJson()).toList(),
      };

  static PageEditRecipe fromJson(
    Map<String, dynamic> json, {
    String? fallbackSourcePath,
  }) {
    return PageEditRecipe(
      sourcePath: (json['sourcePath'] as String?) ?? fallbackSourcePath ?? '',
      cropQuad: quadFromJson(json['cropQuad']),
      rotationQuarters: ((json['rotationQuarters'] as num?)?.toInt() ?? 0) % 4,
      fineAngleDeg: (json['fineAngleDeg'] as num?)?.toDouble() ?? 0.0,
      filter: parseDocumentFilter(json['filter'] as String?),
      brightness: (json['brightness'] as num?)?.toDouble() ?? 0.0,
      contrast: (json['contrast'] as num?)?.toDouble() ?? 1.0,
      signatures: (json['signatures'] as List<dynamic>?)
              ?.map(
                (e) => SignaturePlacementJsonExt.fromJson(
                  e as Map<String, dynamic>,
                ),
              )
              .toList() ??
          const [],
    );
  }

  /// Deterministic 8-char FNV-1a hash of all visual edit fields for thumbnail cache invalidation.
  String get shortHash {
    final sb = StringBuffer()
      ..write(sourcePath)
      ..write('|q:')
      ..write(rotationQuarters % 4)
      ..write('|a:')
      ..write(fineAngleDeg.toStringAsFixed(2))
      ..write('|f:')
      ..write(filter.name)
      ..write('|b:')
      ..write(brightness.toStringAsFixed(2))
      ..write('|c:')
      ..write(contrast.toStringAsFixed(2));
    if (cropQuad != null) {
      for (final pt in cropQuad!) {
        sb
          ..write('|')
          ..write(pt.x.toStringAsFixed(4))
          ..write(',')
          ..write(pt.y.toStringAsFixed(4));
      }
    }
    for (final s in signatures) {
      sb
        ..write('|s:')
        ..write(s.signaturePngPath)
        ..write(',')
        ..write(s.centerX.toStringAsFixed(3))
        ..write(',')
        ..write(s.centerY.toStringAsFixed(3))
        ..write(',')
        ..write(s.widthRatio.toStringAsFixed(3))
        ..write(',')
        ..write(s.rotationDeg.toStringAsFixed(1))
        ..write(',')
        ..write(s.tintArgb ?? 0)
        ..write(',')
        ..write(s.opacity.toStringAsFixed(2));
    }

    int hash = 0x811c9dc5;
    for (final codeUnit in sb.toString().codeUnits) {
      hash ^= (codeUnit & 0xFF);
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }
}
