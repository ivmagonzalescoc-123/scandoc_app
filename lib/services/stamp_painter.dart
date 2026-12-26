import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../models.dart';
import 'layout.dart';
import 'stamps.dart';
import 'storage.dart';

TextPainter _painter(StampFont font, String text, double size, Color color) => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: font.family,
          fontSize: size,
          color: color,
          // The PDF puts the letters side by side without these.
          fontFeatures: const [FontFeature.disable('kern'), FontFeature.disable('liga'), FontFeature.disable('calt')],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

double _measure(StampFont font, String text) {
  final painter = _painter(font, text, 100, const Color(0xFF000000));
  final width = painter.width / 100;
  painter.dispose();
  return width;
}

/// Draws the watermark and number of one page on paper of [size] points.
void paintStamps(Canvas canvas, Size size, Stamps stamps, {required int page, required int pages}) {
  if (stamps.isNone) return;
  canvas
    ..save()
    ..clipRect(Offset.zero & size);
  final placed = placeStamps(
    stamps,
    page: page,
    pages: pages,
    width: size.width,
    height: size.height,
    measure: _measure,
  );
  for (final stamp in placed) {
    final color = Color(stamp.look.color).withValues(alpha: stamp.look.opacity / 100);
    final text = _painter(stamp.look.font, stamp.text, stamp.size, color);
    final top = stamp.size * stampBaseline - text.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    canvas
      ..save()
      ..translate(stamp.x, stamp.y)
      ..rotate(stamp.angle);
    text
      ..paint(canvas, Offset(-text.width / 2, top))
      ..dispose();
    canvas.restore();
  }
  canvas.restore();
}

/// The page upright as a JPEG picture, with its watermark and number. A picture
/// has no paper around it, so they are placed on the scan itself.
Future<Uint8List> stampedPicture(ScanDocument doc, ScanPage page, Uint8List image) async {
  final codec = await ui.instantiateImageCodec(image);
  final source = (await codec.getNextFrame()).image;
  final sideways = page.rotation == 90 || page.rotation == 270;
  final width = sideways ? source.height : source.width, height = sideways ? source.width : source.height;
  final layout = layoutPage(page, doc.pageSize, doc.orientation);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(const Color(0xFFFFFFFF), BlendMode.src)
    ..save()
    ..translate(width / 2, height / 2)
    ..rotate(page.rotation * math.pi / 180)
    ..drawImage(source, Offset(-source.width / 2, -source.height / 2), Paint())
    ..restore()
    ..scale(width / layout.width, height / layout.height);
  final at = doc.pages.indexWhere((p) => p.id == page.id);
  paintStamps(canvas, Size(layout.width, layout.height), doc.stamps, page: at, pages: doc.pages.length);
  final picture = recorder.endRecording();
  final result = await picture.toImage(width, height);
  final pixels = (await result.toByteData())!;
  picture.dispose();
  source.dispose();
  result.dispose();
  codec.dispose();
  return Storage.encodeJpeg(pixels, width, height);
}
