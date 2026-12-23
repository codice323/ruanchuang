import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:forge2d/forge2d.dart' show Vector2;

import '../engine/mechanics_engine.dart';

class MechanicsCanvas extends StatelessWidget {
  final MechanicsEngine engine;
  final Listenable? repaint;
  final bool showVectors;
  final bool showTrails;
  final VoidCallback onInteractionChanged;

  const MechanicsCanvas({
    super.key,
    required this.engine,
    this.repaint,
    required this.showVectors,
    required this.showTrails,
    required this.onInteractionChanged,
  });

  /// Compute world-to-screen transform so all 6 preset scenes fit comfortably.
  _ViewportTransform _computeTransform(Size size) {
    const worldSpanX = 10.6;
    const worldSpanY = 7.8;
    final scale = math.min(size.width / worldSpanX, size.height / worldSpanY);
    final centerYOffset = engine.scene.category == 'pulley' ? 0.56 : 0.54;
    return _ViewportTransform(
      scale: scale,
      origin: Offset(size.width * 0.5, size.height * centerYOffset),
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
          onPanStart: (details) {
            final worldPt = transform.toWorld(details.localPosition);
            if (engine.startDrag(worldPt)) {
              onInteractionChanged();
            }
          },
          onPanUpdate: (details) {
            if (engine.draggedBodyId != null) {
              engine.updateDrag(transform.toWorld(details.localPosition));
            }
          },
          onPanEnd: (_) {
            engine.endDrag();
            onInteractionChanged();
          },
          onPanCancel: () {
            engine.endDrag();
            onInteractionChanged();
          },
          child: CustomPaint(
            size: size,
            painter: _MechanicsPainter(
              engine: engine,
              repaint: repaint,
              transform: transform,
              showVectors: showVectors,
              showTrails: showTrails,
            ),
          ),
        );
      },
    );
  }
}

class _ViewportTransform {
  final double scale;
  final Offset origin;

  const _ViewportTransform({required this.scale, required this.origin});

  Offset toScreen(Vector2 world) {
    return Offset(
      origin.dx + world.x * scale,
      origin.dy - world.y * scale,
    );
  }

  Vector2 toWorld(Offset screen) {
    return Vector2(
      (screen.dx - origin.dx) / scale,
      (origin.dy - screen.dy) / scale,
    );
  }
}

class _MechanicsPainter extends CustomPainter {
  final MechanicsEngine engine;
  final _ViewportTransform transform;
  final bool showVectors;
  final bool showTrails;

  _MechanicsPainter({
    required this.engine,
    super.repaint,
    required this.transform,
    required this.showVectors,
    required this.showTrails,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Scientific dark-slate lab backdrop
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF0B1120), Color(0xFF131D35)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bgPaint);

    // 2. Coordinate grid (1 meter spacing)
    _drawGrid(canvas, size);

    final bodies = engine.getBodySnapshots();
    final joints = engine.getJointSnapshots();

    // 3. Motion trajectory trails
    if (showTrails) {
      _drawTrails(canvas);
    }

    // 4. Ropes / Strings / Joints (drawn underneath bodies for pulley & pendulum)
    _drawJoints(canvas, joints);

    // 5. Rigid bodies
    for (final body in bodies) {
      _drawBody(canvas, body);
    }

    // 6. Pivot pins (drawn on top of lever / pulley wheel)
    _drawJointPins(canvas, joints);

    // 7. Force & Velocity vectors
    if (showVectors) {
      for (final body in bodies) {
        if (body.spec.bodyType == 'dynamic') {
          _drawVectors(canvas, body);
        }
      }
    }

    // 8. Legend badge in top-right corner
    if (showVectors) {
      _drawVectorLegend(canvas, size);
    }
  }

  void _drawGrid(Canvas canvas, Size size) {
    final minorPaint = Paint()
      ..color = const Color(0xFF1E293B).withValues(alpha: 0.75)
      ..strokeWidth = 1.0;
    final axisPaint = Paint()
      ..color = const Color(0xFF334155)
      ..strokeWidth = 1.3;

    final minWorldX = ((-transform.origin.dx) / transform.scale).floor();
    final maxWorldX = ((size.width - transform.origin.dx) / transform.scale).ceil();
    final minWorldY = ((transform.origin.dy - size.height) / transform.scale).floor();
    final maxWorldY = (transform.origin.dy / transform.scale).ceil();

    for (var x = minWorldX; x <= maxWorldX; x++) {
      final sx = transform.origin.dx + x * transform.scale;
      canvas.drawLine(
        Offset(sx, 0),
        Offset(sx, size.height),
        x == 0 ? axisPaint : minorPaint,
      );
    }
    for (var y = minWorldY; y <= maxWorldY; y++) {
      final sy = transform.origin.dy - y * transform.scale;
      canvas.drawLine(
        Offset(0, sy),
        Offset(size.width, sy),
        y == 0 ? axisPaint : minorPaint,
      );
    }

    // Subtle 1m scale bar in bottom-left
    final barStart = Offset(14, size.height - 14);
    final barEnd = Offset(14 + transform.scale, size.height - 14);
    final scalePaint = Paint()
      ..color = const Color(0xFF94A3B8)
      ..strokeWidth = 1.6;
    canvas.drawLine(barStart, barEnd, scalePaint);
    canvas.drawLine(barStart + const Offset(0, -4), barStart + const Offset(0, 4), scalePaint);
    canvas.drawLine(barEnd + const Offset(0, -4), barEnd + const Offset(0, 4), scalePaint);
    _drawText(
      canvas,
      '1 m',
      Offset((barStart.dx + barEnd.dx) / 2, barStart.dy - 14),
      color: const Color(0xFF94A3B8),
      fontSize: 10,
    );
  }

  void _drawTrails(Canvas canvas) {
    for (final entry in engine.trails.entries) {
      final pts = entry.value;
      if (pts.length < 2) continue;
      for (var i = 1; i < pts.length; i++) {
        final alpha = (i / pts.length) * 0.65;
        final paint = Paint()
          ..color = const Color(0xFF38BDF8).withValues(alpha: alpha)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(
          transform.toScreen(pts[i - 1]),
          transform.toScreen(pts[i]),
          paint,
        );
      }
    }
  }

  void _drawJoints(Canvas canvas, List<JointSnapshot> joints) {
    final ropePaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    for (final j in joints) {
      if (j.spec.type == 'pulley' &&
          j.groundAnchorA != null &&
          j.groundAnchorB != null) {
        final sA = transform.toScreen(j.anchorA);
        final sGA = transform.toScreen(j.groundAnchorA!);
        final sB = transform.toScreen(j.anchorB);
        final sGB = transform.toScreen(j.groundAnchorB!);

        canvas.drawLine(sA, sGA, ropePaint);
        canvas.drawLine(sB, sGB, ropePaint);
        canvas.drawLine(sGA, sGB, ropePaint);
      } else if (j.spec.type == 'distance') {
        canvas.drawLine(
          transform.toScreen(j.anchorA),
          transform.toScreen(j.anchorB),
          ropePaint,
        );
      }
    }
  }

  void _drawJointPins(Canvas canvas, List<JointSnapshot> joints) {
    final pinFill = Paint()..color = const Color(0xFFFACC15);
    final pinBorder = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    for (final j in joints) {
      if (j.spec.type == 'revolute' || j.spec.type == 'distance') {
        final pt = transform.toScreen(j.anchorA);
        canvas.drawCircle(pt, 5.5, pinFill);
        canvas.drawCircle(pt, 5.5, pinBorder);
      }
    }
  }

  void _drawBody(Canvas canvas, BodySnapshot snap) {
    final baseColor = _parseHexColor(snap.spec.color);
    final isDragged = engine.draggedBodyId == snap.spec.id;

    final fillPaint = Paint()
      ..color = isDragged
          ? Color.lerp(baseColor, Colors.white, 0.25)!
          : baseColor.withValues(alpha: snap.spec.bodyType == 'static' ? 0.85 : 0.94);

    final borderPaint = Paint()
      ..color = isDragged ? const Color(0xFF38BDF8) : Colors.white.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = isDragged ? 2.6 : 1.5;

    final center = transform.toScreen(snap.position);

    if (snap.spec.shape == 'circle') {
      final radiusPx = math.max(8.0, snap.spec.radius * transform.scale);
      canvas.drawCircle(center, radiusPx, fillPaint);
      canvas.drawCircle(center, radiusPx, borderPaint);

      // Draw rotation spoke or pulley groove
      if (snap.spec.id.contains('pulley')) {
        final groovePaint = Paint()
          ..color = const Color(0xFFCBD5E1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;
        canvas.drawCircle(center, radiusPx * 0.65, groovePaint);
        canvas.drawCircle(center, 4.0, Paint()..color = const Color(0xFFFACC15));
      } else {
        final spokeEnd = Offset(
          center.dx + math.cos(-snap.angle) * radiusPx * 0.85,
          center.dy + math.sin(-snap.angle) * radiusPx * 0.85,
        );
        canvas.drawLine(
          center,
          spokeEnd,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.55)
            ..strokeWidth = 1.6,
        );
      }
    } else if (snap.worldVertices.isNotEmpty) {
      final path = Path();
      final first = transform.toScreen(snap.worldVertices.first);
      path.moveTo(first.dx, first.dy);
      for (var i = 1; i < snap.worldVertices.length; i++) {
        final p = transform.toScreen(snap.worldVertices[i]);
        path.lineTo(p.dx, p.dy);
      }
      path.close();
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, borderPaint);
    }

    // Label placement
    Offset labelPos = center;
    if (snap.spec.shape == 'polygon' && snap.worldVertices.length >= 3) {
      double sx = 0, sy = 0;
      for (final v in snap.worldVertices) {
        final p = transform.toScreen(v);
        sx += p.dx;
        sy += p.dy;
      }
      labelPos = Offset(sx / snap.worldVertices.length, sy / snap.worldVertices.length);
    } else if (snap.spec.shape == 'circle' && snap.spec.radius < 0.48) {
      labelPos = center + Offset(0, -snap.spec.radius * transform.scale - 14);
    }

    _drawText(
      canvas,
      snap.spec.label,
      labelPos,
      color: Colors.white,
      fontSize: 11,
      withBackdrop: true,
    );
  }

  void _drawVectors(Canvas canvas, BodySnapshot snap) {
    final origin = transform.toScreen(snap.position);

    // 1. Gravity vector G = mg (amber-orange downward)
    final gMag = snap.gravityForce.length;
    if (gMag > 0.1) {
      final gLen = (18.0 + gMag * 1.15).clamp(22.0, 72.0);
      final gEnd = origin + Offset(0, gLen);
      _drawArrow(
        canvas,
        origin,
        gEnd,
        const Color(0xFFF59E0B),
        'G=${gMag.toStringAsFixed(1)}N',
        labelOffset: const Offset(28, -4),
      );
    }

    // 2. Velocity vector v (cyan)
    final vMag = snap.velocity.length;
    if (vMag > 0.15) {
      final dir = Offset(snap.velocity.x, -snap.velocity.y) / vMag;
      final vLen = (16.0 + vMag * 11.0).clamp(20.0, 80.0);
      final vEnd = origin + dir * vLen;
      _drawArrow(
        canvas,
        origin,
        vEnd,
        const Color(0xFF38BDF8),
        'v=${vMag.toStringAsFixed(1)}m/s',
        labelOffset: const Offset(0, -14),
      );
    }

    // 3. Net force vector F_net = ma (emerald)
    final fMag = snap.netForce.length;
    if (fMag > 0.4) {
      final dir = Offset(snap.netForce.x, -snap.netForce.y) / fMag;
      final fLen = (16.0 + fMag * 1.3).clamp(20.0, 74.0);
      final fEnd = origin + dir * fLen;
      _drawArrow(
        canvas,
        origin,
        fEnd,
        const Color(0xFF34D399),
        'F=${fMag.toStringAsFixed(1)}N',
        labelOffset: const Offset(0, 14),
      );
    }
  }

  void _drawArrow(
    Canvas canvas,
    Offset start,
    Offset end,
    Color color,
    String label, {
    Offset labelOffset = Offset.zero,
  }) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(start, end, paint);

    final angle = math.atan2(end.dy - start.dy, end.dx - start.dx);
    const headLen = 9.0;
    const headAngle = 0.5;
    final p1 = Offset(
      end.dx - headLen * math.cos(angle - headAngle),
      end.dy - headLen * math.sin(angle - headAngle),
    );
    final p2 = Offset(
      end.dx - headLen * math.cos(angle + headAngle),
      end.dy - headLen * math.sin(angle + headAngle),
    );
    final headPath = Path()
      ..moveTo(end.dx, end.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..close();
    canvas.drawPath(headPath, Paint()..color = color);

    _drawText(
      canvas,
      label,
      end + labelOffset,
      color: color,
      fontSize: 10,
      withBackdrop: true,
    );
  }

  void _drawVectorLegend(Canvas canvas, Size size) {
    final items = [
      ('G 重力', const Color(0xFFF59E0B)),
      ('F 合力', const Color(0xFF34D399)),
      ('v 速度', const Color(0xFF38BDF8)),
    ];
    double x = size.width - 12;
    const y = 14.0;
    for (final item in items.reversed) {
      final tp = TextPainter(
        text: TextSpan(
          text: item.$1,
          style: TextStyle(
            color: item.$2,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x - tp.width - 12, y - 4, tp.width + 10, tp.height + 6),
        const Radius.circular(6),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = const Color(0xFF0F172A).withValues(alpha: 0.78),
      );
      tp.paint(canvas, Offset(x - tp.width - 7, y - 1));
      x -= tp.width + 18;
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset center, {
    required Color color,
    double fontSize = 11,
    bool withBackdrop = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final topLeft = Offset(center.dx - tp.width / 2, center.dy - tp.height / 2);
    if (withBackdrop) {
      final bgRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          topLeft.dx - 4,
          topLeft.dy - 2,
          tp.width + 8,
          tp.height + 4,
        ),
        const Radius.circular(4),
      );
      canvas.drawRRect(
        bgRect,
        Paint()..color = const Color(0xFF0F172A).withValues(alpha: 0.7),
      );
    }
    tp.paint(canvas, topLeft);
  }

  Color _parseHexColor(String hex) {
    final clean = hex.replaceAll('#', '');
    if (clean.length == 6) {
      return Color(int.parse('FF$clean', radix: 16));
    }
    if (clean.length == 8) {
      return Color(int.parse(clean, radix: 16));
    }
    return const Color(0xFF3B82F6);
  }

  @override
  bool shouldRepaint(covariant _MechanicsPainter oldDelegate) => true;
}
