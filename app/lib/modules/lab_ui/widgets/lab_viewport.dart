import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/manim_theme.dart';

/// Keeps the transform outside the simulation and reserves multi-touch for
/// viewport navigation. Single-pointer interactions go to the original canvas.
class LabViewport extends StatefulWidget {
  final Widget child;
  final bool showDragHint;
  final VoidCallback onMultitouchStart;

  const LabViewport({
    super.key,
    required this.child,
    this.showDragHint = false,
    required this.onMultitouchStart,
  });

  @override
  State<LabViewport> createState() => LabViewportState();
}

class LabViewportState extends State<LabViewport> {
  final _pointers = <int, Offset>{};
  double _scale = 1;
  Offset _offset = Offset.zero;
  bool _multitouch = false;
  bool _contentTap = false;
  Offset? _tapOrigin;
  Duration? _lastTapTime;
  Offset? _lastTapPosition;

  bool get isNavigating => _multitouch;

  /// Interactive canvas controls report consumed taps so double taps there
  /// don't also reset the viewport.
  void markContentTap() {
    _contentTap = true;
    _lastTapTime = null;
  }

  Offset _boundedOffset(Offset offset, double scale, Size size) => Offset(
    offset.dx.clamp(size.width * (1 - scale), 0.0),
    offset.dy.clamp(size.height * (1 - scale), 0.0),
  );

  void _down(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 1) {
      _tapOrigin = event.localPosition;
      _contentTap = false;
      return;
    }
    if (!_multitouch) {
      _multitouch = true;
      _lastTapTime = null;
      widget.onMultitouchStart();
    }
    // Cancel the current canvas recognizers, while keeping the original hit
    // paths so this raw pointer listener still receives movement and release.
    for (final pointer in _pointers.keys) {
      GestureBinding.instance.pointerRouter.route(
        PointerCancelEvent(pointer: pointer, kind: event.kind),
      );
    }
  }

  void _move(PointerMoveEvent event, Size size) {
    if (!_pointers.containsKey(event.pointer)) return;
    final previous = _pointers.values.take(2).toList();
    _pointers[event.pointer] = event.localPosition;
    if (previous.length < 2) {
      final origin = _tapOrigin;
      if (origin != null &&
          (origin - event.localPosition).distance > kTouchSlop) {
        _tapOrigin = null;
      }
      return;
    }

    final current = _pointers.values.take(2).toList();
    final before = (previous[0] + previous[1]) / 2;
    final after = (current[0] + current[1]) / 2;
    final oldDistance = (previous[0] - previous[1]).distance;
    final distance = (current[0] - current[1]).distance;
    final scale = oldDistance < 1
        ? _scale
        : (_scale * distance / oldDistance).clamp(1.0, 5.0);
    final oldOffset = _boundedOffset(_offset, _scale, size);
    final offset = after - (before - oldOffset) * (scale / _scale);

    setState(() {
      _scale = scale;
      _offset = _boundedOffset(offset, scale, size);
    });
  }

  void _up(PointerUpEvent event) {
    final wasMultitouch = _multitouch;
    final origin = _tapOrigin;
    _remove(event.pointer);
    if (wasMultitouch ||
        origin == null ||
        (origin - event.localPosition).distance > kTouchSlop) {
      _lastTapTime = null;
      return;
    }

    // The child's tap recognizer runs after the raw up event.
    scheduleMicrotask(() {
      if (!mounted || _contentTap) return;
      final last = _lastTapTime;
      if (last != null &&
          event.timeStamp - last <= kDoubleTapTimeout &&
          (_lastTapPosition! - event.localPosition).distance <=
              kDoubleTapSlop) {
        _reset();
      } else {
        _lastTapTime = event.timeStamp;
        _lastTapPosition = event.localPosition;
      }
    });
  }

  void _remove(int pointer) {
    _pointers.remove(pointer);
    if (_pointers.isEmpty) {
      _multitouch = false;
      _tapOrigin = null;
    }
  }

  void _reset() {
    _lastTapTime = null;
    if (_scale == 1) return;
    setState(() {
      _scale = 1;
      _offset = Offset.zero;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final offset = _boundedOffset(_offset, _scale, size);
      return ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: (event) => _move(event, size),
              onPointerUp: _up,
              onPointerCancel: (event) {
                _remove(event.pointer);
                _lastTapTime = null;
              },
              child: Transform(
                transform: Matrix4.identity()
                  ..translateByDouble(offset.dx, offset.dy, 0, 1)
                  ..scaleByDouble(_scale, _scale, 1, 1),
                child: widget.child,
              ),
            ),
            if (_scale == 1 && widget.showDragHint)
              const Positioned(
                right: 12,
                bottom: 7,
                child: IgnorePointer(
                  child: Text(
                    '单指拖动 · 双指缩放',
                    style: TextStyle(fontSize: 8.5, color: ManimColors.muted),
                  ),
                ),
              ),
            if (_scale > 1)
              Positioned(
                right: 8,
                bottom: 8,
                child: Material(
                  color: ManimColors.bg.withValues(alpha: 0.92),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ManimTheme.radius),
                    side: const BorderSide(color: ManimColors.line),
                  ),
                  child: TextButton.icon(
                    onPressed: _reset,
                    icon: const Icon(Icons.center_focus_strong, size: 15),
                    label: Text('${_scale.toStringAsFixed(1)}× · 复位视图'),
                    style: TextButton.styleFrom(
                      foregroundColor: ManimColors.ink,
                      minimumSize: const Size(0, 36),
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
