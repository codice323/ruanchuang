import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/manim_theme.dart';
import '../../simulation/engines/mechanics_engine.dart';

class TelemetryMetric {
  final String label;
  final String value;
  final Color color;

  const TelemetryMetric({
    required this.label,
    required this.value,
    required this.color,
  });
}

class TelemetryStrip extends StatelessWidget {
  final List<TelemetryMetric> metrics;
  final List<TelemetryPoint> curvePoints;
  final List<TelemetryPoint> ghostCurvePoints;
  final String curveLabel;
  final Color curveColor;
  final Color ghostCurveColor;
  /// Physical simulation time in seconds. Omitted for circuit telemetry.
  final double? physicalTime;

  static const double wideScreenWidth = 600;

  const TelemetryStrip({
    super.key,
    required this.metrics,
    required this.curvePoints,
    this.ghostCurvePoints = const [],
    required this.curveLabel,
    required this.curveColor,
    this.ghostCurveColor = ManimColors.gold,
    this.physicalTime,
  });

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= wideScreenWidth || screen.width > screen.height;
    final columns = wide ? 4 : 2;
    final rows = wide ? 1 : 2;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: const BoxDecoration(
        color: ManimColors.surface,
        border: Border(
          top: BorderSide(color: ManimColors.line),
          bottom: BorderSide(color: ManimColors.line),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var row = 0; row < rows; row++) ...[
                  if (row > 0) const SizedBox(height: 6),
                  SizedBox(
                    height: 34,
                    child: Row(
                      children: [
                        for (var col = 0; col < columns; col++) ...[
                          if (col > 0) const SizedBox(width: 6),
                          Expanded(
                            child: row * columns + col < metrics.length
                                ? _MetricCell(metric: metrics[row * columns + col])
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 116,
            height: 44,
            decoration: BoxDecoration(
              color: ManimColors.bg,
              border: Border.all(color: ManimColors.line),
              borderRadius: BorderRadius.circular(2),
            ),
            child: Stack(
              children: [
                CustomPaint(
                  size: const Size(116, 44),
                  painter: _SparklinePainter(
                    points: curvePoints,
                    ghostPoints: ghostCurvePoints,
                    color: curveColor,
                    ghostColor: ghostCurveColor,
                  ),
                ),
                Positioned(
                  right: 5,
                  top: 2,
                  child: Text(
                    curveLabel,
                    style: TextStyle(
                      color: curveColor.withValues(alpha: 0.9),
                      fontSize: 8.5,
                      letterSpacing: 0.8,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (physicalTime != null)
                  Positioned(
                    left: 4,
                    bottom: 2,
                    right: 4,
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          't = ${physicalTime!.toStringAsFixed(1)} s',
                          maxLines: 1,
                          style: TextStyle(
                            color: curveColor.withValues(alpha: 0.9),
                            fontSize: 8.5,
                            letterSpacing: 0.8,
                            fontWeight: FontWeight.w600,
                            backgroundColor: ManimColors.bg,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  final TelemetryMetric metric;

  const _MetricCell({required this.metric});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _fitText(
          metric.label.toUpperCase(),
          const TextStyle(
            color: ManimColors.muted,
            fontSize: 9,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 1),
        _fitText(
          metric.value,
          TextStyle(
            color: metric.color,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _fitText(String text, TextStyle style) => SizedBox(
        width: double.infinity,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(text, maxLines: 1, softWrap: false, style: style),
        ),
      );
}

class _SparklinePainter extends CustomPainter {
  final List<TelemetryPoint> points;
  final List<TelemetryPoint> ghostPoints;
  final Color color;
  final Color ghostColor;

  _SparklinePainter({
    required this.points,
    this.ghostPoints = const [],
    required this.color,
    this.ghostColor = ManimColors.gold,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final hasLive = points.length >= 2;
    final hasGhost = ghostPoints.length >= 2;
    if (!hasLive && !hasGhost) return;

    double maxVal = 0.5;
    double minTime = double.infinity;
    double maxTime = 0.5;

    for (final p in points) {
      maxVal = math.max(maxVal, p.value);
      minTime = math.min(minTime, p.time);
      maxTime = math.max(maxTime, p.time);
    }
    for (final p in ghostPoints) {
      maxVal = math.max(maxVal, p.value);
      minTime = math.min(minTime, p.time);
      maxTime = math.max(maxTime, p.time);
    }
    if (!minTime.isFinite) minTime = 0.0;
    // Anchor time axis at 0 when comparing two runs so identical runs overlap exactly
    if (hasGhost) minTime = 0.0;
    final timeSpan = math.max(0.2, maxTime - minTime);

    Offset toPoint(TelemetryPoint p, int idx, int total, bool useTimeAxis) {
      final frac = useTimeAxis
          ? ((p.time - minTime) / timeSpan).clamp(0.0, 1.0)
          : (idx / (total - 1));
      final x = frac * (size.width - 8) + 4;
      final normalized = (p.value / maxVal).clamp(0.0, 1.0);
      final y = size.height - 4 - normalized * (size.height - 14);
      return Offset(x, y);
    }

    // 1. Dashed gold ghost baseline curve
    if (hasGhost) {
      final ghostPaint = Paint()
        ..color = ghostColor.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35
        ..strokeCap = StrokeCap.round;

      for (var i = 1; i < ghostPoints.length; i++) {
        final a = toPoint(ghostPoints[i - 1], i - 1, ghostPoints.length, true);
        final b = toPoint(ghostPoints[i], i, ghostPoints.length, true);
        if (i.isOdd) {
          canvas.drawLine(a, b, ghostPaint);
        }
      }
    }

    if (!hasLive) return;

    // 2. Live curve
    final linePath = Path();
    final fillPath = Path();
    Offset? lastPt;

    for (var i = 0; i < points.length; i++) {
      final pt = toPoint(points[i], i, points.length, hasGhost);
      lastPt = pt;
      if (i == 0) {
        linePath.moveTo(pt.dx, pt.dy);
        fillPath.moveTo(pt.dx, size.height - 4);
        fillPath.lineTo(pt.dx, pt.dy);
      } else {
        linePath.lineTo(pt.dx, pt.dy);
        fillPath.lineTo(pt.dx, pt.dy);
      }
    }

    if (lastPt != null) {
      fillPath.lineTo(lastPt.dx, size.height - 4);
      fillPath.close();
    }

    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.25),
            color.withValues(alpha: 0.01),
          ],
        ).createShader(Offset.zero & size),
    );

    canvas.drawPath(
      linePath,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) => true;
}
