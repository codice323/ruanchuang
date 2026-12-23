import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/circuit_engine.dart';

class CircuitCanvas extends StatelessWidget {
  final CircuitEngine engine;
  final Listenable? repaint;
  final void Function(String switchId) onSwitchToggled;

  const CircuitCanvas({
    super.key,
    required this.engine,
    this.repaint,
    required this.onSwitchToggled,
  });

  _CircuitTransform _computeTransform(Size size) {
    if (engine.elements.isEmpty) {
      return _CircuitTransform(
        scale: 1.0,
        offsetX: size.width / 2,
        offsetY: size.height / 2,
      );
    }
    double minX = double.infinity;
    double maxX = double.negativeInfinity;
    double minY = double.infinity;
    double maxY = double.negativeInfinity;

    for (final e in engine.elements) {
      minX = math.min(minX, math.min(e.x1, e.x2));
      maxX = math.max(maxX, math.max(e.x1, e.x2));
      minY = math.min(minY, math.min(e.y1, e.y2));
      maxY = math.max(maxY, math.max(e.y1, e.y2));
    }

    final spanX = math.max(60.0, maxX - minX);
    final spanY = math.max(60.0, maxY - minY);
    final padX = 76.0;
    final padY = 64.0;
    final scale = math.min(
      (size.width - padX * 2) / spanX,
      (size.height - padY * 2) / spanY,
    ).clamp(0.4, 2.2);

    final midX = (minX + maxX) / 2.0;
    final midY = (minY + maxY) / 2.0;

    return _CircuitTransform(
      scale: scale,
      offsetX: size.width / 2.0 - midX * scale,
      offsetY: size.height / 2.0 - midY * scale,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final transform = _computeTransform(size);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final tap = details.localPosition;
            for (final sw in engine.switches) {
              final p1 = transform.toScreen(sw.x1, sw.y1);
              final p2 = transform.toScreen(sw.x2, sw.y2);
              final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
              if ((tap - mid).distance <= 44.0) {
                onSwitchToggled(sw.id);
                return;
              }
            }
          },
          child: CustomPaint(
            size: size,
            painter: _CircuitPainter(
              engine: engine,
              repaint: repaint,
              transform: transform,
            ),
          ),
        );
      },
    );
  }
}

class _CircuitTransform {
  final double scale;
  final double offsetX;
  final double offsetY;

  const _CircuitTransform({
    required this.scale,
    required this.offsetX,
    required this.offsetY,
  });

  Offset toScreen(double x, double y) => Offset(x * scale + offsetX, y * scale + offsetY);
}

class _CircuitPainter extends CustomPainter {
  final CircuitEngine engine;
  final _CircuitTransform transform;

  _CircuitPainter({
    required this.engine,
    super.repaint,
    required this.transform,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Dark electronics lab background
    final bg = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF0A1220), Color(0xFF102033)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);

    // Subtle breadboard dots
    final dotPaint = Paint()..color = const Color(0xFF1E3A5F).withValues(alpha: 0.45);
    for (double x = 20; x < size.width; x += 24) {
      for (double y = 20; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), 1.2, dotPaint);
      }
    }

    // Draw each circuit element
    for (final e in engine.elements) {
      final p1 = transform.toScreen(e.x1, e.y1);
      final p2 = transform.toScreen(e.x2, e.y2);
      switch (e.type) {
        case CircuitComponentType.wire:
          _drawWire(canvas, p1, p2, e);
          break;
        case CircuitComponentType.voltageSource:
          _drawVoltageSource(canvas, p1, p2, e);
          break;
        case CircuitComponentType.switchComp:
          _drawSwitch(canvas, p1, p2, e);
          break;
        case CircuitComponentType.resistor:
          _drawResistor(canvas, p1, p2, e);
          break;
      }

      // Draw animated current particles if current is flowing
      if (e.currentA.abs() > 1e-4) {
        _drawCurrentDots(canvas, p1, p2, e.currentA);
      }
    }

    // Draw terminal solder joints
    final jointFill = Paint()..color = const Color(0xFF38BDF8);
    final jointRing = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    for (final e in engine.elements) {
      for (final p in [
        transform.toScreen(e.x1, e.y1),
        transform.toScreen(e.x2, e.y2),
      ]) {
        canvas.drawCircle(p, 4.5, jointFill);
        canvas.drawCircle(p, 4.5, jointRing);
      }
    }

    // Interactive hint badge
    final switches = engine.switches;
    final hintText = switches.isNotEmpty
        ? '点击开关 ${switches.map((s) => s.id).join(" / ")} 切换闭合/断开'
        : '拖动下方滑块调节电源电压与电阻阻值';
    _drawBadge(
      canvas,
      hintText,
      Offset(size.width / 2, size.height - 16),
      const Color(0xFF94A3B8),
    );
  }

  void _drawWire(Canvas canvas, Offset p1, Offset p2, CircuitElement e) {
    final active = e.currentA.abs() > 1e-4;
    final paint = Paint()
      ..color = active ? const Color(0xFF22C55E) : const Color(0xFF64748B)
      ..strokeWidth = active ? 3.2 : 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(p1, p2, paint);
  }

  void _drawVoltageSource(Canvas canvas, Offset p1, Offset p2, CircuitElement e) {
    final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
    final vec = p2 - p1;
    final len = vec.distance;
    if (len < 1) return;
    final u = vec / len;
    final perp = Offset(-u.dy, u.dx);

    final wirePaint = Paint()
      ..color = const Color(0xFF94A3B8)
      ..strokeWidth = 2.8;

    final gap = 12.0;
    canvas.drawLine(p1, mid - u * gap, wirePaint);
    canvas.drawLine(mid + u * gap, p2, wirePaint);

    // Negative short thick plate (near p1)
    canvas.drawLine(
      mid - u * gap - perp * 11,
      mid - u * gap + perp * 11,
      Paint()
        ..color = const Color(0xFF60A5FA)
        ..strokeWidth = 4.2
        ..strokeCap = StrokeCap.round,
    );

    // Positive long thin plate (near p2)
    canvas.drawLine(
      mid + u * gap - perp * 20,
      mid + u * gap + perp * 20,
      Paint()
        ..color = const Color(0xFFEF4444)
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );

    _drawBadge(
      canvas,
      '${e.id} ${e.value.toStringAsFixed(1)}V',
      mid - perp * 42,
      const Color(0xFFFCA5A5),
    );
  }

  void _drawSwitch(Canvas canvas, Offset p1, Offset p2, CircuitElement e) {
    final vec = p2 - p1;
    final len = vec.distance;
    if (len < 1) return;
    final u = vec / len;
    final perp = Offset(-u.dy, u.dx);

    final leadEnd1 = p1 + u * (len * 0.28);
    final leadStart2 = p2 - u * (len * 0.28);

    final wirePaint = Paint()
      ..color = e.isClosed ? const Color(0xFF22C55E) : const Color(0xFF94A3B8)
      ..strokeWidth = 2.8;
    canvas.drawLine(p1, leadEnd1, wirePaint);
    canvas.drawLine(leadStart2, p2, wirePaint);

    // Switch arm
    final armEnd = e.isClosed ? leadStart2 : (leadStart2 - perp * 22);
    canvas.drawLine(
      leadEnd1,
      armEnd,
      Paint()
        ..color = e.isClosed ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24)
        ..strokeWidth = 3.6
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawCircle(leadEnd1, 4, Paint()..color = Colors.white);
    canvas.drawCircle(leadStart2, 4, Paint()..color = Colors.white);

    final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
    _drawBadge(
      canvas,
      '${e.id} ${e.isClosed ? "闭合" : "断开"}',
      mid - perp * 28,
      e.isClosed ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24),
    );
  }

  void _drawResistor(Canvas canvas, Offset p1, Offset p2, CircuitElement e) {
    final vec = p2 - p1;
    final len = vec.distance;
    if (len < 1) return;
    final u = vec / len;
    final perp = Offset(-u.dy, u.dx);
    final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);

    final bodyHalf = math.min(28.0, len * 0.30);
    final startBody = mid - u * bodyHalf;
    final endBody = mid + u * bodyHalf;

    final wirePaint = Paint()
      ..color = e.currentA.abs() > 1e-4
          ? const Color(0xFF22C55E)
          : const Color(0xFF94A3B8)
      ..strokeWidth = 2.8;
    canvas.drawLine(p1, startBody, wirePaint);
    canvas.drawLine(endBody, p2, wirePaint);

    // IEC rectangle resistor body
    final bodyPath = Path()
      ..moveTo(startBody.dx - perp.dx * 11, startBody.dy - perp.dy * 11)
      ..lineTo(endBody.dx - perp.dx * 11, endBody.dy - perp.dy * 11)
      ..lineTo(endBody.dx + perp.dx * 11, endBody.dy + perp.dy * 11)
      ..lineTo(startBody.dx + perp.dx * 11, startBody.dy + perp.dy * 11)
      ..close();

    canvas.drawPath(bodyPath, Paint()..color = const Color(0xFF1E293B));
    canvas.drawPath(
      bodyPath,
      Paint()
        ..color = const Color(0xFFF59E0B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    // Label resistor Ohms + live voltage drop
    final isHorizontal = (p2.dx - p1.dx).abs() > (p2.dy - p1.dy).abs();
    final labelOffset = isHorizontal ? const Offset(0, -28) : const Offset(48, 0);
    final vDrop = e.voltageDropV.abs().toStringAsFixed(1);
    _drawBadge(
      canvas,
      '${e.id} ${e.value.toStringAsFixed(0)}Ω (${vDrop}V)',
      mid + labelOffset,
      const Color(0xFFFDE68A),
    );
  }

  void _drawCurrentDots(Canvas canvas, Offset p1, Offset p2, double currentA) {
    final start = currentA >= 0 ? p1 : p2;
    final end = currentA >= 0 ? p2 : p1;
    final dist = (end - start).distance;
    final count = math.max(2, (dist / 36).round());

    final glowPaint = Paint()
      ..color = const Color(0xFFFACC15).withValues(alpha: 0.35);
    final corePaint = Paint()..color = const Color(0xFFFEF08A);

    for (var i = 0; i < count; i++) {
      final t = (i / count + engine.electronPhase) % 1.0;
      final pt = Offset.lerp(start, end, t)!;
      canvas.drawCircle(pt, 5.5, glowPaint);
      canvas.drawCircle(pt, 2.8, corePaint);
    }
  }

  void _drawBadge(Canvas canvas, String text, Offset center, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final topLeft = Offset(center.dx - tp.width / 2, center.dy - tp.height / 2);
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(topLeft.dx - 6, topLeft.dy - 2, tp.width + 12, tp.height + 4),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      rect,
      Paint()..color = const Color(0xFF0F172A).withValues(alpha: 0.84),
    );
    tp.paint(canvas, topLeft);
  }

  @override
  bool shouldRepaint(covariant _CircuitPainter oldDelegate) => true;
}
