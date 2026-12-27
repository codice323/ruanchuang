import 'dart:math' as math;

import 'package:forge2d/forge2d.dart' show Vector2;
import 'package:material_ui/material_ui.dart';

import '../../../core/models/physics_scene.dart';
import '../../../core/theme/manim_theme.dart';
import '../engines/mechanics_engine.dart';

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

  /// Compute world-to-screen transform so all 5 mechanics presets fit comfortably.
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
    // 1. Math-To-Manim observatory radial spotlight stage backdrop
    canvas.drawRect(Offset.zero & size, Paint()..color = ManimColors.bg);
    final spotlight = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0.0, 0.1),
        radius: 0.78,
        colors: [ManimColors.stageCenter, ManimColors.bg],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, spotlight);

    // 2. Subtle hairline coordinate grid (1 meter spacing)
    _drawGrid(canvas, size);

    final bodies = engine.getBodySnapshots();
    final joints = engine.getJointSnapshots();

    // 3. Motion trajectory trails (luminous teal ribbon)
    if (showTrails) {
      _drawTrails(canvas);
    }

    // 4. Ropes / Strings / Joints
    _drawJoints(canvas, joints);

    // 5. Rigid bodies (Manim translucent fill + crisp stroke)
    for (final body in bodies) {
      _drawBody(canvas, body);
    }

    // 6. Gold pivot pins
    _drawJointPins(canvas, joints);

    // 7. Force & Velocity vectors (Gold G, Violet F, Teal v)
    if (showVectors) {
      for (final body in bodies) {
        if (body.spec.bodyType == 'dynamic') {
          _drawVectors(canvas, body);
        }
      }
    }

    // 8. Bottom-left editorial line-swatch legend (Math-To-Manim style)
    if (showVectors) {
      _drawVectorLegend(canvas, size);
    }
  }

  void _drawGrid(Canvas canvas, Size size) {
    final minorPaint = Paint()
      ..color = ManimColors.gridMinor.withValues(alpha: 0.9)
      ..strokeWidth = 0.8;
    final axisPaint = Paint()
      ..color = ManimColors.gridAxis.withValues(alpha: 0.95)
      ..strokeWidth = 1.1;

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

    // Minimal 1 m scale ruler in bottom-right above drag hint
    final barEnd = Offset(size.width - 14, size.height - 26);
    final barStart = Offset(barEnd.dx - transform.scale, size.height - 26);
    final scalePaint = Paint()
      ..color = ManimColors.muted.withValues(alpha: 0.7)
      ..strokeWidth = 1.2;
    canvas.drawLine(barStart, barEnd, scalePaint);
    canvas.drawLine(barStart + const Offset(0, -3), barStart + const Offset(0, 3), scalePaint);
    canvas.drawLine(barEnd + const Offset(0, -3), barEnd + const Offset(0, 3), scalePaint);
    _drawText(
      canvas,
      '1 m',
      Offset((barStart.dx + barEnd.dx) / 2, barStart.dy - 10),
      color: ManimColors.muted,
      fontSize: 9.5,
    );
  }

  void _drawTrails(Canvas canvas) {
    for (final entry in engine.trails.entries) {
      final pts = entry.value;
      if (pts.length < 2) continue;
      for (var i = 1; i < pts.length; i++) {
        final alpha = (i / pts.length) * 0.72;
        final paint = Paint()
          ..color = ManimColors.teal.withValues(alpha: alpha)
          ..strokeWidth = 1.9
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
      ..color = ManimColors.ink.withValues(alpha: 0.85)
      ..strokeWidth = 2.0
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
    final pinFill = Paint()..color = ManimColors.gold;
    final pinBorder = Paint()
      ..color = ManimColors.bg
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;

    for (final j in joints) {
      if (j.spec.type == 'revolute' || j.spec.type == 'distance') {
        final pt = transform.toScreen(j.anchorA);
        canvas.drawCircle(pt, 5.0, pinFill);
        canvas.drawCircle(pt, 5.0, pinBorder);
      }
    }
  }

  Color _harmonizeBodyColor(PhysicsBody spec) {
    if (spec.bodyType == 'static') return const Color(0xFF4B627D);
    final hex = spec.color.toUpperCase();
    if (hex == '#3B82F6') return ManimColors.teal;
    if (hex == '#EF4444') return ManimColors.coral;
    if (hex == '#F59E0B') return ManimColors.gold;
    if (hex == '#8B5CF6') return ManimColors.violet;
    if (hex == '#10B981') return ManimColors.gold;
    return _parseHexColor(spec.color);
  }

  void _drawBody(Canvas canvas, BodySnapshot snap) {
    final accent = _harmonizeBodyColor(snap.spec);
    final isDragged = engine.draggedBodyId == snap.spec.id;
    final isStatic = snap.spec.bodyType == 'static';

    // Manim signature aesthetic: luminous translucent fill + sharp colored border
    final fillPaint = Paint()
      ..color = isDragged
          ? accent.withValues(alpha: 0.45)
          : accent.withValues(alpha: isStatic ? 0.24 : 0.28);

    final borderPaint = Paint()
      ..color = isDragged
          ? ManimColors.gold
          : (isStatic ? ManimColors.muted.withValues(alpha: 0.72) : accent)
      ..style = PaintingStyle.stroke
      ..strokeWidth = isDragged ? 2.4 : (isStatic ? 1.5 : 1.9);

    final center = transform.toScreen(snap.position);

    if (snap.spec.shape == 'circle') {
      final radiusPx = math.max(8.0, snap.spec.radius * transform.scale);
      canvas.drawCircle(center, radiusPx, fillPaint);
      canvas.drawCircle(center, radiusPx, borderPaint);

      if (snap.spec.id.contains('pulley')) {
        final groovePaint = Paint()
          ..color = ManimColors.muted.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4;
        canvas.drawCircle(center, radiusPx * 0.65, groovePaint);
        canvas.drawCircle(center, 3.8, Paint()..color = ManimColors.gold);
      } else {
        final spokeEnd = Offset(
          center.dx + math.cos(-snap.angle) * radiusPx * 0.82,
          center.dy + math.sin(-snap.angle) * radiusPx * 0.82,
        );
        canvas.drawLine(
          center,
          spokeEnd,
          Paint()
            ..color = accent.withValues(alpha: 0.8)
            ..strokeWidth = 1.5,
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
      color: ManimColors.ink,
      fontSize: 10.5,
      withBackdrop: true,
    );
  }

  void _drawVectors(Canvas canvas, BodySnapshot snap) {
    final origin = transform.toScreen(snap.position);

    // 1. Gravity vector G = mg (warm gold downward)
    final gMag = snap.gravityForce.length;
    if (gMag > 0.1) {
      final gLen = (18.0 + gMag * 1.15).clamp(22.0, 68.0);
      final gEnd = origin + Offset(0, gLen);
      _drawArrow(
        canvas,
        origin,
        gEnd,
        ManimColors.gold,
        'G=${gMag.toStringAsFixed(1)}N',
        labelOffset: const Offset(28, -4),
      );
    }

    // 2. Velocity vector v (luminous teal)
    final vMag = snap.velocity.length;
    if (vMag > 0.15) {
      final dir = Offset(snap.velocity.x, -snap.velocity.y) / vMag;
      final vLen = (16.0 + vMag * 11.0).clamp(20.0, 76.0);
      final vEnd = origin + dir * vLen;
      _drawArrow(
        canvas,
        origin,
        vEnd,
        ManimColors.teal,
        'v=${vMag.toStringAsFixed(1)}m/s',
        labelOffset: const Offset(0, -14),
      );
    }

    // 3. Net force vector F_net = ma (Manim violet)
    final fMag = snap.netForce.length;
    if (fMag > 0.4) {
      final dir = Offset(snap.netForce.x, -snap.netForce.y) / fMag;
      final fLen = (16.0 + fMag * 1.3).clamp(20.0, 70.0);
      final fEnd = origin + dir * fLen;
      _drawArrow(
        canvas,
        origin,
        fEnd,
        ManimColors.violet,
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
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(start, end, paint);

    final angle = math.atan2(end.dy - start.dy, end.dx - start.dx);
    const headLen = 8.5;
    const headAngle = 0.48;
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
      fontSize: 9.8,
      withBackdrop: true,
    );
  }

  /// Math-To-Manim `.legend` style: minimal horizontal 14px line swatches at bottom-left.
  void _drawVectorLegend(Canvas canvas, Size size) {
    final items = [
      ('重力 G', ManimColors.gold),
      ('合力 F', ManimColors.violet),
      ('速度 v', ManimColors.teal),
    ];
    double x = 14.0;
    final y = size.height - 14.0;
    for (final item in items) {
      canvas.drawLine(
        Offset(x, y),
        Offset(x + 12, y),
        Paint()
          ..color = item.$2
          ..strokeWidth = 2.0,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: item.$1,
          style: TextStyle(
            color: item.$2,
            fontSize: 10,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.4,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 16, y - tp.height / 2));
      x += tp.width + 28;
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset center, {
    required Color color,
    double fontSize = 10.5,
    bool withBackdrop = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final topLeft = Offset(center.dx - tp.width / 2, center.dy - tp.height / 2);
    if (withBackdrop) {
      final bgRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          topLeft.dx - 5,
          topLeft.dy - 2,
          tp.width + 10,
          tp.height + 4,
        ),
        const Radius.circular(2),
      );
      canvas.drawRRect(
        bgRect,
        Paint()..color = ManimColors.bg.withValues(alpha: 0.78),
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
    return ManimColors.teal;
  }

  @override
  bool shouldRepaint(covariant _MechanicsPainter oldDelegate) => true;
}
