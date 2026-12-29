import 'dart:async';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'cut_out.dart' show solidColors;
import 'pixels.dart';

/// What a brush does to a cut-out photo.
enum CutTool {
  erase('Erase'),
  restore('Restore'),
  smooth('Smooth');

  const CutTool(this.label);

  final String label;
}

/// One line that was brushed, measured in pixels of the photo.
class CutStroke {
  CutStroke(this.tool, {required this.width, required this.soft, required this.strength});

  final CutTool tool;

  /// How wide the line is, how soft its sides are and how much it does, both from
  /// 0 to 1.
  final double width, soft, strength;

  final _path = Path();
  Offset? _first, _last;

  void add(Offset at) {
    if (_last case final last?) {
      // Through the middle between two places, which makes the line round.
      final middle = (last + at) / 2;
      _path.quadraticBezierTo(last.dx, last.dy, middle.dx, middle.dy);
    } else {
      _first = at;
      _path
        ..moveTo(at.dx, at.dy)
        ..lineTo(at.dx + 0.01, at.dy);
    }
    _last = at;
  }

  bool get isEmpty => _first == null;

  double get _blur => width * soft * 0.2;

  Rect get _bounds {
    final area = _path.getBounds();
    return (_last == null ? area : area.expandToInclude(_last! & Size.zero)).inflate(width / 2 + _blur * 3 + 2);
  }

  Paint _brush([BlendMode mode = BlendMode.srcOver]) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    // A soft line reaches further, so it starts thinner.
    ..strokeWidth = width * (1 - soft * 0.45)
    ..maskFilter = _blur < 0.3 ? null : MaskFilter.blur(BlurStyle.normal, _blur)
    ..color = Color.fromRGBO(255, 255, 255, strength)
    ..blendMode = mode;
}

/// A part of the mask as it was before a change.
typedef _Patch = ({Rect area, ui.Image image});

/// A cut-out photo that is corrected by hand. It consists of a mask, which the
/// brushes change, and the colors below it, which stay.
class HandCut extends ChangeNotifier {
  HandCut._(this._automatic, this.colors, this._mask);

  /// [now] is what is corrected, and [automatic] how ScanDoc itself cut it out of
  /// the [photo]. They are the same at first, and stay with who gave them.
  static Future<HandCut> open(ui.Image photo, ui.Image automatic, ui.Image now) async {
    final layer = (await automatic.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    final behind = (await photo.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    final colors = await pictureOf(await _colors(layer, behind), photo.width, photo.height);
    return HandCut._(automatic, colors, await _maskOf(now));
  }

  // On its own, so that nothing else is copied to the isolate.
  static Future<Uint8List> _colors(ByteData layer, ByteData photo) =>
      Isolate.run(() => solidColors(layer.buffer.asUint8List(), photo.buffer.asUint8List()));

  static Future<ui.Image> _maskOf(ui.Image layer) => drawPicture(
        layer.width,
        layer.height,
        (canvas, _) => canvas.drawImage(
          layer,
          Offset.zero,
          Paint()..colorFilter = const ColorFilter.mode(Color(0xFFFFFFFF), BlendMode.srcIn),
        ),
      );

  /// So many pixels of older changes are kept, which is about 50 MB.
  static const _mostKept = 12000000;

  final ui.Image _automatic;

  /// The colors of the person, and of the photo where nobody is.
  final ui.Image colors;

  ui.Image _mask;

  /// The mask with even edges, for [CutTool.smooth]. Made when that is used.
  ui.Image? _even;
  bool _evens = false;

  /// Lines that are on the screen, but not in the mask yet.
  final List<CutStroke> _waiting = [];
  final List<_Patch> _undo = [], _redo = [];
  Future<void> _last = Future.value();
  bool _closed = false, _changed = false;

  Rect get area => wholeOf(colors);

  bool get canUndo => _undo.isNotEmpty || _waiting.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty && _waiting.isEmpty;

  /// Whether anything is different from before it was opened.
  bool get isChanged => _changed;

  /// One thing after the other, however fast someone brushes.
  Future<void> _after(Future<void> Function() work) {
    final next = _last.then((_) async {
      if (!_closed) await work();
    });
    _last = next.catchError((_) {});
    return next;
  }

  void _use(ui.Image mask) {
    if (_closed) return mask.dispose();
    _mask.dispose();
    _mask = mask;
    _changed = true;
  }

  /// Gets the even edges ready while [CutTool.smooth] is chosen.
  Future<void> evens(bool on) {
    _evens = on;
    return _after(_makeEven);
  }

  Future<void> _makeEven() async {
    final old = _even;
    _even = null;
    old?.dispose();
    if (!_evens) return;
    final reach = area.longestSide / 320;
    final even = await drawPicture(_mask.width, _mask.height, (canvas, _) {
      // First blurred, and then as sharp again as before.
      canvas
        ..saveLayer(
          area,
          Paint()
            ..colorFilter = const ColorFilter.matrix([
              0, 0, 0, 0, 255, //
              0, 0, 0, 0, 255,
              0, 0, 0, 0, 255,
              0, 0, 0, 2.2, -153,
            ]),
        )
        ..drawImage(
          _mask,
          Offset.zero,
          Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: reach, sigmaY: reach, tileMode: TileMode.clamp),
        )
        ..restore();
    });
    if (_closed) return even.dispose();
    _even = even;
    notifyListeners();
  }

  void _apply(Canvas canvas, CutStroke stroke) {
    switch (stroke.tool) {
      case CutTool.erase:
        canvas.drawPath(stroke._path, stroke._brush(BlendMode.dstOut));
      case CutTool.restore:
        canvas.drawPath(stroke._path, stroke._brush());
      case CutTool.smooth:
        final even = _even;
        if (even == null) return;
        // Takes the old edge away, and puts as much of the even one there.
        canvas
          ..drawPath(stroke._path, stroke._brush(BlendMode.dstOut))
          ..saveLayer(area, Paint()..blendMode = BlendMode.plus)
          ..drawPath(stroke._path, stroke._brush())
          ..drawImage(even, Offset.zero, Paint()..blendMode = BlendMode.srcIn)
          ..restore();
    }
  }

  /// Draws the person as they are cut out now, together with the line that is being
  /// brushed.
  void paint(Canvas canvas, {CutStroke? live}) {
    canvas
      ..save()
      ..clipRect(area)
      ..saveLayer(area, Paint())
      ..drawImage(_mask, Offset.zero, smoothly);
    for (final stroke in [..._waiting, ?live]) {
      if (!stroke.isEmpty) _apply(canvas, stroke);
    }
    canvas
      ..drawImage(colors, Offset.zero, Paint()
        ..filterQuality = FilterQuality.medium
        ..blendMode = BlendMode.srcIn)
      ..restore()
      ..restore();
  }

  /// Keeps a finished line.
  Future<void> add(CutStroke stroke) {
    final bounds = stroke.isEmpty ? Rect.zero : stroke._bounds.intersect(area);
    if (bounds.width <= 0 || bounds.height <= 0) return Future.value();
    _waiting.add(stroke);
    notifyListeners();
    return _after(() async {
      try {
        await _change(
          Rect.fromLTRB(bounds.left.floorToDouble(), bounds.top.floorToDouble(), bounds.right.ceilToDouble(),
              bounds.bottom.ceilToDouble()),
          (canvas) => _apply(canvas, stroke),
        );
      } finally {
        _waiting.remove(stroke);
        if (!_closed) notifyListeners();
      }
      await _makeEven();
    });
  }

  /// Draws on the mask, inside [part], and remembers how that was.
  Future<void> _change(Rect part, void Function(Canvas canvas) draw) async {
    final before = await _copy(part);
    if (_closed) return before.dispose();
    _use(await drawPicture(_mask.width, _mask.height, (canvas, _) {
      canvas.drawImage(_mask, Offset.zero, Paint());
      draw(canvas);
    }));
    if (_closed) return before.dispose();
    _undo.add((area: part, image: before));
    _forget(_redo);
    var kept = 0;
    for (var i = _undo.length - 1; i >= 0; i--) {
      kept += _undo[i].image.width * _undo[i].image.height;
      if (kept > _mostKept && i < _undo.length - 1) {
        for (final patch in _undo.take(i + 1)) {
          patch.image.dispose();
        }
        _undo.removeRange(0, i + 1);
        break;
      }
    }
  }

  Future<ui.Image> _copy(Rect part) => drawPicture(
        part.width.round(),
        part.height.round(),
        (canvas, _) => canvas.drawImage(_mask, -part.topLeft, Paint()),
      );

  static void _forget(List<_Patch> patches) {
    for (final patch in patches) {
      patch.image.dispose();
    }
    patches.clear();
  }

  Future<void> undo() => _swap(_undo, _redo);

  Future<void> redo() => _swap(_redo, _undo);

  Future<void> _swap(List<_Patch> from, List<_Patch> to) => _after(() async {
        if (from.isEmpty) return;
        final patch = from.last, now = await _copy(patch.area);
        if (_closed) return now.dispose();
        _use(await drawPicture(_mask.width, _mask.height, (canvas, _) {
          canvas
            ..drawImage(_mask, Offset.zero, Paint())
            ..clipRect(patch.area, doAntiAlias: false)
            ..drawImage(patch.image, patch.area.topLeft, Paint()..blendMode = BlendMode.src);
        }));
        if (_closed) return now.dispose();
        from.removeLast();
        patch.image.dispose();
        to.add((area: patch.area, image: now));
        notifyListeners();
        await _makeEven();
      });

  /// Back to how ScanDoc cut it out. This can be undone too.
  Future<void> startAgain() => _after(() async {
        final mask = await _maskOf(_automatic);
        await _change(area, (canvas) => canvas.drawImage(mask, Offset.zero, Paint()..blendMode = BlendMode.src));
        mask.dispose();
        if (_closed) return;
        notifyListeners();
        await _makeEven();
      });

  /// The corrected picture, as large as the photo.
  Future<ui.Image> finish() async {
    await _last;
    return drawPicture(colors.width, colors.height, (canvas, _) => paint(canvas));
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    colors.dispose();
    _mask.dispose();
    _even?.dispose();
    _forget(_undo);
    _forget(_redo);
    super.dispose();
  }
}
