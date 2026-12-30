import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/manim_theme.dart';
import '../engines/circuit_engine.dart';

class CircuitCanvas extends StatelessWidget {
  final CircuitEngine engine;
  final Listenable? repaint;

  /// When `false`, fixed screen-space overlays (bottom switch hint badge) are
  /// omitted so an outer zoom/pan container can render [CircuitOverlay] fixed.
  final bool showOverlay;
  final void Function(String switchId) onSwitchToggled;

  const CircuitCanvas({
    super.key,
    required this.engine,
    this.repaint,
    this.showOverlay = true,
    required this.onSwitchToggled,
  });

  static _CircuitTransform _computeTransformFor(
    CircuitEngine engine,
    Size size,
  ) {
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
    const padX = 76.0;
    const padY = 64.0;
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

  /// Hit-tests drawn circuit elements at [localPosition] (in unscaled
  /// canvas-local coordinates of a [canvasSize] viewport).
  ///
  /// Returns the hit [CircuitElement.id] (prioritizing switches, then active
  /// components, then wires) or `null` if [localPosition] is on empty space.
  static String? hitTestElement(
    CircuitEngine engine,
    Offset localPosition,
    Size canvasSize, {
    bool switchesOnly = false,
    double hitRadiusPx = 22.0,
  }) {
    if (canvasSize.isEmpty || engine.elements.isEmpty) return null;
    final transform = _computeTransformFor(engine, canvasSize);

    // 1. Prioritize interactive switches (matches 44px tap zone)
    for (final sw in engine.switches) {
      final p1 = transform.toScreen(sw.x1, sw.y1);
      final p2 = transform.toScreen(sw.x2, sw.y2);
      final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
      if ((localPosition - mid).distance <= math.max(hitRadiusPx, 36.0) ||
          _distanceToSegment(localPosition, p1, p2) <= hitRadiusPx) {
        return sw.id;
      }
    }
    if (switchesOnly) return null;

    // 2. Resistors, rheostats, bulbs, meters & voltage sources (wider body hitbox)
    for (final e in engine.elements) {
      if (e.type != CircuitComponentType.resistor &&
          e.type != CircuitComponentType.rheostat &&
          e.type != CircuitComponentType.bulb &&
          e.type != CircuitComponentType.ammeter &&
          e.type != CircuitComponentType.voltmeter &&
          e.type != CircuitComponentType.voltageSource) {
        continue;
      }
      final p1 = transform.toScreen(e.x1, e.y1);
      final p2 = transform.toScreen(e.x2, e.y2);
      if (_distanceToSegment(localPosition, p1, p2) <= hitRadiusPx + 6.0) {
        return e.id;
      }
    }

    // 3. Wires & terminals
    for (final e in engine.elements) {
      if (e.type != CircuitComponentType.wire) continue;
      final p1 = transform.toScreen(e.x1, e.y1);
      final p2 = transform.toScreen(e.x2, e.y2);
      if (_distanceToSegment(localPosition, p1, p2) <= math.min(hitRadiusPx, 14.0)) {
        return e.id;
      }
    }

    return null;
  }

  static double _distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq < 1e-6) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq)
        .clamp(0.0, 1.0);
    final proj = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
    return (p - proj).distance;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final transform = _computeTransformFor(engine, size);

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
              showOverlay: showOverlay,
            ),
          ),
        );
      },
    );
  }
}

/// Fixed screen-space overlay layer for [CircuitCanvas] (bottom interaction hint).
///
/// Mount inside an outer [Stack] above a zoomed/panned [CircuitCanvas] with
/// `showOverlay: false`.
class CircuitOverlay extends StatelessWidget {
  final CircuitEngine engine;
  final Listenable? repaint;
  final double bottomInset;

  const CircuitOverlay({
    super.key,
    required this.engine,
    this.repaint,
    this.bottomInset = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: _CircuitOverlayPainter(
          engine: engine,
          repaint: repaint,
          bottomInset: bottomInset,
        ),
      ),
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
  final bool showOverlay;

  _CircuitPainter({
    required this.engine,
    super.repaint,
    required this.transform,
    required this.showOverlay,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Math-To-Manim radial spotlight stage backdrop
    canvas.drawRect(Offset.zero & size, Paint()..color = ManimColors.bg);
    final spotlight = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0.0, 0.05),
        radius: 0.78,
        colors: [ManimColors.stageCenter, ManimColors.bg],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, spotlight);

    // Subtle breadboard coordinate dots
    final dotPaint = Paint()..color = ManimColors.line.withValues(alpha: 0.65);
    for (double x = 22; x < size.width; x += 24) {
      for (double y = 22; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), 1.0, dotPaint);
      }
    }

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
        case CircuitComponentType.rheostat:
          _drawRheostat(canvas, p1, p2, e);
          break;
        case CircuitComponentType.bulb:
          _drawBulb(canvas, p1, p2, e);
          break;
        case CircuitComponentType.ammeter:
          _drawInlineMeter(canvas, p1, p2, e, isAmmeter: true);
          break;
        case CircuitComponentType.voltmeter:
          _drawInlineMeter(canvas, p1, p2, e, isAmmeter: false);
          break;
      }

      if (e.currentA.abs() > 1e-4) {
        _drawCurrentDots(canvas, p1, p2, e.currentA);
      }
    }

    // Crisp terminal nodes
    final jointFill = Paint()..color = ManimColors.teal;
    final jointRing = Paint()
      ..color = ManimColors.bg
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    for (final e in engine.elements) {
      for (final p in [
        transform.toScreen(e.x1, e.y1),
        transform.toScreen(e.x2, e.y2),
      ]) {
        canvas.drawCircle(p, 4.0, jointFill);
        canvas.drawCircle(p, 4.0, jointRing);
      }
    }

    // Draw virtual Ammeter (A) on the main return wire & Voltmeter (V) near source
    _drawVirtualMeters(canvas);

    // Fixed screen-space overlay hint
    if (showOverlay) {
      _CircuitOverlayPainter.paintOverlay(canvas, size, engine: engine);
    }
  }

  void _drawWire(Canvas canvas, Offset p1, Offset p2, CircuitElement e) {
    final active = e.currentA.abs() > 1e-4;
    final paint = Paint()
      ..color = active ? ManimColors.teal : ManimColors.line
      ..strokeWidth = active ? 2.6 : 2.0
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
      ..color = ManimColors.muted
      ..strokeWidth = 2.2;

    const gap = 12.0;
    canvas.drawLine(p1, mid - u * gap, wirePaint);
    canvas.drawLine(mid + u * gap, p2, wirePaint);

    // Negative short thick plate (near p1)
    canvas.drawLine(
      mid - u * gap - perp * 11,
      mid - u * gap + perp * 11,
      Paint()
        ..color = ManimColors.violet
        ..strokeWidth = 3.8
        ..strokeCap = StrokeCap.round,
    );

    // Positive long thin plate (near p2)
    canvas.drawLine(
      mid + u * gap - perp * 20,
      mid + u * gap + perp * 20,
      Paint()
        ..color = ManimColors.gold
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round,
    );

    final rSuffix = e.internalResistanceOhm > 1e-3
        ? ' (r=${e.internalResistanceOhm.toStringAsFixed(1)}Ω)'
        : '';
    _drawBadge(
      canvas,
      '${e.id} ${e.value.toStringAsFixed(1)}V$rSuffix',
      mid - perp * 44,
      ManimColors.gold,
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
      ..color = e.isClosed ? ManimColors.teal : ManimColors.muted
      ..strokeWidth = 2.4;
    canvas.drawLine(p1, leadEnd1, wirePaint);
    canvas.drawLine(leadStart2, p2, wirePaint);

    final armEnd = e.isClosed ? leadStart2 : (leadStart2 - perp * 22);
    canvas.drawLine(
      leadEnd1,
      armEnd,
      Paint()
        ..color = e.isClosed ? ManimColors.teal : ManimColors.gold
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawCircle(leadEnd1, 3.6, Paint()..color = ManimColors.ink);
    canvas.drawCircle(leadStart2, 3.6, Paint()..color = ManimColors.ink);

    final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
    _drawBadge(
      canvas,
      '${e.id} ${e.isClosed ? "闭合" : "断开"}',
      mid - perp * 28,
      e.isClosed ? ManimColors.teal : ManimColors.gold,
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
      ..color = e.currentA.abs() > 1e-4 ? ManimColors.teal : ManimColors.line
      ..strokeWidth = 2.4;
    canvas.drawLine(p1, startBody, wirePaint);
    canvas.drawLine(endBody, p2, wirePaint);

    final bodyPath = Path()
      ..moveTo(startBody.dx - perp.dx * 10, startBody.dy - perp.dy * 10)
      ..lineTo(endBody.dx - perp.dx * 10, endBody.dy - perp.dy * 10)
      ..lineTo(endBody.dx + perp.dx * 10, endBody.dy + perp.dy * 10)
      ..lineTo(startBody.dx + perp.dx * 10, startBody.dy + perp.dy * 10)
      ..close();

    canvas.drawPath(
      bodyPath,
      Paint()..color = ManimColors.violet.withValues(alpha: 0.2),
    );
    canvas.drawPath(
      bodyPath,
      Paint()
        ..color = ManimColors.violet
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9,
    );

    final isHorizontal = (p2.dx - p1.dx).abs() > (p2.dy - p1.dy).abs();
    final labelOffset = isHorizontal ? const Offset(0, -28) : const Offset(54, 0);
    final vDrop = e.voltageDropV.abs().toStringAsFixed(1);
    final iMa = (e.currentA.abs() * 1000).toStringAsFixed(1);
    final badgeText = engine.resistors.length >= 3
        ? '${e.id} ${e.value.toStringAsFixed(0)}Ω\n${vDrop}V · ${iMa}mA'
        : '${e.id} ${e.value.toStringAsFixed(0)}Ω (${vDrop}V)';
    _drawBadge(
      canvas,
      badgeText,
      mid + labelOffset,
      ManimColors.gold,
      fontSize: engine.resistors.length >= 3 ? 9.5 : 10.5,
    );
  }

  /// Renders variable resistor (`rheostat`) with a live moving wiper arrow.
  void _drawRheostat(Canvas canvas, Offset p1, Offset p2, CircuitElement e) {
    final vec = p2 - p1;
    final len = vec.distance;
    if (len < 1) return;
    final u = vec / len;
    final perp = Offset(-u.dy, u.dx);
    final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);

    final bodyHalf = math.min(30.0, len * 0.34);
    final startBody = mid - u * bodyHalf;
    final endBody = mid + u * bodyHalf;

    final wirePaint = Paint()
      ..color = e.currentA.abs() > 1e-4 ? ManimColors.teal : ManimColors.line
      ..strokeWidth = 2.4;
    canvas.drawLine(p1, startBody, wirePaint);
    canvas.drawLine(endBody, p2, wirePaint);

    final bodyPath = Path()
      ..moveTo(startBody.dx - perp.dx * 10, startBody.dy - perp.dy * 10)
      ..lineTo(endBody.dx - perp.dx * 10, endBody.dy - perp.dy * 10)
      ..lineTo(endBody.dx + perp.dx * 10, endBody.dy + perp.dy * 10)
      ..lineTo(startBody.dx + perp.dx * 10, startBody.dy + perp.dy * 10)
      ..close();
    canvas.drawPath(bodyPath, Paint()..color = ManimColors.teal.withValues(alpha: 0.16));
    canvas.drawPath(
      bodyPath,
      Paint()
        ..color = ManimColors.teal
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9,
    );

    // Moving sliding wiper arrow along resistor body proportional to value / maxValue
    final frac = e.maxValue > 1e-3 ? (e.value / e.maxValue).clamp(0.08, 0.92) : 0.5;
    final wiperTip = startBody + (endBody - startBody) * frac - perp * 11;
    final wiperTail = wiperTip - perp * 16;
    final wiperPaint = Paint()
      ..color = ManimColors.gold
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(wiperTail, wiperTip, wiperPaint);
    canvas.drawLine(wiperTip, wiperTip - perp * 5 - u * 4, wiperPaint);
    canvas.drawLine(wiperTip, wiperTip - perp * 5 + u * 4, wiperPaint);

    final vDrop = e.voltageDropV.abs().toStringAsFixed(1);
    _drawBadge(
      canvas,
      '${e.id} ${e.value.toStringAsFixed(0)}Ω (${vDrop}V)',
      mid - perp * 38,
      ManimColors.gold,
      fontSize: 9.5,
    );
  }

  /// Renders incandescent lamp (`bulb`) with real-time radial glow driven by live power P.
  void _drawBulb(Canvas canvas, Offset p1, Offset p2, CircuitElement e) {
    final vec = p2 - p1;
    final len = vec.distance;
    if (len < 1) return;
    final u = vec / len;
    final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
    const r = 16.0;

    final active = e.currentA.abs() > 1e-4;
    final wirePaint = Paint()
      ..color = active ? ManimColors.teal : ManimColors.line
      ..strokeWidth = 2.4;
    canvas.drawLine(p1, mid - u * r, wirePaint);
    canvas.drawLine(mid + u * r, p2, wirePaint);

    final rated = e.maxValue > 0.05 ? e.maxValue : 2.0;
    final brightness = (e.powerW / rated).clamp(0.0, 1.3);
    if (brightness > 0.03) {
      final glowR = r * (1.5 + brightness * 1.1);
      final glowPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            ManimColors.gold.withValues(alpha: (0.65 * brightness).clamp(0.1, 0.8)),
            ManimColors.gold.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: mid, radius: glowR));
      canvas.drawCircle(mid, glowR, glowPaint);
    }

    canvas.drawCircle(mid, r, Paint()..color = ManimColors.bg);
    final lampColor = brightness > 0.05 ? ManimColors.gold : ManimColors.muted;
    canvas.drawCircle(
      mid,
      r,
      Paint()
        ..color = lampColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    // Classic × filament cross inside circle
    final d = r * 0.62;
    final crossPaint = Paint()
      ..color = lampColor
      ..strokeWidth = 1.6;
    canvas.drawLine(mid + Offset(-d, -d), mid + Offset(d, d), crossPaint);
    canvas.drawLine(mid + Offset(d, -d), mid + Offset(-d, d), crossPaint);

    _drawBadge(
      canvas,
      '${e.id} ${e.powerW.toStringAsFixed(2)}W',
      mid + const Offset(0, -28),
      ManimColors.gold,
      fontSize: 9.5,
    );
  }

  /// Renders standalone circuit `ammeter` (A) or `voltmeter` (V) placed directly in netlist.
  void _drawInlineMeter(
    Canvas canvas,
    Offset p1,
    Offset p2,
    CircuitElement e, {
    required bool isAmmeter,
  }) {
    final vec = p2 - p1;
    final len = vec.distance;
    if (len < 1) return;
    final u = vec / len;
    final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
    const r = 14.0;

    final leadColor = isAmmeter
        ? (e.currentA.abs() > 1e-4 ? ManimColors.teal : ManimColors.line)
        : ManimColors.gold.withValues(alpha: 0.7);
    canvas.drawLine(p1, mid - u * r, Paint()..color = leadColor..strokeWidth = 2.0);
    canvas.drawLine(mid + u * r, p2, Paint()..color = leadColor..strokeWidth = 2.0);

    final reading = isAmmeter
        ? '${(e.currentA.abs() * 1000).toStringAsFixed(1)}mA'
        : '${e.voltageDropV.abs().toStringAsFixed(2)}V';
    _drawMeterDial(
      canvas,
      center: mid,
      symbol: isAmmeter ? 'A' : 'V',
      reading: reading,
      ringColor: isAmmeter ? ManimColors.teal : ManimColors.gold,
      readingOffset: const Offset(0, 24),
      radius: r,
    );
  }

  /// Renders circular laboratory Ammeter (A) on main return wire and Voltmeter (V)
  /// across the DC source (skipped if explicit standalone meters exist in netlist).
  void _drawVirtualMeters(Canvas canvas) {
    final sources = engine.voltageSources;
    if (sources.isEmpty) return;

    final src = sources.first;
    if (engine.ammeters.isEmpty) {
      final negKey = '${src.x1.round()},${src.y1.round()}';
      CircuitElement? mainReturnWire;
      for (final e in engine.elements) {
        if (e.type != CircuitComponentType.wire) continue;
        final k1 = '${e.x1.round()},${e.y1.round()}';
        final k2 = '${e.x2.round()},${e.y2.round()}';
        if (k1 == negKey || k2 == negKey) {
          mainReturnWire = e;
          break;
        }
      }

      if (mainReturnWire != null) {
        final p1 = transform.toScreen(mainReturnWire.x1, mainReturnWire.y1);
        final p2 = transform.toScreen(mainReturnWire.x2, mainReturnWire.y2);
        final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
        final active = engine.totalCurrentA > 1e-4;
        _drawMeterDial(
          canvas,
          center: mid,
          symbol: 'A',
          reading: '${(engine.totalCurrentA * 1000).toStringAsFixed(1)}mA',
          ringColor: active ? ManimColors.teal : ManimColors.muted,
          readingOffset: const Offset(0, 24),
        );
      }
    }

    if (engine.voltmeters.isEmpty) {
      final sp1 = transform.toScreen(src.x1, src.y1);
      final sp2 = transform.toScreen(src.x2, src.y2);
      final sMid = Offset((sp1.dx + sp2.dx) / 2, (sp1.dy + sp2.dy) / 2);
      final vCenter = sMid + const Offset(-42, 26);
      _drawMeterDial(
        canvas,
        center: vCenter,
        symbol: 'V',
        reading: '${engine.totalVoltageV.toStringAsFixed(1)}V',
        ringColor: ManimColors.gold,
        readingOffset: const Offset(0, 22),
        radius: 12.0,
      );
    }
  }

  void _drawMeterDial(
    Canvas canvas, {
    required Offset center,
    required String symbol,
    required String reading,
    required Color ringColor,
    required Offset readingOffset,
    double radius = 14.0,
  }) {
    canvas.drawCircle(center, radius, Paint()..color = ManimColors.bg);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: symbol,
        style: TextStyle(
          color: ringColor,
          fontSize: radius * 0.85,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));

    _drawBadge(
      canvas,
      reading,
      center + readingOffset,
      ringColor,
      fontSize: 9.5,
    );
  }

  void _drawCurrentDots(Canvas canvas, Offset p1, Offset p2, double currentA) {
    final start = currentA >= 0 ? p1 : p2;
    final end = currentA >= 0 ? p2 : p1;
    final dist = (end - start).distance;
    final count = math.max(2, (dist / 36).round());

    final glowPaint = Paint()..color = ManimColors.gold.withValues(alpha: 0.32);
    final corePaint = Paint()..color = ManimColors.gold;

    for (var i = 0; i < count; i++) {
      final t = (i / count + engine.electronPhase) % 1.0;
      final pt = Offset.lerp(start, end, t)!;
      canvas.drawCircle(pt, 5.2, glowPaint);
      canvas.drawCircle(pt, 2.4, corePaint);
    }
  }

  void _drawBadge(
    Canvas canvas,
    String text,
    Offset center,
    Color color, {
    double fontSize = 10.5,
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
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(topLeft.dx - 5, topLeft.dy - 2, tp.width + 10, tp.height + 4),
      const Radius.circular(2),
    );
    canvas.drawRRect(
      rect,
      Paint()..color = ManimColors.bg.withValues(alpha: 0.82),
    );
    tp.paint(canvas, topLeft);
  }

  @override
  bool shouldRepaint(covariant _CircuitPainter oldDelegate) => true;
}

class _CircuitOverlayPainter extends CustomPainter {
  final CircuitEngine engine;
  final double bottomInset;

  _CircuitOverlayPainter({
    required this.engine,
    super.repaint,
    required this.bottomInset,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintOverlay(canvas, size, engine: engine, bottomInset: bottomInset);
  }

  static void paintOverlay(
    Canvas canvas,
    Size size, {
    required CircuitEngine engine,
    double bottomInset = 0.0,
  }) {
    if (size.isEmpty) return;
    final switches = engine.switches;
    final hintText = switches.isNotEmpty
        ? 'TAP SWITCH ${switches.map((s) => s.id).join(" / ")} · 点击开关通断电路'
        : 'USE SLIDERS BELOW TO ADJUST CIRCUIT';

    final tp = TextPainter(
      text: TextSpan(
        text: hintText,
        style: const TextStyle(
          color: ManimColors.muted,
          fontSize: 9.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final center = Offset(size.width / 2, size.height - 15 - bottomInset);
    final topLeft = Offset(center.dx - tp.width / 2, center.dy - tp.height / 2);
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(topLeft.dx - 5, topLeft.dy - 2, tp.width + 10, tp.height + 4),
      const Radius.circular(2),
    );
    canvas.drawRRect(
      rect,
      Paint()..color = ManimColors.bg.withValues(alpha: 0.82),
    );
    tp.paint(canvas, topLeft);
  }

  @override
  bool shouldRepaint(covariant _CircuitOverlayPainter oldDelegate) => true;
}
