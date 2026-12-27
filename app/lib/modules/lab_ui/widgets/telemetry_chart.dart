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
  final String curveLabel;
  final Color curveColor;
  /// Physical simulation time in seconds. Omitted for circuit telemetry.
  final double? physicalTime;

  static const double wideScreenWidth = 600;

  const TelemetryStrip({
    super.key,
    required this.metrics,
    required this.curvePoints,
    required this.curveLabel,
    required this.curveColor,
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
