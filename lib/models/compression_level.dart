/// Output target-size presets aligned with ExportScreen (Ringan / Seimbang / HD)
/// while remaining backward-compatible with v1 small/medium/large JSON keys.
enum CompressionLevel {
  small(targetMb: 0.8, maxDimension: 1350, quality: 62),
  medium(targetMb: 2.0, maxDimension: 1850, quality: 78),
  large(targetMb: 6.0, maxDimension: 2950, quality: 90);

  const CompressionLevel({
    required this.targetMb,
    required this.maxDimension,
    required this.quality,
  });

  final double targetMb;
  final int maxDimension;
  final int quality;

  String get label {
    switch (this) {
      case CompressionLevel.small:
        return 'Ringan';
      case CompressionLevel.medium:
        return 'Seimbang';
      case CompressionLevel.large:
        return 'HD';
    }
  }

  String get badgeLabel {
    switch (this) {
      case CompressionLevel.small:
        return 'Ringan (0.8 MB)';
      case CompressionLevel.medium:
        return 'Seimbang (2.0 MB)';
      case CompressionLevel.large:
        return 'HD (6.0 MB)';
    }
  }

  String get description {
    switch (this) {
      case CompressionLevel.small:
        return 'Ukuran paling ringkas (~0.8 MB), cocok untuk portal unggah ketat';
      case CompressionLevel.medium:
        return 'Seimbang (~2.0 MB) antara ukuran file dan ketajaman teks';
      case CompressionLevel.large:
        return 'Resolusi tinggi (~6.0 MB), optimal untuk cetak dan arsip';
    }
  }

  /// Whether a file of [bytes] is larger than the chosen size. That happens when the pages would be
  /// unreadable if they were made any smaller.
  static bool isOver(double targetMb, int bytes) =>
      bytes > targetMb * 1024 * 1024;

  static CompressionLevel fromTargetMb(double mb) {
    if ((mb - 0.8).abs() < 0.15) return CompressionLevel.small;
    if ((mb - 6.0).abs() < 0.35) return CompressionLevel.large;
    return CompressionLevel.medium;
  }

  static CompressionLevel fromName(String? name) {
    switch (name?.toLowerCase()) {
      case 'small':
      case 'ringan':
        return CompressionLevel.small;
      case 'large':
      case 'hd':
        return CompressionLevel.large;
      case 'medium':
      case 'seimbang':
      default:
        return CompressionLevel.medium;
    }
  }
}
