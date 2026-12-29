import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../models.dart';
import 'image_ops.dart';
import 'ink.dart';
import 'storage.dart';

/// The pictures of marks, once they are open. A mark keeps the same picture when
/// it is moved.
final _pictures = Expando<ui.Image>();

/// Opens the pictures of [marks]. They can only be drawn after this.
Future<void> openPictures(Iterable<Mark> marks) async {
  for (final mark in marks) {
    final picture = mark.picture;
    if (picture != null) _pictures[picture] ??= await openImage(picture);
  }
}

ui.Image? _pictureOf(Mark mark) => mark.picture == null ? null : _pictures[mark.picture!];

/// Draws marks over a page of this size. Used on the screen and for the saved
/// page, so both look the same.
void paintMarks(Canvas canvas, Size page, List<Mark> marks) {
  for (final mark in marks) {
    switch (mark.type) {
      case MarkType.pen || MarkType.highlight:
        final paint = Paint()
          ..color = Color(mark.color)
          ..style = PaintingStyle.stroke
          ..strokeWidth = mark.size * page.longestSide
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        // Like a real marker, it colours the paper and leaves the print dark.
        if (mark.type == MarkType.highlight) paint.blendMode = BlendMode.multiply;
        for (final stroke in mark.strokes) {
          _drawStroke(canvas, stroke, page.width, page.height, paint);
        }
      case MarkType.text || MarkType.signature || MarkType.picture:
        canvas
          ..save()
          ..translate(mark.x * page.width, mark.y * page.height)
          ..rotate(mark.angle);
        final size = placedSize(mark, page);
        canvas.translate(-size.width / 2, -size.height / 2);
        if (mark.type == MarkType.text) {
          _textPainter(mark, page)
            ..paint(canvas, Offset.zero)
            ..dispose();
        } else if (mark.type == MarkType.picture) {
          if (_pictureOf(mark) case final picture?) {
            canvas.drawImageRect(
              picture,
              Rect.fromLTWH(0, 0, picture.width.toDouble(), picture.height.toDouble()),
              Offset.zero & size,
              Paint()..filterQuality = FilterQuality.medium,
            );
          }
        } else {
          drawSignature(canvas, Signature(strokes: mark.strokes, color: mark.color, ink: mark.ink), size.width);
        }
        canvas.restore();
    }
  }
}

/// A signature [width] wide, from the top left.
void drawSignature(Canvas canvas, Signature signature, double width) => canvas.drawPath(
      inkPath(signature.strokes, signature.ink, width),
      Paint()..color = Color(signature.color),
    );

void _drawStroke(Canvas canvas, List<double> stroke, double sx, double sy, Paint paint) {
  final points = [for (var i = 0; i + 1 < stroke.length; i += 2) Offset(stroke[i] * sx, stroke[i + 1] * sy)];
  if (points.isEmpty) return;
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  // Curves through the middle of each step hide the corners of a fast stroke.
  for (var i = 1; i < points.length - 1; i++) {
    final middle = (points[i] + points[i + 1]) / 2;
    path.quadraticBezierTo(points[i].dx, points[i].dy, middle.dx, middle.dy);
  }
  // A line to the same place still draws a dot.
  path.lineTo(points.last.dx + (points.length == 1 ? 0.01 : 0), points.last.dy);
  canvas.drawPath(path, paint);
}

TextPainter _textPainter(Mark mark, Size page) => TextPainter(
      text: TextSpan(
        text: mark.text,
        style: TextStyle(
          fontFamily: 'Figtree',
          fontSize: mark.size * page.longestSide,
          fontWeight: FontWeight.w500,
          height: 1.25,
          color: Color(mark.color),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

/// The mark for a page that is turned [by] quarter turns less, so that it is
/// seen at the same place and just as upright.
Mark turnMark(Mark mark, int by) {
  List<double> turn(double x, double y) {
    for (var i = 0; i < by % 4; i++) {
      (x, y) = (1 - y, x);
    }
    return [x, y];
  }

  final [x, y] = turn(mark.x, mark.y);
  return Mark(
    type: mark.type,
    color: mark.color,
    size: mark.size,
    strokes: mark.isPlaced
        ? mark.strokes
        : [
            for (final s in mark.strokes)
              [for (var i = 0; i + 1 < s.length; i += 2) ...turn(s[i], s[i + 1])],
          ],
    ink: mark.ink,
    text: mark.text,
    picture: mark.picture,
    x: x,
    y: y,
    turns: (mark.turns + by) % 4,
    tilt: mark.tilt,
  );
}

/// Height of a signature compared to its width.
double signatureAspect(List<List<double>> strokes) {
  var bottom = 0.05;
  for (final stroke in strokes) {
    for (var i = 1; i < stroke.length; i += 2) {
      bottom = math.max(bottom, stroke[i]);
    }
  }
  return bottom;
}

/// Size of a text, signature or picture on the page, before it is turned.
Size placedSize(Mark mark, Size page) {
  if (mark.type == MarkType.picture) {
    final width = mark.size * page.longestSide, picture = _pictureOf(mark);
    return Size(width, picture == null ? width : width * picture.height / picture.width);
  }
  if (mark.type == MarkType.signature) {
    final width = mark.size * page.longestSide;
    return Size(width, width * signatureAspect(mark.strokes));
  }
  final painter = _textPainter(mark, page);
  final size = painter.size;
  painter.dispose();
  return size;
}

/// Moves a drawn signature to the top left and makes it 1 wide, with its pen.
/// The points are measured in heights of the signing area. Null if there is
/// hardly anything drawn.
Signature? trimSignature(Signature drawn) {
  double? left, top, right, bottom;
  for (final s in drawn.strokes) {
    for (var i = 0; i + 1 < s.length; i += 2) {
      left = math.min(left ?? s[i], s[i]);
      right = math.max(right ?? s[i], s[i]);
      top = math.min(top ?? s[i + 1], s[i + 1]);
      bottom = math.max(bottom ?? s[i + 1], s[i + 1]);
    }
  }
  if (left == null || math.max(right! - left, bottom! - top!) < 0.08) return null;
  final width = math.max(right - left, (bottom - top) * 0.25);
  return Signature(
    strokes: [
      for (final s in drawn.strokes)
        [
          for (var i = 0; i + 1 < s.length; i += 2) ...[(s[i] - left) / width, (s[i + 1] - top) / width],
        ],
    ],
    color: drawn.color,
    ink: SignatureInk(line: drawn.ink.line, thickness: drawn.ink.thickness / width, forces: drawn.ink.forces),
  );
}

/// Puts [marks] on a page image for good.
Future<Rendered> burnMarks(Uint8List image, List<Mark> marks) async {
  await openPictures(marks);
  final source = await openImage(image);
  final (width, height) = (source.width, source.height);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(const Color(0xFFFFFFFF), BlendMode.src)
    ..drawImage(source, Offset.zero, Paint());
  paintMarks(canvas, Size(width.toDouble(), height.toDouble()), marks);
  final picture = recorder.endRecording();
  final result = await picture.toImage(width, height);
  final pixels = (await result.toByteData())!;
  picture.dispose();
  source.dispose();
  result.dispose();
  return (bytes: await Storage.encodeJpeg(pixels, width, height), width: width, height: height);
}

/// A signature in the middle of a card.
class SignaturePreview extends CustomPainter {
  const SignaturePreview(this.signature);

  final Signature signature;

  @override
  void paint(Canvas canvas, Size size) {
    final aspect = signatureAspect(signature.strokes);
    final width = math.min(size.width - 32, (size.height - 20) / aspect);
    canvas.translate((size.width - width) / 2, (size.height - width * aspect) / 2);
    drawSignature(canvas, signature, width);
  }

  @override
  bool shouldRepaint(SignaturePreview old) => old.signature != signature;
}
