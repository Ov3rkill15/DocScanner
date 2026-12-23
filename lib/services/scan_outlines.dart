import '../src/rust/lib.dart';
import '../src/rust/pipeline/recipe.dart';

typedef ScanCrop = ({Point2DArray4 corners, int quarterTurns});

/// Page outlines the in-app camera found or the user corrected, kept until the photo becomes an
/// editor page.
///
/// Every scan entry point passes plain file paths around. Looking the outline up by path lets
/// a new page start already cropped, while the full photo stays available for re-cropping.
class ScanOutlines {
  ScanOutlines._();

  static final Map<String, ScanCrop> _byPath = {};

  static void remember(
    String path,
    List<Point2D> corners, {
    int quarterTurns = 0,
  }) {
    if (corners.length == 4) {
      _byPath[path] = (
        corners: Point2DArray4(List<Point2D>.unmodifiable(corners)),
        quarterTurns: quarterTurns % 4,
      );
    }
  }

  static ScanCrop? of(String path) => _byPath[path];
}
