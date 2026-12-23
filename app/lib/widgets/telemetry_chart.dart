import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/mechanics_engine.dart';
import '../theme/manim_theme.dart';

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
  final String curveLabel;
  final Color curveColor;

  const TelemetryStrip({
    super.key,
    required this.metrics,
    required this.curvePoints,
    required this.curveLabel,
    required this.curveColor,
  });

  @override
  Widget build(BuildContext context) {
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
            child: Wrap(
              spacing: 14,
              runSpacing: 6,
              children: metrics.map((m) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      m.label.toUpperCase(),
                      style: const TextStyle(
                        color: ManimColors.muted,
                        fontSize: 9,
                        letterSpacing: 1.1,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      m.value,
                      style: TextStyle(
                        color: m.color,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                );
              }).toList(),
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
                    color: curveColor,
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<TelemetryPoint> points;
  final Color color;

  _SparklinePainter({required this.points, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

    double maxVal = 0.5;
    for (final p in points) {
      maxVal = math.max(maxVal, p.value);
    }

    final linePath = Path();
    final fillPath = Path();

    for (var i = 0; i < points.length; i++) {
      final x = (i / (points.length - 1)) * (size.width - 8) + 4;
      final normalized = (points[i].value / maxVal).clamp(0.0, 1.0);
      final y = size.height - 4 - normalized * (size.height - 14);
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.moveTo(x, size.height - 4);
        fillPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }

    fillPath.lineTo(size.width - 4, size.height - 4);
    fillPath.close();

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
