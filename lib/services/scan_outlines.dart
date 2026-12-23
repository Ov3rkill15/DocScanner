import '../src/rust/lib.dart';
import '../src/rust/pipeline/recipe.dart';

/// Page outlines the in-app camera found, kept until the photo becomes an editor page.
///
/// Every scan entry point passes plain file paths around. Looking the outline up by path lets
/// a new page start already cropped, while the full photo stays available for re-cropping.
class ScanOutlines {
  ScanOutlines._();

  static final Map<String, Point2DArray4> _byPath = {};

  static void remember(String path, List<Point2D> corners) {
    if (corners.length == 4) {
      _byPath[path] = Point2DArray4(List<Point2D>.unmodifiable(corners));
    }
  }

  static Point2DArray4? of(String path) => _byPath[path];
}
