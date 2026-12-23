import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/mechanics_engine.dart';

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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1F2937)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Wrap(
              spacing: 12,
              runSpacing: 6,
              children: metrics.map((m) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      m.label,
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 10,
                      ),
                    ),
                    Text(
                      m.value,
                      style: TextStyle(
                        color: m.color,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 112,
            height: 44,
            child: Stack(
              children: [
                CustomPaint(
                  size: const Size(112, 44),
                  painter: _SparklinePainter(
                    points: curvePoints,
                    color: curveColor,
                  ),
                ),
                Positioned(
                  right: 2,
                  top: 0,
                  child: Text(
                    curveLabel,
                    style: TextStyle(
                      color: curveColor.withValues(alpha: 0.85),
                      fontSize: 9,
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
    final bgRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(8),
    );
    canvas.drawRRect(bgRect, Paint()..color = const Color(0xFF0B1120));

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
            color.withValues(alpha: 0.35),
            color.withValues(alpha: 0.02),
          ],
        ).createShader(Offset.zero & size),
    );

    canvas.drawPath(
      linePath,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) => true;
}
