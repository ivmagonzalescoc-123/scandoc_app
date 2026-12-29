import 'dart:typed_data';
import 'dart:ui' as ui;

/// Draws a picture that is larger or smaller without jagged edges.
final smoothly = ui.Paint()..filterQuality = ui.FilterQuality.medium;

ui.Rect wholeOf(ui.Image image) => ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());

/// Gray and white squares, which stand for nothing being there.
void paintCheckered(ui.Canvas canvas, ui.Rect area, {double side = 12}) {
  canvas.drawRect(area, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  final path = ui.Path();
  for (var y = 0; y * side < area.height; y++) {
    for (var x = y % 2; x * side < area.width; x += 2) {
      path.addRect(ui.Rect.fromLTWH(area.left + x * side, area.top + y * side, side, side).intersect(area));
    }
  }
  canvas.drawPath(path, ui.Paint()..color = const ui.Color(0xFFD3DAE3));
}

/// A picture of [width] by [height] pixels with what [draw] puts on it.
Future<ui.Image> drawPicture(int width, int height, void Function(ui.Canvas canvas, ui.Size size) draw) async {
  final recorder = ui.PictureRecorder();
  draw(ui.Canvas(recorder), ui.Size(width.toDouble(), height.toDouble()));
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// A picture from its pixels, whose colors are already as dark as they are
/// see-through.
Future<ui.Image> pictureOf(Uint8List rgba, int width, int height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final description =
      ui.ImageDescriptor.raw(buffer, width: width, height: height, pixelFormat: ui.PixelFormat.rgba8888);
  final codec = await description.instantiateCodec();
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  description.dispose();
  buffer.dispose();
  return image;
}
