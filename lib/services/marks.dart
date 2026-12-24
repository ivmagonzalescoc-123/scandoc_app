import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../models.dart';
import 'storage.dart';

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
      case MarkType.text || MarkType.signature:
        canvas
          ..save()
          ..translate(mark.x * page.width, mark.y * page.height)
          ..rotate(mark.turns * math.pi / 2);
        final size = placedSize(mark, page);
        canvas.translate(-size.width / 2, -size.height / 2);
        if (mark.type == MarkType.text) {
          _textPainter(mark, page)
            ..paint(canvas, Offset.zero)
            ..dispose();
        } else {
          drawSignature(canvas, mark.strokes, size.width, Color(mark.color));
        }
        canvas.restore();
    }
  }
}

/// Strokes of a signature [width] wide, from the top left.
void drawSignature(Canvas canvas, List<List<double>> strokes, double width, Color color) {
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width * 0.016
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  for (final stroke in strokes) {
    _drawStroke(canvas, stroke, width, width, paint);
  }
}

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
    text: mark.text,
    x: x,
    y: y,
    turns: (mark.turns + by) % 4,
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

/// Size of a text or signature on the page, before it is turned.
Size placedSize(Mark mark, Size page) {
  if (mark.type == MarkType.signature) {
    final width = mark.size * page.longestSide;
    return Size(width, width * signatureAspect(mark.strokes));
  }
  final painter = _textPainter(mark, page);
  final size = painter.size;
  painter.dispose();
  return size;
}

/// Moves a drawn signature to the top left and makes it 1 wide. Null if there
/// is hardly anything drawn.
List<List<double>>? trimSignature(List<List<Offset>> strokes) {
  final all = [for (final s in strokes) ...s];
  if (all.length < 2) return null;
  var area = Rect.fromPoints(all.first, all.first);
  for (final p in all) {
    area = area.expandToInclude(Rect.fromPoints(p, p));
  }
  if (area.longestSide < 20) return null;
  final width = math.max(area.width, area.height * 0.25);
  return [
    for (final s in strokes)
      [
        for (final p in s) ...[(p.dx - area.left) / width, (p.dy - area.top) / width],
      ],
  ];
}

/// Puts [marks] on a page image for good.
Future<Uint8List> burnMarks(Uint8List image, List<Mark> marks) async {
  final codec = await ui.instantiateImageCodec(image);
  final source = (await codec.getNextFrame()).image;
  final (width, height) = (source.width, source.height);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawImage(source, Offset.zero, Paint());
  paintMarks(canvas, Size(width.toDouble(), height.toDouble()), marks);
  final picture = recorder.endRecording();
  final result = await picture.toImage(width, height);
  final pixels = (await result.toByteData())!;
  picture.dispose();
  source.dispose();
  result.dispose();
  codec.dispose();
  return Storage.encodeJpeg(pixels, width, height);
}
