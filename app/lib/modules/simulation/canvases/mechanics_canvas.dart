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

    // 5c. Geometric optics ray tracing (convex lens imaging & plane mirror reflection)
    _drawOpticsRays(canvas, bodies);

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
      } else if (j.spec.type == 'spring_scale') {
        _drawSpringScale(canvas, j);
      }
    }
  }

  /// Renders laboratory spring dynamometer (`spring_scale`) with live Newton pointer & gauge.
  void _drawSpringScale(Canvas canvas, JointSnapshot j) {
    final start = transform.toScreen(j.anchorA);
    final end = transform.toScreen(j.anchorB);
    final delta = end - start;
    final lenPx = delta.distance;
    if (lenPx < 10) return;

    final worldDist = (j.anchorB - j.anchorA).length;
    final restLen = (j.spec.length != null && j.spec.length! > 0.1)
        ? j.spec.length!
        : 1.5;
    final k = j.spec.ratio > 0 ? j.spec.ratio : 30.0;
    final forceN = (k * (worldDist - restLen)).abs();

    final angle = math.atan2(delta.dy, delta.dx);
    final housingLen = math.min(lenPx * 0.62, 68.0);
    const housingHalfW = 10.0;

    canvas.save();
    canvas.translate(start.dx, start.dy);
    canvas.rotate(angle);

    // Rod from anchor -> housing -> hook
    canvas.drawLine(
      Offset.zero,
      Offset(lenPx, 0),
      Paint()
        ..color = ManimColors.muted
        ..strokeWidth = 1.8,
    );

    // Dynamometer body
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(8, -housingHalfW, housingLen, housingHalfW * 2),
      const Radius.circular(3),
    );
    canvas.drawRRect(bodyRect, Paint()..color = ManimColors.surface);
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..color = ManimColors.teal
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Etched scale ticks + live sliding pointer
    final tickPaint = Paint()
      ..color = ManimColors.muted.withValues(alpha: 0.7)
      ..strokeWidth = 1.0;
    for (var i = 1; i <= 5; i++) {
      final tx = 8 + housingLen * (i / 6.0);
      canvas.drawLine(Offset(tx, -housingHalfW + 2), Offset(tx, -2), tickPaint);
    }
    final pointerFrac = (forceN / 30.0).clamp(0.08, 0.92);
    final px = 8 + housingLen * pointerFrac;
    canvas.drawLine(
      Offset(px, -housingHalfW + 2),
      Offset(px, housingHalfW - 2),
      Paint()
        ..color = ManimColors.coral
        ..strokeWidth = 2.2,
    );
    canvas.restore();

    final mid = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
    _drawText(
      canvas,
      '测力计 ${forceN.toStringAsFixed(1)}N',
      mid + const Offset(48, 0),
      color: ManimColors.gold,
      fontSize: 9.5,
      withBackdrop: true,
      avoidOverlap: true,
    );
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
          j.spec.type == 'spring' ||
          j.spec.type == 'spring_scale') {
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
    if (snap.spec.id.startsWith('field_b') ||
        snap.spec.id.startsWith('field_e')) {
      _drawFieldRegion(canvas, snap);
      return;
    }
    if (snap.spec.id.startsWith('liquid')) {
      _drawLiquidTank(canvas, snap);
      return;
    }
    if (snap.spec.id.startsWith('lens')) {
      _drawConvexLens(canvas, snap);
      return;
    }
    if (snap.spec.id.startsWith('mirror')) {
      _drawPlaneMirror(canvas, snap);
      return;
    }
    if (snap.spec.id.startsWith('light')) {
      _drawLightSource(canvas, snap);
      return;
    }
    if (snap.spec.id.startsWith('conveyor')) {
      _drawConveyorBelt(canvas, snap);
      return;
    }
    if (snap.spec.id.startsWith('arc_track')) {
      _drawArcTrack(canvas, snap);
      return;
    }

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
      } else if (snap.spec.id.startsWith('particle')) {
        final charge = snap.spec.angleDeg != 0.0 ? snap.spec.angleDeg : 1.0;
        _drawText(
          canvas,
          charge >= 0 ? '+' : '−',
          center,
          color: ManimColors.ink,
          fontSize: math.max(10.0, radiusPx * 1.05),
        );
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

  /// Renders animated atomic `conveyor_belt` primitive (horizontal or tilted) with spinning rollers & moving chevrons.
  void _drawConveyorBelt(Canvas canvas, BodySnapshot snap) {
    final wPx = snap.spec.width * transform.scale;
    final hPx = math.max(18.0, snap.spec.height * transform.scale);
    final center = transform.toScreen(snap.position);
    final angleRad = snap.spec.angleDeg * math.pi / 180.0;
    final localRect = Rect.fromCenter(center: Offset.zero, width: wPx, height: hPx);
    final rrect = RRect.fromRectAndRadius(localRect, Radius.circular(hPx / 2.0));

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-angleRad);

    canvas.drawRRect(
      rrect,
      Paint()..color = const Color(0xFF283A52).withValues(alpha: 0.52),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = ManimColors.teal.withValues(alpha: 0.78)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );

    // Spinning left & right rollers
    final rollerR = hPx * 0.38;
    final leftRoller = Offset(localRect.left + hPx / 2.0, 0);
    final rightRoller = Offset(localRect.right - hPx / 2.0, 0);
    final rotAngle =
        engine.elapsedTime * snap.spec.vx * transform.scale / math.max(6.0, rollerR);
    final rollerPaint = Paint()
      ..color = ManimColors.gold.withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (final c in [leftRoller, rightRoller]) {
      canvas.drawCircle(c, rollerR, rollerPaint);
      canvas.drawLine(
        c + Offset(-math.cos(rotAngle) * rollerR * 0.8, -math.sin(rotAngle) * rollerR * 0.8),
        c + Offset(math.cos(rotAngle) * rollerR * 0.8, math.sin(rotAngle) * rollerR * 0.8),
        rollerPaint,
      );
    }

    // Animated directional chevrons moving at belt speed vx along belt axis
    final dir = snap.spec.vx >= 0 ? 1.0 : -1.0;
    final innerStart = leftRoller.dx + rollerR + 8;
    final innerEnd = rightRoller.dx - rollerR - 8;
    final span = innerEnd - innerStart;
    if (span > 24 && snap.spec.vx.abs() > 0.05) {
      const spacing = 28.0;
      final shift = (engine.elapsedTime * snap.spec.vx * transform.scale) % spacing;
      final chevPaint = Paint()
        ..color = ManimColors.teal.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      for (double x = innerStart + (shift < 0 ? shift + spacing : shift);
          x < innerEnd;
          x += spacing) {
        final p = Path()
          ..moveTo(x - 4 * dir, -4.5)
          ..lineTo(x + 3 * dir, 0)
          ..lineTo(x - 4 * dir, 4.5);
        canvas.drawPath(p, chevPaint);
      }
    }
    canvas.restore();

    _drawText(
      canvas,
      snap.spec.label,
      center + Offset(0, hPx / 2 + 16),
      color: ManimColors.teal,
      fontSize: 9.5,
      withBackdrop: true,
      avoidOverlap: true,
    );
  }

  /// Renders translucent `liquid_tank` with animated surface wave ripples & glass beaker walls.
  void _drawLiquidTank(Canvas canvas, BodySnapshot snap) {
    final wPx = snap.spec.width * transform.scale;
    final hPx = snap.spec.height * transform.scale;
    final center = transform.toScreen(snap.position);
    final rect = Rect.fromCenter(center: center, width: wPx, height: hPx);

    // Animated water surface wave path
    final wavePath = Path()..moveTo(rect.left, rect.bottom);
    const steps = 28;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = rect.left + wPx * t;
      final wave = math.sin(t * math.pi * 4 + engine.elapsedTime * 3.0) * 2.4;
      wavePath.lineTo(x, rect.top + wave);
    }
    wavePath
      ..lineTo(rect.right, rect.bottom)
      ..close();

    canvas.drawPath(
      wavePath,
      Paint()..color = const Color(0xFF1E88A8).withValues(alpha: 0.24),
    );
    canvas.drawLine(
      Offset(rect.left, rect.top),
      Offset(rect.right, rect.top),
      Paint()
        ..color = ManimColors.teal.withValues(alpha: 0.72)
        ..strokeWidth = 1.6,
    );

    // U-shaped glass beaker border
    final wallPaint = Paint()
      ..color = ManimColors.muted.withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final wallPath = Path()
      ..moveTo(rect.left, rect.top - 10)
      ..lineTo(rect.left, rect.bottom)
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.right, rect.top - 10);
    canvas.drawPath(wallPath, wallPaint);

    _drawText(
      canvas,
      snap.spec.label,
      Offset(rect.right - 52, rect.bottom - 12),
      color: ManimColors.teal,
      fontSize: 9.0,
      withBackdrop: true,
      avoidOverlap: true,
    );
  }

  /// Renders thin `convex_lens` with principal optical axis and F / 2F markers.
  void _drawConvexLens(Canvas canvas, BodySnapshot snap) {
    final center = transform.toScreen(snap.position);
    final halfH = math.max(32.0, (snap.spec.height / 2.0) * transform.scale);
    final fPx = math.max(0.4, snap.spec.radius) * transform.scale;

    // Principal optical axis
    _drawDashedLine(
      canvas,
      Offset(12, center.dy),
      Offset(_canvasSize.width - 12, center.dy),
      Paint()
        ..color = ManimColors.muted.withValues(alpha: 0.45)
        ..strokeWidth = 1.0,
    );

    // Biconvex lens curve
    final lensPath = Path()
      ..moveTo(center.dx, center.dy - halfH)
      ..quadraticBezierTo(center.dx + 14, center.dy, center.dx, center.dy + halfH)
      ..quadraticBezierTo(center.dx - 14, center.dy, center.dx, center.dy - halfH)
      ..close();
    canvas.drawPath(lensPath, Paint()..color = ManimColors.teal.withValues(alpha: 0.18));
    canvas.drawPath(
      lensPath,
      Paint()
        ..color = ManimColors.teal
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // F & 2F markers on both sides
    for (final sign in [-1.0, 1.0]) {
      final fPt = Offset(center.dx + sign * fPx, center.dy);
      final f2Pt = Offset(center.dx + sign * fPx * 2, center.dy);
      canvas.drawCircle(fPt, 3.2, Paint()..color = ManimColors.gold);
      _drawText(canvas, 'F', fPt + const Offset(0, 12), color: ManimColors.gold, fontSize: 9.0);
      if (f2Pt.dx > 16 && f2Pt.dx < _canvasSize.width - 16) {
        canvas.drawCircle(f2Pt, 2.4, Paint()..color = ManimColors.muted);
        _drawText(canvas, '2F', f2Pt + const Offset(0, 12), color: ManimColors.muted, fontSize: 8.5);
      }
    }

    _drawText(
      canvas,
      snap.spec.label,
      Offset(center.dx, center.dy - halfH - 14),
      color: ManimColors.teal,
      fontSize: 9.5,
      withBackdrop: true,
      avoidOverlap: true,
    );
  }

  /// Renders reflective `plane_mirror` with hatched backing strokes.
  void _drawPlaneMirror(Canvas canvas, BodySnapshot snap) {
    final len = math.max(1.2, snap.spec.width);
    final rad = snap.spec.angleDeg * math.pi / 180.0;
    final half = Vector2(math.cos(rad) * len / 2.0, math.sin(rad) * len / 2.0);
    final p1 = transform.toScreen(snap.position - half);
    final p2 = transform.toScreen(snap.position + half);

    canvas.drawLine(
      p1,
      p2,
      Paint()
        ..color = ManimColors.teal
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round,
    );

    final dir = (p2 - p1);
    final dist = dir.distance;
    if (dist > 8) {
      final u = dir / dist;
      final backNormal = Offset(-u.dy, u.dx);
      final hatchPaint = Paint()
        ..color = ManimColors.muted.withValues(alpha: 0.7)
        ..strokeWidth = 1.1;
      for (double d = 4; d < dist; d += 9) {
        final base = p1 + u * d;
        canvas.drawLine(base, base + backNormal * 7 - u * 4, hatchPaint);
      }
    }

    _drawText(
      canvas,
      snap.spec.label,
      Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2 + 20),
      color: ManimColors.ink,
      fontSize: 9.5,
      withBackdrop: true,
      avoidOverlap: true,
    );
  }

  /// Renders draggable optical object arrow or laser source (`light_*`).
  void _drawLightSource(Canvas canvas, BodySnapshot snap) {
    final base = transform.toScreen(snap.position);
    final objH = math.max(0.4, snap.spec.height);
    final tip = transform.toScreen(snap.position + Vector2(0, objH));
    final isDragged = engine.draggedBodyId == snap.spec.id;

    _drawArrow(
      canvas,
      base,
      tip,
      isDragged ? ManimColors.coral : ManimColors.gold,
      snap.spec.label,
      labelOffset: const Offset(0, -14),
      strokeWidth: 2.6,
      headLen: 9.0,
    );
  }

  /// Real-time 2D Geometric Optics ray tracer for `convex_lens` (3-ray imaging)
  /// and `plane_mirror` (exact reflection law θ_i = θ_r).
  void _drawOpticsRays(Canvas canvas, List<BodySnapshot> bodies) {
    final lights = bodies.where((b) => b.spec.id.startsWith('light')).toList();
    if (lights.isEmpty) return;
    final lenses = bodies.where((b) => b.spec.id.startsWith('lens')).toList();
    final mirrors = bodies.where((b) => b.spec.id.startsWith('mirror')).toList();

    // 1. Convex Lens real-time thin-lens imaging
    for (final lens in lenses) {
      final f = math.max(0.4, lens.spec.radius);
      final lx = lens.position.x;
      final ly = lens.position.y;
      for (final obj in lights) {
        final ox = obj.position.x;
        final hObj = math.max(0.4, obj.spec.height);
        final u = lx - ox;
        if (u.abs() < 0.08) continue;

        final objTip = Vector2(ox, ly + hObj);
        final lensHit = Vector2(lx, ly + hObj);
        final lensCenter = Vector2(lx, ly);

        final rayPaint = Paint()
          ..color = ManimColors.gold.withValues(alpha: 0.78)
          ..strokeWidth = 1.4;
        final virtualPaint = Paint()
          ..color = ManimColors.violet.withValues(alpha: 0.65)
          ..strokeWidth = 1.2;

        // Incident parallel ray (object tip -> lens)
        canvas.drawLine(
          transform.toScreen(objTip),
          transform.toScreen(lensHit),
          rayPaint,
        );

        if ((u - f).abs() < 0.08) {
          // Object at focal plane -> emerging parallel rays
          final dir = Vector2(f, -hObj);
          final dirLen = dir.length;
          if (dirLen > 1e-4) {
            final uDir = dir / dirLen;
            canvas.drawLine(
              transform.toScreen(lensHit),
              transform.toScreen(lensHit + uDir * 4.5),
              rayPaint,
            );
            canvas.drawLine(
              transform.toScreen(objTip),
              transform.toScreen(lensCenter + uDir * 4.5),
              rayPaint,
            );
          }
          continue;
        }

        final v = (u * f) / (u - f);
        final mag = -v / u;
        final imgX = lx + v;
        final imgTip = Vector2(imgX, ly + hObj * mag);
        final imgBase = Vector2(imgX, ly);

        if (v > 0) {
          // Real inverted image on opposite side
          canvas.drawLine(
            transform.toScreen(lensHit),
            transform.toScreen(imgTip),
            rayPaint,
          );
          canvas.drawLine(
            transform.toScreen(objTip),
            transform.toScreen(imgTip),
            rayPaint,
          );
          _drawArrow(
            canvas,
            transform.toScreen(imgBase),
            transform.toScreen(imgTip),
            ManimColors.coral,
            '实像 (${mag.abs().toStringAsFixed(1)}×)',
            labelOffset: const Offset(0, 14),
            strokeWidth: 2.3,
          );
        } else {
          // Virtual upright magnified image on same side (backward dashed extensions)
          final rightFocus = Vector2(lx + f, ly);
          final refractedDir = (rightFocus - lensHit)..normalize();
          final centerDir = (lensCenter - objTip)..normalize();
          canvas.drawLine(
            transform.toScreen(lensHit),
            transform.toScreen(lensHit + refractedDir * 3.5),
            rayPaint,
          );
          canvas.drawLine(
            transform.toScreen(objTip),
            transform.toScreen(lensCenter + centerDir * 3.5),
            rayPaint,
          );
          _drawDashedLine(
            canvas,
            transform.toScreen(lensHit),
            transform.toScreen(imgTip),
            virtualPaint,
          );
          _drawDashedLine(
            canvas,
            transform.toScreen(objTip),
            transform.toScreen(imgTip),
            virtualPaint,
          );
          _drawArrow(
            canvas,
            transform.toScreen(imgBase),
            transform.toScreen(imgTip),
            ManimColors.violet,
            '虚像 (${mag.abs().toStringAsFixed(1)}×)',
            labelOffset: const Offset(0, -14),
            strokeWidth: 2.1,
          );
        }
      }
    }

    // 2. Plane Mirror exact reflection law (θ_i = θ_r)
    for (final mirror in mirrors) {
      final rad = mirror.spec.angleDeg * math.pi / 180.0;
      final tVec = Vector2(math.cos(rad), math.sin(rad));
      var nVec = Vector2(-math.sin(rad), math.cos(rad));
      final halfLen = math.max(0.6, mirror.spec.width / 2.0);
      final mPos = mirror.position;

      for (final obj in lights) {
        final origin = obj.position + Vector2(0, math.max(0.3, obj.spec.height));
        final rawDir = Vector2(
          obj.spec.vx.abs() > 0.05 ? obj.spec.vx : 1.0,
          obj.spec.vy.abs() > 0.05 ? obj.spec.vy : -0.8,
        );
        final d = rawDir..normalize();
        if (nVec.dot(mPos - origin) > 0) nVec = -nVec;

        final denom = d.dot(nVec);
        if (denom.abs() < 1e-4) continue;
        final tHit = (mPos - origin).dot(nVec) / denom;
        if (tHit <= 0.05) continue;
        final hit = origin + d * tHit;
        if ((hit - mPos).dot(tVec).abs() > halfLen) continue;

        final reflected = d - nVec * (2.0 * d.dot(nVec));
        final hitPx = transform.toScreen(hit);
        canvas.drawLine(
          transform.toScreen(origin),
          hitPx,
          Paint()
            ..color = ManimColors.gold
            ..strokeWidth = 2.0,
        );
        _drawArrow(
          canvas,
          hitPx,
          transform.toScreen(hit + reflected * 3.4),
          ManimColors.teal,
          '反射光线',
          labelOffset: const Offset(18, -10),
          strokeWidth: 2.0,
        );
        _drawDashedLine(
          canvas,
          hitPx,
          transform.toScreen(hit + nVec * 1.6),
          Paint()
            ..color = ManimColors.muted.withValues(alpha: 0.7)
            ..strokeWidth = 1.1,
        );
      }
    }
  }

  /// Renders smooth `arc_track` circular ramp primitive with center radius guide.
  void _drawArcTrack(Canvas canvas, BodySnapshot snap) {
    final r = math.max(0.5, snap.spec.radius);
    final startRad = snap.spec.width * math.pi / 180.0;
    final endRad = snap.spec.height * math.pi / 180.0;
    const segments = 28;

    final path = Path();
    for (var i = 0; i <= segments; i++) {
      final a = startRad + (endRad - startRad) * (i / segments);
      final pt = transform.toScreen(
        Vector2(snap.position.x + math.cos(a) * r, snap.position.y + math.sin(a) * r),
      );
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF4B627D).withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = ManimColors.teal.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    final centerPx = transform.toScreen(snap.position);
    final midA = (startRad + endRad) / 2.0;
    final midArc = transform.toScreen(
      Vector2(snap.position.x + math.cos(midA) * r, snap.position.y + math.sin(midA) * r),
    );
    _drawDashedLine(
      canvas,
      centerPx,
      midArc,
      Paint()
        ..color = ManimColors.muted.withValues(alpha: 0.55)
        ..strokeWidth = 1.0,
    );
    canvas.drawCircle(centerPx, 3.0, Paint()..color = ManimColors.gold);
    _drawText(
      canvas,
      snap.spec.label,
      Offset((centerPx.dx + midArc.dx) / 2.0 + 18, (centerPx.dy + midArc.dy) / 2.0),
      color: ManimColors.ink,
      fontSize: 9.5,
      withBackdrop: true,
      avoidOverlap: true,
    );
  }

  /// Renders `magnetic_field` (× / · grid) or `electric_field` (parallel arrows) sensor zone.
  void _drawFieldRegion(Canvas canvas, BodySnapshot snap) {
    final wPx = snap.spec.width * transform.scale;
    final hPx = snap.spec.height * transform.scale;
    final center = transform.toScreen(snap.position);
    final rect = Rect.fromCenter(center: center, width: wPx, height: hPx);
    final isMagnetic = snap.spec.id.startsWith('field_b');
    final color = isMagnetic ? ManimColors.teal : ManimColors.gold;

    canvas.drawRect(rect, Paint()..color = color.withValues(alpha: 0.06));
    final borderPaint = Paint()
      ..color = color.withValues(alpha: 0.5)
      ..strokeWidth = 1.1;
    _drawDashedLine(canvas, rect.topLeft, rect.topRight, borderPaint);
    _drawDashedLine(canvas, rect.topRight, rect.bottomRight, borderPaint);
    _drawDashedLine(canvas, rect.bottomRight, rect.bottomLeft, borderPaint);
    _drawDashedLine(canvas, rect.bottomLeft, rect.topLeft, borderPaint);

    if (isMagnetic) {
      final intoScreen = snap.spec.angleDeg <= 0;
      final markPaint = Paint()
        ..color = color.withValues(alpha: 0.45)
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round;
      const step = 34.0;
      for (double x = rect.left + step * 0.6; x < rect.right - 10; x += step) {
        for (double y = rect.top + step * 0.6; y < rect.bottom - 10; y += step) {
          if (intoScreen) {
            canvas.drawLine(Offset(x - 3.5, y - 3.5), Offset(x + 3.5, y + 3.5), markPaint);
            canvas.drawLine(Offset(x + 3.5, y - 3.5), Offset(x - 3.5, y + 3.5), markPaint);
          } else {
            canvas.drawCircle(Offset(x, y), 2.3, Paint()..color = color.withValues(alpha: 0.55));
          }
        }
      }
    } else {
      final eVec = Offset(snap.spec.vx, -snap.spec.vy);
      final eMag = eVec.distance;
      if (eMag > 1e-3) {
        final dir = eVec / eMag;
        final arrowPaint = Paint()
          ..color = color.withValues(alpha: 0.38)
          ..strokeWidth = 1.2;
        const step = 42.0;
        for (double x = rect.left + 24; x < rect.right - 18; x += step) {
          for (double y = rect.top + 24; y < rect.bottom - 18; y += step) {
            final s = Offset(x, y) - dir * 10;
            final e = Offset(x, y) + dir * 10;
            canvas.drawLine(s, e, arrowPaint);
            canvas.drawCircle(e, 1.8, Paint()..color = color.withValues(alpha: 0.55));
          }
        }
      }
    }

    _drawText(
      canvas,
      snap.spec.label,
      Offset(rect.right - 56, rect.top + 12),
      color: color,
      fontSize: 9.0,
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
