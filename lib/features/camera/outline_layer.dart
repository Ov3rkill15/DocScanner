import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../config/app_theme.dart';
import 'camera_controller.dart';

/// Draws the page outline over the preview. Rust sends about 30 outlines a second; this layer
/// glides between them on every screen frame so the outline looks attached to the paper.
class OutlineLayer extends StatefulWidget {
  final ValueListenable<LiveOutline> outline;

  const OutlineLayer({super.key, required this.outline});

  @override
  State<OutlineLayer> createState() => _OutlineLayerState();
}

class _OutlineLayerState extends State<OutlineLayer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _OutlineModel _model = _OutlineModel();
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.outline.addListener(_onOutline);
  }

  @override
  void dispose() {
    widget.outline.removeListener(_onOutline);
    _ticker.dispose();
    _model.dispose();
    super.dispose();
  }

  void _onOutline() {
    _model.target = widget.outline.value;
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (_model.advance(seconds)) _ticker.stop();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _OutlinePainter(_model), size: Size.infinite),
  );
}

class _OutlineModel extends ChangeNotifier {
  LiveOutline target = LiveOutline.none;
  List<Offset> corners = const [];
  double opacity = 0;
  double steadiness = 0;

  /// Moves toward the target; true once there is nothing left to animate.
  bool advance(double seconds) {
    final step = 1 - math.exp(-seconds * 24);
    final goal = [for (final p in target.corners) Offset(p.x, p.y)];
    var remaining = 0.0;
    if (goal.length == 4) {
      if (corners.length != 4 || opacity < 0.05) {
        corners = goal;
      } else {
        corners = [
          for (var i = 0; i < 4; i++) Offset.lerp(corners[i], goal[i], step)!,
        ];
      }
      for (var i = 0; i < 4; i++) {
        remaining = math.max(remaining, (goal[i] - corners[i]).distance);
      }
    }
    final visible = goal.length == 4 ? 1.0 : 0.0;
    opacity += (visible - opacity) * step;
    steadiness += (target.steadiness - steadiness) * step;
    notifyListeners();
    return remaining < 0.0003 &&
        (visible - opacity).abs() < 0.01 &&
        (target.steadiness - steadiness).abs() < 0.01;
  }
}

class _OutlinePainter extends CustomPainter {
  final _OutlineModel model;

  _OutlinePainter(this.model) : super(repaint: model);

  @override
  void paint(Canvas canvas, Size size) {
    if (model.corners.length != 4 || model.opacity < 0.02) return;
    final points = [
      for (final c in model.corners)
        Offset(c.dx * size.width, c.dy * size.height),
    ];
    final path = Path()..addPolygon(points, true);
    final steady = model.steadiness.clamp(0.0, 1.0);
    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.sage.withValues(
          alpha: (0.14 + 0.16 * steady) * model.opacity,
        ),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 + steady
        ..strokeJoin = StrokeJoin.round
        ..color = Color.lerp(
          Colors.white,
          AppColors.sageTextLight,
          steady,
        )!.withValues(alpha: model.opacity),
    );
  }

  @override
  bool shouldRepaint(_OutlinePainter oldDelegate) => oldDelegate.model != model;
}
