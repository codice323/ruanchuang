import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/manim_theme.dart';
import '../lab_ui/widgets/studio_navigation.dart';

const _fullImage = Rect.fromLTWH(0, 0, 1, 1);

class ProblemCrop {
  final Rect selection;
  final int quarterTurns;

  const ProblemCrop({this.selection = _fullImage, this.quarterTurns = 0});

  ProblemCrop rotate() => ProblemCrop(
    selection: Rect.fromLTRB(
      1 - selection.bottom,
      selection.left,
      1 - selection.top,
      selection.right,
    ),
    quarterTurns: (quarterTurns + 1) % 4,
  );

  Size orientedSize(ui.Image image) => quarterTurns.isOdd
      ? Size(image.height.toDouble(), image.width.toDouble())
      : Size(image.width.toDouble(), image.height.toDouble());

  Future<Uint8List> encodePng(ui.Image image) async {
    final size = orientedSize(image);
    final rect = Rect.fromLTRB(
      (selection.left * size.width).floorToDouble(),
      (selection.top * size.height).floorToDouble(),
      (selection.right * size.width).ceilToDouble(),
      (selection.bottom * size.height).ceilToDouble(),
    ).intersect(Offset.zero & size);
    final scale = math.min(1.0, 1600 / math.max(rect.width, rect.height));
    final width = math.max(1, (rect.width * scale).round());
    final height = math.max(1, (rect.height * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(width / rect.width, height / rect.height)
      ..translate(-rect.left, -rect.top);
    switch (quarterTurns) {
      case 1:
        canvas.translate(image.height.toDouble(), 0);
      case 2:
        canvas.translate(image.width.toDouble(), image.height.toDouble());
      case 3:
        canvas.translate(0, image.width.toDouble());
    }
    canvas
      ..rotate(quarterTurns * math.pi / 2)
      ..drawImage(
        image,
        Offset.zero,
        Paint()..filterQuality = FilterQuality.medium,
      );

    final picture = recorder.endRecording();
    try {
      final result = await picture.toImage(width, height);
      try {
        final data = await result.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('Unable to encode cropped image');
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        result.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
}

class CroppedProblemImage {
  final Uint8List bytes;
  final ProblemCrop crop;

  const CroppedProblemImage(this.bytes, this.crop);
}

class ProblemCropPage extends StatefulWidget {
  final Uint8List original;
  final ProblemCrop initialCrop;
  final Future<Uint8List?> Function(ImageSource source) pickImage;

  const ProblemCropPage({
    super.key,
    required this.original,
    required this.initialCrop,
    required this.pickImage,
  });

  @override
  State<ProblemCropPage> createState() => _ProblemCropPageState();
}

class ProblemCropResult {
  final Uint8List original;
  final CroppedProblemImage cropped;

  const ProblemCropResult(this.original, this.cropped);
}

class _ProblemCropPageState extends State<ProblemCropPage> {
  late Uint8List _original = widget.original;
  late ProblemCrop _crop = widget.initialCrop;
  ui.Image? _image;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load(_original));
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _load(Uint8List bytes, {bool replace = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (width, height) {
          final largest = math.max(width, height);
          if (largest <= 2560) return const ui.TargetImageSize();
          return width >= height
              ? const ui.TargetImageSize(width: 2560)
              : const ui.TargetImageSize(height: 2560);
        },
      );
      try {
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        final previous = _image;
        setState(() {
          _image = frame.image;
          if (replace) {
            _original = bytes;
            _crop = const ProblemCrop();
            _resetView();
          }
        });
        previous?.dispose();
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开这张图片，请重新拍摄或选择');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _replace(ImageSource source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await widget.pickImage(source);
      if (mounted && bytes != null) await _load(bytes, replace: true);
    } catch (_) {
      if (mounted) setState(() => _error = '打开相机或相册失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final image = _image;
    if (_busy || image == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await _crop.encodePng(image);
      if (mounted) {
        Navigator.of(
          context,
        ).pop(ProblemCropResult(_original, CroppedProblemImage(bytes, _crop)));
      }
    } catch (_) {
      if (mounted) setState(() => _error = '裁剪失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  double _zoom = 1;
  Offset _pan = Offset.zero;
  Offset _lastFocal = Offset.zero;
  double _gestureScale = 1;
  bool _pinching = false;
  int? _handle;
  bool _movingSelection = false;

  void _resetView() {
    _zoom = 1;
    _pan = Offset.zero;
  }

  Offset _boundPan(Offset pan, Size stage, Size image, double zoom) {
    final dx = math.max(0.0, (image.width * zoom - stage.width) / 2);
    final dy = math.max(0.0, (image.height * zoom - stage.height) / 2);
    return Offset(pan.dx.clamp(-dx, dx), pan.dy.clamp(-dy, dy));
  }

  Rect _placedImage(Size stage, Size fitted) => Rect.fromCenter(
    center: stage.center(Offset.zero) + _boundPan(_pan, stage, fitted, _zoom),
    width: fitted.width * _zoom,
    height: fitted.height * _zoom,
  );

  Rect _screenSelection(Rect image) => Rect.fromLTRB(
    image.left + _crop.selection.left * image.width,
    image.top + _crop.selection.top * image.height,
    image.left + _crop.selection.right * image.width,
    image.top + _crop.selection.bottom * image.height,
  );

  List<Offset> _corners(Rect rect) => [
    rect.topLeft,
    rect.topRight,
    rect.bottomLeft,
    rect.bottomRight,
  ];

  void _begin(ScaleStartDetails details, Rect selection) {
    _lastFocal = details.localFocalPoint;
    _gestureScale = 1;
    _pinching = details.pointerCount >= 2;
    final corners = _corners(selection);
    _handle = null;
    var nearest = 25.0;
    for (var index = 0; index < corners.length; index++) {
      final distance = (corners[index] - _lastFocal).distance;
      if (distance < nearest) {
        _handle = index;
        nearest = distance;
      }
    }
    _movingSelection = _handle == null && selection.contains(_lastFocal);
  }

  void _update(ScaleUpdateDetails details, Size stage, Size fitted) {
    final focal = details.localFocalPoint;
    final delta = focal - _lastFocal;
    if (details.pointerCount >= 2) {
      if (!_pinching) {
        _pinching = true;
        _gestureScale = details.scale;
        _lastFocal = focal;
        return;
      }
      final zoom = (_zoom * (details.scale / _gestureScale)).clamp(1.0, 5.0);
      final imageCenter = _placedImage(stage, fitted).center;
      final center = focal - (_lastFocal - imageCenter) * (zoom / _zoom);
      setState(() {
        _zoom = zoom;
        _pan = _boundPan(
          center - stage.center(Offset.zero),
          stage,
          fitted,
          zoom,
        );
      });
      _gestureScale = details.scale;
    } else if (!_pinching) {
      final image = _placedImage(stage, fitted);
      final movement = Offset(delta.dx / image.width, delta.dy / image.height);
      setState(() {
        if (_handle case final handle?) {
          _resizeSelection(handle, movement, image.size);
        } else if (_movingSelection) {
          final rect = _crop.selection;
          _setSelection(
            rect.shift(
              Offset(
                movement.dx.clamp(-rect.left, 1 - rect.right),
                movement.dy.clamp(-rect.top, 1 - rect.bottom),
              ),
            ),
          );
        } else {
          _pan = _boundPan(_pan + delta, stage, fitted, _zoom);
        }
      });
    }
    _lastFocal = focal;
  }

  void _setSelection(Rect rect) {
    _crop = ProblemCrop(selection: rect, quarterTurns: _crop.quarterTurns);
  }

  void _resizeSelection(int corner, Offset delta, Size image) {
    final rect = _crop.selection;
    final minWidth = math.min(rect.width, math.min(0.25, 24 / image.width));
    final minHeight = math.min(rect.height, math.min(0.25, 24 / image.height));
    _setSelection(
      Rect.fromLTRB(
        corner.isEven
            ? (rect.left + delta.dx).clamp(0, rect.right - minWidth)
            : rect.left,
        corner < 2
            ? (rect.top + delta.dy).clamp(0, rect.bottom - minHeight)
            : rect.top,
        corner.isOdd
            ? (rect.right + delta.dx).clamp(rect.left + minWidth, 1)
            : rect.right,
        corner >= 2
            ? (rect.bottom + delta.dy).clamp(rect.top + minHeight, 1)
            : rect.bottom,
      ),
    );
  }

  Widget _editor(ui.Image image) => LayoutBuilder(
    builder: (context, constraints) {
      final stage = constraints.biggest;
      // The margin keeps full-image crop handles accessible on small screens.
      final available = Size(
        math.max(1, stage.width - 32),
        math.max(1, stage.height - 32),
      );
      final fitted = applyBoxFit(
        BoxFit.contain,
        _crop.orientedSize(image),
        available,
      ).destination;
      final picture = _placedImage(stage, fitted);
      final selection = _screenSelection(picture);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onScaleStart: (details) => _begin(details, selection),
        onScaleUpdate: (details) => _update(details, stage, fitted),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              rect: picture,
              child: RotatedBox(
                quarterTurns: _crop.quarterTurns,
                child: RawImage(image: image, fit: BoxFit.fill),
              ),
            ),
            IgnorePointer(child: CustomPaint(painter: _CropOverlay(selection))),
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      backgroundColor: ManimColors.bg,
      appBar: StudioAppBar(subtitle: '裁剪题目图片'),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _image == null
                  ? Center(
                      child: _busy
                          ? const CircularProgressIndicator()
                          : const SizedBox.shrink(),
                    )
                  : _editor(_image!),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  error,
                  style: const TextStyle(color: ManimColors.coral),
                ),
              ),
            if (_image != null)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  '拖动四角裁剪 · 双指缩放和平移',
                  style: TextStyle(fontSize: 12, color: ManimColors.muted),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Wrap(
                spacing: 4,
                alignment: WrapAlignment.center,
                children: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _replace(ImageSource.camera),
                    child: const Text('重新拍摄'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _replace(ImageSource.gallery),
                    child: const Text('重新选择'),
                  ),
                  IconButton(
                    tooltip: '顺时针旋转',
                    onPressed: _busy || _image == null
                        ? null
                        : () => setState(() {
                            _crop = _crop.rotate();
                            _resetView();
                          }),
                    icon: const Icon(Icons.rotate_right),
                  ),
                  IconButton(
                    tooltip: '重置裁剪与视图',
                    onPressed: _busy || _image == null
                        ? null
                        : () => setState(() {
                            _crop = const ProblemCrop();
                            _resetView();
                          }),
                    icon: const Icon(Icons.restart_alt),
                  ),
                  FilledButton(
                    onPressed: _busy || _image == null ? null : _save,
                    child: Text(_busy ? '处理中…' : '使用裁剪图'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CropOverlay extends CustomPainter {
  final Rect selection;

  const _CropOverlay(this.selection);

  @override
  void paint(Canvas canvas, Size size) {
    final stage = Offset.zero & size;
    final visibleSelection = selection.intersect(stage);
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(stage);
    if (!visibleSelection.isEmpty) shade.addRect(visibleSelection);
    canvas.drawPath(shade, Paint()..color = const Color(0x99000000));
    canvas.drawRect(
      selection,
      Paint()
        ..color = ManimColors.teal
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke,
    );
    final handle = Paint()..color = ManimColors.teal;
    for (final point in [
      selection.topLeft,
      selection.topRight,
      selection.bottomLeft,
      selection.bottomRight,
    ]) {
      canvas.drawCircle(point, 5, handle);
    }
  }

  @override
  bool shouldRepaint(_CropOverlay oldDelegate) =>
      selection != oldDelegate.selection;
}
