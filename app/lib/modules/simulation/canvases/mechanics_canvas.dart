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
  final bool showDecomposition;
  final bool showTrails;

  /// When `false`, fixed screen-space overlays (scale bar, vector legend,
  /// ghost baseline badge, lever/collision HUD) are omitted so an outer
  /// zoom/pan container can render [MechanicsOverlay] as a fixed sibling layer.
  final bool showOverlay;
  final VoidCallback onInteractionChanged;

  const MechanicsCanvas({
    super.key,
    required this.engine,
    this.repaint,
    required this.showVectors,
    this.showDecomposition = true,
    required this.showTrails,
    this.showOverlay = true,
    required this.onInteractionChanged,
  });

  static const double _worldSpanX = 10.6;
  static const double _worldSpanY = 7.8;

  /// Base pixels-per-meter at 1.0x zoom for a viewport of [size].
  static double pixelsPerMeter(Size size) {
    return math.min(size.width / _worldSpanX, size.height / _worldSpanY);
  }

  static _ViewportTransform _computeTransformForCategory(
    Size size,
    String category,
  ) {
    final scale = pixelsPerMeter(size);
    final centerYOffset = category == 'pulley' ? 0.56 : 0.54;
    return _ViewportTransform(
      scale: scale,
      origin: Offset(size.width * 0.5, size.height * centerYOffset),
    );
  }

  /// Converts a point in unscaled canvas-local coordinates to Box2D world meters.
  static Vector2 toWorld(
    Offset localPosition,
    Size canvasSize, {
    required String category,
  }) {
    return _computeTransformForCategory(canvasSize, category)
        .toWorld(localPosition);
  }

  /// Converts a point in Box2D world meters to unscaled canvas-local coordinates.
  static Offset toScreen(
    Vector2 worldPoint,
    Size canvasSize, {
    required String category,
  }) {
    return _computeTransformForCategory(canvasSize, category)
        .toScreen(worldPoint);
  }

  /// Exact hit-test against drawn physics bodies at [localPosition] (in unscaled
  /// canvas-local coordinates of a [canvasSize] viewport).
  ///
  /// Returns the hit body's `id` or `null` if [localPosition] is on empty space.
  /// Pass [includeStatic] = `false` to test only draggable dynamic bodies.
  static String? hitTestBody(
    MechanicsEngine engine,
    Offset localPosition,
    Size canvasSize, {
    bool includeStatic = true,
    double touchPaddingPx = 0.0,
  }) {
    if (canvasSize.isEmpty) return null;
    final transform =
        _computeTransformForCategory(canvasSize, engine.scene.category);
    if (transform.scale <= 0) return null;
    final worldPoint = transform.toWorld(localPosition);
    final paddingMeters = math.max(0.0, touchPaddingPx) / transform.scale;
    return engine.hitTestBody(
      worldPoint,
      includeStatic: includeStatic,
      touchPadding: paddingMeters,
    );
  }

  /// Compute world-to-screen transform so all mechanics presets fit comfortably.
  _ViewportTransform _computeTransform(Size size) {
    return _computeTransformForCategory(size, engine.scene.category);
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
              if (engine.isSlidingLeverWeight) {
                onInteractionChanged();
              }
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
              showDecomposition: showDecomposition,
              showTrails: showTrails,
              showOverlay: showOverlay,
            ),
          ),
        );
      },
    );
  }
}

/// Fixed screen-space overlay layer for [MechanicsCanvas] (scale bar, vector
/// legend, ghost baseline badge, and lever/collision observatory HUD).
///
/// Mount inside an outer [Stack] above a zoomed/panned [MechanicsCanvas] with
/// `showOverlay: false`, passing the live [zoomScale] (e.g. `1.0`..`5.0`) so
/// the metric scale ruler stays physically accurate while fixed on screen.
class MechanicsOverlay extends StatelessWidget {
  final MechanicsEngine engine;
  final Listenable? repaint;
  final bool showVectors;
  final bool showDecomposition;
  final double zoomScale;
  final double topInset;
  final double bottomInset;

  const MechanicsOverlay({
    super.key,
    required this.engine,
    this.repaint,
    required this.showVectors,
    this.showDecomposition = true,
    this.zoomScale = 1.0,
    this.topInset = 31.0,
    this.bottomInset = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: _MechanicsOverlayPainter(
          engine: engine,
          repaint: repaint,
          showVectors: showVectors,
          showDecomposition: showDecomposition,
          zoomScale: zoomScale,
          topInset: topInset,
          bottomInset: bottomInset,
        ),
      ),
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
  final bool showDecomposition;
  final bool showTrails;
  final bool showOverlay;
  final List<Rect> _placedLabels = [];
  Size _canvasSize = Size.zero;

  _MechanicsPainter({
    required this.engine,
    super.repaint,
    required this.transform,
    required this.showVectors,
    required this.showDecomposition,
    required this.showTrails,
    required this.showOverlay,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _placedLabels.clear();
    _canvasSize = size;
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

    // 2b. Scenario reference guides (analytical parabola / spring equilibrium line)
    _drawScenarioGuides(canvas, size);

    // 3. Ghost baseline trails (controlled-variable comparison, dashed gold)
    if (showTrails && engine.ghostBaseline != null) {
      _drawGhostTrails(canvas, engine.ghostBaseline!);
    }

    // 3b. Live motion trajectory trails (luminous teal ribbon)
    if (showTrails) {
      _drawTrails(canvas);
    }

    // 4. Ropes / Strings / Joints
    _drawJoints(canvas, joints);

    // 5. Rigid bodies (Manim translucent fill + crisp stroke)
    for (final body in bodies) {
      _drawBody(canvas, body);
    }

    // 5b. Lever beam ruler ticks & L₁/L₂ arm dimension brackets
    final leverSnap = engine.getLeverArmSnapshot();
    if (leverSnap != null) {
      _drawLeverRulerAndArms(canvas, leverSnap);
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

    // 8-10. Fixed screen-space overlay (scale bar, legend, ghost badge, scenario HUD)
    if (showOverlay) {
      _MechanicsOverlayPainter.paintOverlay(
        canvas,
        size,
        engine: engine,
        showVectors: showVectors,
        showDecomposition: showDecomposition,
        zoomScale: 1.0,
        leverSnap: leverSnap,
      );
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
  }

  void _drawScenarioGuides(Canvas canvas, Size size) {
    // 1. Theoretical parabola guide for projectile motion
    if (engine.scene.category == 'projectile') {
      final pts = engine.computeTheoreticalParabola();
      if (pts.length >= 2) {
        final guidePaint = Paint()
          ..color = ManimColors.violet.withValues(alpha: 0.45)
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round;
        for (var i = 1; i < pts.length; i++) {
          _drawDashedLine(
            canvas,
            transform.toScreen(pts[i - 1]),
            transform.toScreen(pts[i]),
            guidePaint,
            dashLen: 4.0,
            gapLen: 3.5,
          );
        }
      }
    }

    // 2. Static equilibrium reference line for vertical or horizontal spring oscillator
    final eqY = engine.springEquilibriumY;
    if (eqY != null) {
      final left = transform.toScreen(Vector2(-2.2, eqY));
      final right = transform.toScreen(Vector2(2.2, eqY));
      final eqPaint = Paint()
        ..color = ManimColors.gold.withValues(alpha: 0.42)
        ..strokeWidth = 1.1;
      _drawDashedLine(canvas, left, right, eqPaint, dashLen: 5.0, gapLen: 4.0);
      _drawText(
        canvas,
        '平衡位置',
        Offset(right.dx + 26, right.dy),
        color: ManimColors.gold.withValues(alpha: 0.8),
        fontSize: 9.0,
      );
    }
    final eqX = engine.springEquilibriumX;
    if (eqX != null) {
      final top = transform.toScreen(Vector2(eqX, 1.8));
      final bottom = transform.toScreen(Vector2(eqX, -1.6));
      final eqPaint = Paint()
        ..color = ManimColors.gold.withValues(alpha: 0.42)
        ..strokeWidth = 1.1;
      _drawDashedLine(canvas, top, bottom, eqPaint, dashLen: 5.0, gapLen: 4.0);
      _drawText(
        canvas,
        '平衡位置',
        Offset(top.dx, top.dy - 12),
        color: ManimColors.gold.withValues(alpha: 0.8),
        fontSize: 9.0,
      );
    }
  }

  void _drawGhostTrails(Canvas canvas, GhostBaseline ghost) {
    final dashPaint = Paint()
      ..color = ManimColors.gold.withValues(alpha: 0.58)
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;

    for (final pts in ghost.trails.values) {
      if (pts.length < 2) continue;
      for (var i = 1; i < pts.length; i++) {
        _drawDashedLine(
          canvas,
          transform.toScreen(pts[i - 1]),
          transform.toScreen(pts[i]),
          dashPaint,
          dashLen: 4.5,
          gapLen: 3.5,
        );
      }
      final endPt = transform.toScreen(pts.last);
      canvas.drawCircle(
        endPt,
        3.5,
        Paint()..color = ManimColors.gold.withValues(alpha: 0.72),
      );
    }
  }

  /// Draws etched 0.5m scale ticks along the lever beam and live L₁ / L₂ brackets beneath it.
  void _drawLeverRulerAndArms(Canvas canvas, LeverArmSnapshot lever) {
    final cosA = math.cos(lever.beamAngle);
    final sinA = math.sin(lever.beamAngle);

    Offset beamLocalToScreen(double lx, double ly) {
      final wx = lever.beamPosition.x + lx * cosA - ly * sinA;
      final wy = lever.beamPosition.y + lx * sinA + ly * cosA;
      return transform.toScreen(Vector2(wx, wy));
    }

    final tickPaint = Paint()
      ..color = ManimColors.ink.withValues(alpha: 0.55)
      ..strokeWidth = 1.0;

    final maxSteps = (lever.beamHalfWidth * 2).floor();
    for (var i = -maxSteps + 1; i < maxSteps; i++) {
      if (i == 0) continue;
      final lx = i * 0.5;
      if (lx.abs() > lever.beamHalfWidth - 0.12) continue;
      final isMajor = i.isEven;
      final tickHalf = isMajor ? lever.beamHalfHeight * 0.85 : lever.beamHalfHeight * 0.45;
      final p1 = beamLocalToScreen(lx, -tickHalf);
      final p2 = beamLocalToScreen(lx, tickHalf);
      canvas.drawLine(p1, p2, tickPaint);
    }

    // Dimension brackets beneath the beam for L₁ (left, teal) and L₂ (right, gold)
    final bracketY = -lever.beamHalfHeight - 0.28;
    void drawArmBracket(double startX, double endX, String label, Color color) {
      if ((endX - startX).abs() < 0.15) return;
      final pStart = beamLocalToScreen(startX, bracketY);
      final pEnd = beamLocalToScreen(endX, bracketY);
      final capTopStart = beamLocalToScreen(startX, bracketY + 0.08);
      final capBotStart = beamLocalToScreen(startX, bracketY - 0.08);
      final capTopEnd = beamLocalToScreen(endX, bracketY + 0.08);
      final capBotEnd = beamLocalToScreen(endX, bracketY - 0.08);

      final paint = Paint()
        ..color = color.withValues(alpha: 0.85)
        ..strokeWidth = 1.3;
      canvas.drawLine(pStart, pEnd, paint);
      canvas.drawLine(capTopStart, capBotStart, paint);
      canvas.drawLine(capTopEnd, capBotEnd, paint);

      final mid = beamLocalToScreen((startX + endX) / 2.0, bracketY - 0.24);
      _drawText(
        canvas,
        label,
        mid,
        color: color,
        fontSize: 9.5,
        withBackdrop: true,
        avoidOverlap: true,
      );
    }

    if (lever.leftArmM > 0.1) {
      drawArmBracket(
        0.0,
        -lever.leftArmM,
        'L₁=${lever.leftArmM.toStringAsFixed(2)}m',
        ManimColors.teal,
      );
    }
    if (lever.rightArmM > 0.1) {
      drawArmBracket(
        0.0,
        lever.rightArmM,
        'L₂=${lever.rightArmM.toStringAsFixed(2)}m',
        ManimColors.gold,
      );
    }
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
      } else if (j.spec.type == 'spring') {
        _drawSpringCoil(
          canvas,
          transform.toScreen(j.anchorA),
          transform.toScreen(j.anchorB),
          restLengthPx: (j.spec.length ?? 1.8) * transform.scale,
        );
      }
    }
  }

  void _drawSpringCoil(
    Canvas canvas,
    Offset start,
    Offset end, {
    required double restLengthPx,
  }) {
    final delta = end - start;
    final len = delta.distance;
    if (len < 6) return;
    final u = delta / len;
    final perp = Offset(-u.dy, u.dx);

    // Subtle hue shift toward warm gold when stretched beyond rest length
    final stretchRatio = ((len - restLengthPx) / math.max(1.0, restLengthPx)).clamp(-0.5, 0.8);
    final coilColor = stretchRatio > 0.08
        ? Color.lerp(ManimColors.teal, ManimColors.gold, (stretchRatio / 0.8).clamp(0.0, 1.0))!
        : ManimColors.teal;

    const leadFrac = 0.10;
    const coils = 11;
    const amp = 11.0;

    final leadStart = start + u * (len * leadFrac);
    final leadEnd = end - u * (len * leadFrac);
    final coilSpan = (leadEnd - leadStart).distance;

    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..lineTo(leadStart.dx, leadStart.dy);

    for (var i = 0; i < coils; i++) {
      final frac1 = (i + 0.25) / coils;
      final frac2 = (i + 0.75) / coils;
      final p1 = leadStart + u * (coilSpan * frac1) + perp * amp;
      final p2 = leadStart + u * (coilSpan * frac2) - perp * amp;
      path.lineTo(p1.dx, p1.dy);
      path.lineTo(p2.dx, p2.dy);
    }
    path
      ..lineTo(leadEnd.dx, leadEnd.dy)
      ..lineTo(end.dx, end.dy);

    canvas.drawPath(
      path,
      Paint()
        ..color = coilColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawJointPins(Canvas canvas, List<JointSnapshot> joints) {
    final pinFill = Paint()..color = ManimColors.gold;
    final pinBorder = Paint()
      ..color = ManimColors.bg
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;

    for (final j in joints) {
      if (j.spec.type == 'revolute' ||
          j.spec.type == 'distance' ||
          j.spec.type == 'spring') {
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
      avoidOverlap: true,
    );
  }

  void _drawVectors(Canvas canvas, BodySnapshot snap) {
    final origin = transform.toScreen(snap.position);

    // 1. Gravity vector G = mg (warm gold downward)
    final gMag = snap.gravityForce.length;
    double pxPerN = 1.6;
    Offset? gEnd;
    if (gMag > 0.1) {
      final gLen = (26.0 + gMag * 1.15).clamp(36.0, 72.0);
      pxPerN = gLen / gMag;
      gEnd = origin + Offset(0, gLen);
      _drawArrow(
        canvas,
        origin,
        gEnd,
        ManimColors.gold,
        'G=${gMag.toStringAsFixed(1)}N',
        labelOffset: const Offset(0, 12),
      );
    }

    // 1b. Orthogonal Force Decomposition (G∥, G⊥, θ arc, dashed projections, N, f, T)
    final decomp = snap.decomposition;
    final hasOrthogonalDecomp =
        showDecomposition && decomp != null && decomp.axisA != null;
    if (showDecomposition && decomp != null && decomp.isNotEmpty) {
      _drawDecomposition(canvas, origin, gEnd, pxPerN, decomp);
    }

    // 2. Velocity vector v (luminous teal) + orthogonal (vx, vy) decomposition for projectile
    final vMag = snap.velocity.length;
    if (vMag > 0.15) {
      final dir = Offset(snap.velocity.x, -snap.velocity.y) / vMag;
      final vLen = (18.0 + vMag * 11.0).clamp(24.0, 78.0);
      final vEnd = origin + dir * vLen;
      _drawArrow(
        canvas,
        origin,
        vEnd,
        ManimColors.teal,
        'v=${vMag.toStringAsFixed(1)}m/s',
        labelOffset: Offset(dir.dx * 16, dir.dy * 12 - 12),
      );

      if (showDecomposition && engine.scene.category == 'projectile') {
        final pxPerMs = vLen / vMag;
        final vxEnd = origin + Offset(snap.velocity.x * pxPerMs, 0);
        final vyEnd = origin + Offset(0, -snap.velocity.y * pxPerMs);
        final dashPaint = Paint()
          ..color = ManimColors.teal.withValues(alpha: 0.45)
          ..strokeWidth = 1.1;

        if (snap.velocity.x.abs() > 0.2) {
          _drawArrow(
            canvas,
            origin,
            vxEnd,
            ManimColors.teal.withValues(alpha: 0.8),
            'vx=${snap.velocity.x.toStringAsFixed(1)}',
            labelOffset: const Offset(6, 13),
            strokeWidth: 1.5,
            headLen: 6.5,
          );
          _drawDashedLine(canvas, vxEnd, vEnd, dashPaint, dashLen: 3.5, gapLen: 3.0);
        }
        if (snap.velocity.y.abs() > 0.2) {
          _drawArrow(
            canvas,
            origin,
            vyEnd,
            ManimColors.violet,
            'vy=${snap.velocity.y.toStringAsFixed(1)}',
            labelOffset: const Offset(-28, 0),
            strokeWidth: 1.5,
            headLen: 6.5,
          );
          _drawDashedLine(canvas, vyEnd, vEnd, dashPaint, dashLen: 3.5, gapLen: 3.0);
        }
      }
    }

    // 3. Net force vector F_net = ma (Manim violet).
    // Hidden when orthogonal force decomposition is active on the same axis to avoid clutter.
    final fMag = snap.netForce.length;
    if (fMag > 0.4 && !hasOrthogonalDecomp) {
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

  void _drawDecomposition(
    Canvas canvas,
    Offset origin,
    Offset? gEnd,
    double pxPerN,
    ForceDecomposition decomp,
  ) {
    final projPaint = Paint()
      ..color = ManimColors.gold.withValues(alpha: 0.48)
      ..strokeWidth = 1.1;

    Offset? axisAEnd;
    Offset? axisBEnd;

    if (decomp.axisA != null && decomp.axisA!.length > 0.15) {
      final vec = decomp.axisA!;
      axisAEnd = origin + Offset(vec.x * pxPerN, -vec.y * pxPerN);
      _drawArrow(
        canvas,
        origin,
        axisAEnd,
        ManimColors.gold.withValues(alpha: 0.85),
        '${decomp.axisALabel ?? "F₁"}=${vec.length.toStringAsFixed(1)}N',
        labelOffset: const Offset(28, 12),
        strokeWidth: 1.5,
        headLen: 6.5,
      );
    }

    if (decomp.axisB != null && decomp.axisB!.length > 0.15) {
      final vec = decomp.axisB!;
      axisBEnd = origin + Offset(vec.x * pxPerN, -vec.y * pxPerN);
      _drawArrow(
        canvas,
        origin,
        axisBEnd,
        ManimColors.gold.withValues(alpha: 0.85),
        '${decomp.axisBLabel ?? "F₂"}=${vec.length.toStringAsFixed(1)}N',
        labelOffset: const Offset(-34, 6),
        strokeWidth: 1.5,
        headLen: 6.5,
      );
    }

    // Dashed orthogonal projection lines closing the right triangle G = axisA + axisB
    if (gEnd != null && axisAEnd != null && axisBEnd != null) {
      _drawDashedLine(canvas, axisAEnd, gEnd, projPaint, dashLen: 3.5, gapLen: 3.0);
      _drawDashedLine(canvas, axisBEnd, gEnd, projPaint, dashLen: 3.5, gapLen: 3.0);

      // Draw crisp θ angle arc between gravity G (downward: +pi/2) and axisB
      if (decomp.angleRad != null && decomp.angleRad! > 0.08) {
        final bAngle = math.atan2(axisBEnd.dy - origin.dy, axisBEnd.dx - origin.dx);
        const gAngle = math.pi / 2;
        final sweep = bAngle - gAngle;
        if (sweep.abs() > 0.06 && sweep.abs() < math.pi / 2) {
          const arcR = 20.0;
          canvas.drawArc(
            Rect.fromCircle(center: origin, radius: arcR),
            gAngle,
            sweep,
            false,
            Paint()
              ..color = ManimColors.gold.withValues(alpha: 0.85)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
          final midAngle = gAngle + sweep * 0.5;
          final degText = '${(decomp.angleRad! * 180 / math.pi).round()}°';
          _drawText(
            canvas,
            degText,
            origin + Offset(math.cos(midAngle) * 31, math.sin(midAngle) * 31),
            color: ManimColors.gold,
            fontSize: 9.0,
          );
        }
      }
    }

    // Reaction forces (Normal N, Friction f, String Tension T)
    for (final rf in decomp.reactionForces) {
      final mag = rf.force.length;
      if (mag < 0.1) continue;
      final clampedPx = (mag * pxPerN).clamp(18.0, 74.0);
      final dir = Offset(rf.force.x, -rf.force.y) / mag;
      final end = origin + dir * clampedPx;
      final color = switch (rf.kind) {
        'friction' => ManimColors.coral,
        'normal' => const Color(0xFF93E6D8),
        'tension' => ManimColors.teal,
        _ => ManimColors.ink,
      };
      final labelShift = switch (rf.kind) {
        'normal' => const Offset(14, -10),
        'friction' => const Offset(-18, -12),
        'tension' => const Offset(22, -4),
        _ => const Offset(0, -10),
      };
      _drawArrow(
        canvas,
        origin,
        end,
        color,
        '${rf.symbol}=${mag.toStringAsFixed(1)}N',
        labelOffset: labelShift,
        strokeWidth: 1.8,
        headLen: 7.5,
      );
    }
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    double dashLen = 4.0,
    double gapLen = 3.0,
  }) {
    final delta = end - start;
    final dist = delta.distance;
    if (dist < 1e-3) return;
    final dir = delta / dist;
    double d = 0.0;
    while (d < dist) {
      final segEnd = math.min(d + dashLen, dist);
      canvas.drawLine(start + dir * d, start + dir * segEnd, paint);
      d += dashLen + gapLen;
    }
  }

  void _drawArrow(
    Canvas canvas,
    Offset start,
    Offset end,
    Color color,
    String label, {
    Offset labelOffset = Offset.zero,
    double strokeWidth = 2.0,
    double headLen = 8.5,
  }) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(start, end, paint);

    final angle = math.atan2(end.dy - start.dy, end.dx - start.dx);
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
      fontSize: 9.5,
      withBackdrop: true,
      avoidOverlap: true,
    );
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset center, {
    required Color color,
    double fontSize = 10.5,
    bool withBackdrop = false,
    bool avoidOverlap = false,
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

    final boxW = tp.width + 10;
    final boxH = tp.height + 4;
    Offset resolved = center;

    if (avoidOverlap) {
      resolved = _resolveNonOverlappingCenter(center, boxW, boxH);
    }

    final topLeft = Offset(resolved.dx - tp.width / 2, resolved.dy - tp.height / 2);
    final rect = Rect.fromLTWH(
      topLeft.dx - 5,
      topLeft.dy - 2,
      boxW,
      boxH,
    );
    if (avoidOverlap) {
      _placedLabels.add(rect.inflate(1.5));
    }

    if (withBackdrop) {
      final bgRect = RRect.fromRectAndRadius(rect, const Radius.circular(2));
      canvas.drawRRect(
        bgRect,
        Paint()..color = ManimColors.bg.withValues(alpha: 0.82),
      );
    }
    tp.paint(canvas, topLeft);
  }

  Offset _resolveNonOverlappingCenter(Offset desired, double w, double h) {
    const candidates = <Offset>[
      Offset.zero,
      Offset(0, -15),
      Offset(0, 15),
      Offset(22, -10),
      Offset(-22, -10),
      Offset(24, 12),
      Offset(-24, 12),
      Offset(0, -28),
      Offset(0, 28),
      Offset(36, 0),
      Offset(-36, 0),
    ];

    final minX = w / 2 + 8;
    final maxX = math.max(minX, _canvasSize.width - w / 2 - 8);
    final minY = h / 2 + 30;
    final maxY = math.max(minY, _canvasSize.height - h / 2 - 28);

    for (final delta in candidates) {
      final c = Offset(
        (desired.dx + delta.dx).clamp(minX, maxX),
        (desired.dy + delta.dy).clamp(minY, maxY),
      );
      final candidateRect = Rect.fromCenter(center: c, width: w, height: h);
      final hits = _placedLabels.any((r) => r.overlaps(candidateRect));
      if (!hits) return c;
    }

    return Offset(
      desired.dx.clamp(minX, maxX),
      desired.dy.clamp(minY, maxY),
    );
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

class _MechanicsOverlayPainter extends CustomPainter {
  final MechanicsEngine engine;
  final bool showVectors;
  final bool showDecomposition;
  final double zoomScale;
  final double topInset;
  final double bottomInset;

  _MechanicsOverlayPainter({
    required this.engine,
    super.repaint,
    required this.showVectors,
    required this.showDecomposition,
    required this.zoomScale,
    required this.topInset,
    required this.bottomInset,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintOverlay(
      canvas,
      size,
      engine: engine,
      showVectors: showVectors,
      showDecomposition: showDecomposition,
      zoomScale: zoomScale,
      topInset: topInset,
      bottomInset: bottomInset,
    );
  }

  static void paintOverlay(
    Canvas canvas,
    Size size, {
    required MechanicsEngine engine,
    required bool showVectors,
    required bool showDecomposition,
    required double zoomScale,
    double topInset = 31.0,
    double bottomInset = 0.0,
    LeverArmSnapshot? leverSnap,
  }) {
    if (size.isEmpty) return;

    // 1. Adaptive metric scale ruler at bottom-right
    _drawScaleBar(
      canvas,
      size,
      zoomScale: zoomScale,
      displayScalePerMeter: engine.displayScalePerMeter,
      bottomInset: bottomInset,
    );

    // 2. Editorial line-swatch vector legend at bottom-left
    if (showVectors) {
      _drawVectorLegend(
        canvas,
        size,
        engine: engine,
        showDecomposition: showDecomposition,
        bottomInset: bottomInset,
      );
    }

    // 3. Ghost baseline badge at top-left below LIVE PHYSICS chrome
    double hudTopY = topInset;
    if (engine.ghostBaseline != null) {
      _drawGhostBadge(canvas, engine.ghostBaseline!.label, topY: hudTopY);
      hudTopY += 25.0;
    }

    // 4. Scenario-specific observatory HUD (Lever L₁/L₂ torque, Collision p/Ek)
    final lever = leverSnap ?? engine.getLeverArmSnapshot();
    if (lever != null) {
      _drawLeverHud(canvas, size, lever, topY: hudTopY);
    } else {
      final collisionMetrics = engine.getCollisionMetrics();
      if (collisionMetrics != null) {
        _drawCollisionHud(canvas, size, collisionMetrics, topY: hudTopY);
      }
    }
  }

  static void _drawScaleBar(
    Canvas canvas,
    Size size, {
    required double zoomScale,
    required double displayScalePerMeter,
    required double bottomInset,
  }) {
    final safeZoom = zoomScale.clamp(0.25, 20.0);
    final safeDisplay = displayScalePerMeter.clamp(0.01, 50.0);
    final pxPerMeter =
        MechanicsCanvas.pixelsPerMeter(size) * safeZoom * safeDisplay;
    if (pxPerMeter <= 1e-3) return;

    // Keep bar physically accurate across zoom and real-world motion scales
    const candidates = <double>[
      50.0,
      20.0,
      10.0,
      5.0,
      2.0,
      1.0,
      0.5,
      0.2,
      0.1,
      0.05,
      0.02,
      0.01,
    ];
    double chosenMeters = 1.0;
    if ((safeZoom - 1.0).abs() > 0.05 || (safeDisplay - 1.0).abs() > 0.05) {
      chosenMeters = candidates.last;
      for (final m in candidates) {
        final px = m * pxPerMeter;
        if (px >= 28.0 && px <= 96.0) {
          chosenMeters = m;
          break;
        }
      }
    }

    final barPx = (chosenMeters * pxPerMeter).clamp(18.0, size.width * 0.32);
    final barY = size.height - 26.0 - bottomInset;
    final barEnd = Offset(size.width - 14.0, barY);
    final barStart = Offset(barEnd.dx - barPx, barY);
    final scalePaint = Paint()
      ..color = ManimColors.muted.withValues(alpha: 0.78)
      ..strokeWidth = 1.2;

    canvas.drawLine(barStart, barEnd, scalePaint);
    canvas.drawLine(
      barStart + const Offset(0, -3),
      barStart + const Offset(0, 3),
      scalePaint,
    );
    canvas.drawLine(
      barEnd + const Offset(0, -3),
      barEnd + const Offset(0, 3),
      scalePaint,
    );

    final label = chosenMeters >= 1.0 && chosenMeters == chosenMeters.roundToDouble()
        ? '${chosenMeters.toStringAsFixed(0)} m'
        : (chosenMeters >= 0.1
            ? '${chosenMeters.toStringAsFixed(1)} m'
            : '${(chosenMeters * 100).toStringAsFixed(0)} cm');
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: ManimColors.muted,
          fontSize: 9.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset((barStart.dx + barEnd.dx - tp.width) / 2, barY - 10 - tp.height / 2),
    );
  }

  static void _drawVectorLegend(
    Canvas canvas,
    Size size, {
    required MechanicsEngine engine,
    required bool showDecomposition,
    required double bottomInset,
  }) {
    final items = <(String, Color)>[
      ('重力 G', ManimColors.gold),
      ('合力 F', ManimColors.violet),
      ('速度 v', ManimColors.teal),
      if (showDecomposition && engine.scene.category == 'inclined_plane')
        ('摩擦 f', ManimColors.coral),
    ];
    double x = 12.0;
    final y = size.height - 14.0 - bottomInset;
    for (final item in items) {
      canvas.drawLine(
        Offset(x, y),
        Offset(x + 10, y),
        Paint()
          ..color = item.$2
          ..strokeWidth = 2.0,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: item.$1,
          style: TextStyle(
            color: item.$2,
            fontSize: 9.5,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.3,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 13, y - tp.height / 2));
      x += tp.width + 22;
    }
  }

  static void _drawGhostBadge(
    Canvas canvas,
    String label, {
    required double topY,
  }) {
    final text = '┄ 对照: $label';
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: ManimColors.gold,
          fontSize: 9.5,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.3,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(12, topY, tp.width + 12, tp.height + 6),
      const Radius.circular(2),
    );
    canvas.drawRRect(
      rect,
      Paint()..color = ManimColors.bg.withValues(alpha: 0.82),
    );
    canvas.drawRRect(
      rect,
      Paint()
        ..color = ManimColors.gold.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );
    tp.paint(canvas, Offset(18, topY + 3));
  }

  static void _drawLeverHud(
    Canvas canvas,
    Size size,
    LeverArmSnapshot lever, {
    required double topY,
  }) {
    final balanceTag = lever.isBalanced ? ' · ✓ 平衡' : '';
    final line1 =
        'L₁=${lever.leftArmM.toStringAsFixed(2)}m (τ₁=${lever.leftTorqueNm.toStringAsFixed(1)}N·m)  vs  '
        'L₂=${lever.rightArmM.toStringAsFixed(2)}m (τ₂=${lever.rightTorqueNm.toStringAsFixed(1)}N·m)$balanceTag';
    final line2 = lever.slidingWeightId != null
        ? '正在调节力臂 · 松手后按当前力矩转动'
        : '↔ 左右拖动砝码可实时调节力臂';

    _drawObservatoryHudCard(
      canvas,
      size,
      topY: topY,
      borderColor: lever.isBalanced ? ManimColors.teal : ManimColors.gold,
      lines: [
        (line1, lever.isBalanced ? ManimColors.teal : ManimColors.ink),
        (line2, lever.slidingWeightId != null ? ManimColors.gold : ManimColors.muted),
      ],
    );
  }

  static void _drawCollisionHud(
    Canvas canvas,
    Size size,
    CollisionMetrics m, {
    required double topY,
  }) {
    final line1 =
        '总动量 p = ${m.currentMomentum.toStringAsFixed(2)} kg·m/s  (初 p₀=${m.initialMomentum.toStringAsFixed(1)})';
    final hasLoss = m.energyLossPct >= 5.0;
    final line2 =
        '总动能 Ek = ${m.currentKineticEnergy.toStringAsFixed(1)} J  (ΔEk=${m.energyLossJ.toStringAsFixed(1)}J · 损失 ${m.energyLossPct.toStringAsFixed(0)}%)';

    _drawObservatoryHudCard(
      canvas,
      size,
      topY: topY,
      borderColor: hasLoss ? ManimColors.coral : ManimColors.teal,
      lines: [
        (line1, ManimColors.teal),
        (line2, hasLoss ? ManimColors.coral : ManimColors.gold),
      ],
    );
  }

  static void _drawObservatoryHudCard(
    Canvas canvas,
    Size size, {
    required double topY,
    required Color borderColor,
    required List<(String, Color)> lines,
  }) {
    final painters = <TextPainter>[];
    double maxW = 0.0;
    double totalH = 0.0;
    for (var i = 0; i < lines.length; i++) {
      final tp = TextPainter(
        text: TextSpan(
          text: lines[i].$1,
          style: TextStyle(
            color: lines[i].$2,
            fontSize: i == 0 ? 9.5 : 8.8,
            fontWeight: i == 0 ? FontWeight.w600 : FontWeight.w500,
            letterSpacing: 0.25,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(120.0, size.width - 36.0));
      painters.add(tp);
      maxW = math.max(maxW, tp.width);
      totalH += tp.height + (i > 0 ? 3.0 : 0.0);
    }

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(12, topY, maxW + 14, totalH + 10),
      const Radius.circular(3),
    );
    canvas.drawRRect(
      rect,
      Paint()..color = ManimColors.bg.withValues(alpha: 0.86),
    );
    canvas.drawRRect(
      rect,
      Paint()
        ..color = borderColor.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );

    double y = topY + 5;
    for (final tp in painters) {
      tp.paint(canvas, Offset(19, y));
      y += tp.height + 3.0;
    }
  }

  @override
  bool shouldRepaint(covariant _MechanicsOverlayPainter oldDelegate) => true;
}
