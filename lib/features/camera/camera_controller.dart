import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../services/native_scanner_channel.dart';
import '../../services/page_direction.dart';
import '../../services/scan_session.dart';
import '../../src/rust/api/camera_api.dart' as rust;
import '../../src/rust/error.dart';
import '../../src/rust/pipeline/recipe.dart';
import 'captured_page.dart';

/// One preview frame's outline, as Rust reports it.
class LiveOutline {
  final List<Point2D> corners;
  final double steadiness;

  const LiveOutline(this.corners, this.steadiness);

  static const none = LiveOutline([], 0);
}

typedef CameraPreview = ({int textureId, int quarterTurns, double aspectRatio});

/// Connects the camera screen to the Rust camera. Frame updates go through [outline]
/// only, so 30 updates a second never rebuild the screen.
class CameraController extends ChangeNotifier {
  CameraController(this._channel, {this.pageLimit}) {
    _turned = PageDirection.turned.listen(_onTurned);
  }

  final NativeScannerChannel _channel;

  /// The camera is done after this many pages; null for no limit.
  final int? pageLimit;

  final ValueNotifier<LiveOutline> outline = ValueNotifier(LiveOutline.none);

  /// A table fills the view but the edges of its page do not show, so no photo will be taken.
  final ValueNotifier<bool> tooClose = ValueNotifier(false);
  int _framesTooClose = 0;

  /// The last page when it shows the same as the one before it, so it can be dropped at once.
  CapturedPage? repeated;

  final List<CapturedPage> pages = [];
  CameraPreview? preview;
  bool hasTorch = false;
  bool torchOn = false;
  bool autoCapture = true;

  /// Counts photos, so the screen can flash once for each.
  int shotsTaken = 0;

  /// Photos started but not yet saved and cropped.
  int saving = 0;

  bool get isFull => pageLimit != null && pages.length >= pageLimit!;

  /// Set when the camera cannot run; the screen then closes.
  String? unavailable;

  /// Called with a short message when one photo fails.
  void Function(String message)? onShotFailed;

  /// About half a second, so the hint does not flash while a page is being put down.
  static const _framesBeforeHint = 15;

  StreamSubscription<rust.CameraEvent>? _events;
  late final StreamSubscription<String> _turned;
  Future<void> _queue = Future.value();
  bool _disposed = false;

  Future<void> open() => _inOrder(_open);

  Future<void> close() => _inOrder(_close);

  /// Waits for the photos still on their way, closes the camera and returns every page.
  Future<List<CapturedPage>> finish() async {
    await _waitForPhotos();
    await close();
    return List.of(pages);
  }

  /// Opening and closing overlap when the app is switched quickly, so they run one at a time.
  Future<void> _inOrder(Future<void> Function() step) {
    return _queue = _queue
        .then((_) => step())
        .catchError((Object e) => debugPrint('CameraController: $e'));
  }

  void _onTurned(String path) {
    final index = pages.indexWhere((page) => page.path == path);
    final thumbnail = ScanSession.thumbnailOf(path);
    if (index < 0) return;
    if (thumbnail != null) {
      pages[index] = pages[index].withThumbnail(thumbnail);
    }
    _changed();
  }

  Future<void> _open() async {
    if (_disposed || preview != null) return;
    try {
      if (!await _channel.requestCameraPermission()) {
        _fail('Izin kamera belum diberikan');
        return;
      }
      final info = await rust.cameraInfo();
      final texture = await _channel.openCameraPreview(
        width: info.previewWidth,
        height: info.previewHeight,
      );
      final sideways = info.sensorOrientation % 180 != 0;
      final wide = info.previewWidth / info.previewHeight;
      final folder = await ScanSession.folder();
      _events = rust
          .cameraStart(outputDir: folder.path, autoCapture: _takesPages)
          .listen(_onEvent, onError: (Object e) => _fail(_reason(e)));
      hasTorch = info.hasTorch;
      torchOn = false;
      preview = (
        textureId: texture.textureId,
        quarterTurns: texture.isUpright ? 0 : info.sensorOrientation ~/ 90,
        aspectRatio: sideways ? 1 / wide : wide,
      );
      _changed();
    } catch (e) {
      _fail(_reason(e));
    }
  }

  Future<void> _close() async {
    if (preview == null && _events == null) return;
    preview = null;
    outline.value = LiveOutline.none;
    _framesTooClose = 0;
    tooClose.value = false;
    _changed();
    await rust.cameraStop();
    // Photos already taken are still being saved, so keep listening until they arrive.
    await _waitForPhotos();
    // Not awaited: Rust ends the stream, and cancelling must not hold up the next open.
    unawaited(_events?.cancel());
    _events = null;
    await _channel.closeCameraPreview();
  }

  Future<void> _waitForPhotos() async {
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (saving > 0 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    saving = 0;
  }

  void _onEvent(rust.CameraEvent event) {
    switch (event.kind) {
      case rust.CameraEventKind.frame:
        if (preview == null) return;
        outline.value = LiveOutline(event.quad, event.steadiness);
        _framesTooClose = event.onlyPrint ? _framesTooClose + 1 : 0;
        tooClose.value = _framesTooClose >= _framesBeforeHint;
      case rust.CameraEventKind.shotStarted:
        shotsTaken++;
        saving++;
        repeated = null;
        _changed();
      case rust.CameraEventKind.pageReady:
        if (saving > 0) saving--;
        final path = event.path!;
        ScanSession.remember(
          path,
          corners: event.quad,
          quarterTurns: event.quarterTurns,
          thumbnail: event.thumbnail,
        );
        final page = CapturedPage(
          path,
          event.thumbnail,
          // The issue that costs most to miss comes first.
          issue: event.blurry
              ? PageIssue.blurry
              : event.repeated
                  ? PageIssue.repeated
                  : event.doubtful
                      ? PageIssue.outline
                      : null,
        );
        pages.add(page);
        if (event.repeated) repeated = page;
        PageDirection.check(path);
        _changed();
      case rust.CameraEventKind.shotFailed:
        if (saving > 0) saving--;
        _changed();
        if (!_disposed) onShotFailed?.call(event.message ?? 'Foto gagal');
      case rust.CameraEventKind.stopped:
        _fail(event.message ?? 'Kamera berhenti');
    }
  }

  Future<void> capture() => _ignoreClosed(rust.cameraCapture);

  Future<void> focusAt(Point2D point) =>
      _ignoreClosed(() => rust.cameraFocusAt(point: point));

  Future<void> toggleTorch() async {
    final next = !torchOn;
    await _ignoreClosed(() async {
      await rust.cameraSetTorch(enabled: next);
      torchOn = next;
      _changed();
    });
  }

  Future<void> toggleAutoCapture() async {
    autoCapture = !autoCapture;
    _changed();
    await rust.cameraSetAutoCapture(enabled: _takesPages);
  }

  bool _paused = false;
  bool get _takesPages => autoCapture && !_paused;

  /// No page is taken by itself while the user looks at the ones already there.
  Future<void> setPaused(bool paused) async {
    _paused = paused;
    if (preview == null) return;
    await rust.cameraSetAutoCapture(enabled: _takesPages);
  }

  /// Throws every page away, also one that is still being saved.
  Future<void> discard() async {
    await close();
    await ScanSession.release([for (final page in pages) page.path]);
  }

  void removePage(CapturedPage page) {
    pages.removeWhere((p) => p.path == page.path);
    if (repeated?.path == page.path) repeated = null;
    ScanSession.release([page.path]);
    _changed();
  }

  /// A tap can land just as the camera closes, which is not worth an error message.
  Future<void> _ignoreClosed(Future<void> Function() action) async {
    if (preview == null) return;
    try {
      await action();
    } on DocError catch (e) {
      debugPrint('CameraController: $e');
    }
  }

  String _reason(Object error) => switch (error) {
        DocError_CameraFailed(:final field0) => field0,
        _ => 'Kamera baru tidak bisa dibuka',
      };

  void _fail(String reason) {
    debugPrint('CameraController: $reason');
    unavailable = reason;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    unawaited(close());
    unawaited(_turned.cancel());
    _disposed = true;
    super.dispose();
  }
}
