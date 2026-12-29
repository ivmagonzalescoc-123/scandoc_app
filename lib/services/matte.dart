import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import 'cut_out.dart';
import 'pixels.dart';

// Two small models look at a photo, on the phone itself: one finds the person with
// every hair, the other tells hair, skin and clothes apart. Where they come from
// and how they were made smaller is in design/models.

const _channel = MethodChannel('scandoc/model');

/// Lets a model from assets/models look at [input]. The app goes on meanwhile.
Future<Float32List> _look(String model, Float32List input, List<int> shape) async {
  try {
    return (await _channel.invokeMethod<Float32List>('run', {
      'model': 'assets/models/$model.onnx',
      'input': input,
      'shape': Int64List.fromList(shape),
    }))!;
  } on PlatformException catch (e) {
    throw MatteException(e.message ?? 'The photo could not be read.');
  } on MissingPluginException {
    throw const MatteException('This only works on Android.');
  }
}

class MatteException implements Exception {
  const MatteException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// How much of a person there is at each place of a photo, from 0 to 1.
typedef PersonMask = ({List<double> sure, int width, int height});

/// What the person model wants: the short side at 512 pixels, and both sides in
/// steps of 32. Very long photos get less, or a phone would run out of memory.
(int, int) personSize(int width, int height) {
  final scale = math.min(512 / math.min(width, height), 896 / math.max(width, height));
  int side(int pixels) => math.max(1, (pixels * scale / 32).round()) * 32;
  return (side(width), side(height));
}

/// Finds the person, and how see-through each place is, such as between hairs.
Future<PersonMask?> findPerson(ui.Image photo) async {
  final (width, height) = personSize(photo.width, photo.height);
  final small = await drawPicture(
    width,
    height,
    (canvas, size) => canvas.drawImageRect(photo, wholeOf(photo), ui.Offset.zero & size, smoothly),
  );
  final pixels = (await small.toByteData())!.buffer.asUint8List();
  small.dispose();
  final count = width * height, input = Float32List(count * 3);
  for (var i = 0; i < count; i++) {
    for (var c = 0; c < 3; c++) {
      input[c * count + i] = pixels[i * 4 + c] / 127.5 - 1;
    }
  }
  return (sure: await _look('person', input, [1, 3, height, width]), width: width, height: height);
}

const _partsSide = 256;

/// Tells what is hair, skin and clothes around the [head].
Future<PartsMask> findParts(ui.Image photo, HeadPlace head) async {
  // The model knows best where the shoulders are seen too.
  final size = head.size * 2.5, left = head.chinX - size / 2, top = head.chinY - head.size * 1.35;
  final scale = _partsSide / size;
  final small = await drawPicture(_partsSide, _partsSide, (canvas, area) {
    // Outside of the photo, its edge goes on.
    final shader = ui.ImageShader(
      photo,
      ui.TileMode.clamp,
      ui.TileMode.clamp,
      Float64List.fromList([scale, 0, 0, 0, 0, scale, 0, 0, 0, 0, 1, 0, -left * scale, -top * scale, 0, 1]),
      filterQuality: ui.FilterQuality.medium,
    );
    canvas.drawRect(ui.Offset.zero & area, ui.Paint()..shader = shader);
  });
  final pixels = (await small.toByteData())!.buffer.asUint8List();
  small.dispose();
  const count = _partsSide * _partsSide;
  final input = Float32List(count * 3);
  for (var i = 0; i < count; i++) {
    for (var c = 0; c < 3; c++) {
      input[i * 3 + c] = pixels[i * 4 + c] / 255;
    }
  }
  final sure = asShares(await _look('parts', input, [1, _partsSide, _partsSide, 3]), Part.values.length);
  return (sure: sure, side: _partsSide, left: left, top: top, size: size);
}

/// Turns the points a model gives to [kinds] of things at each place into shares
/// that are 1 together. In a new list, because what comes from the phone can't be
/// changed: Flutter only lets it be read.
Float32List asShares(Float32List points, int kinds) {
  final shares = Float32List(points.length);
  for (var i = 0; i < points.length; i += kinds) {
    var most = points[i];
    for (var c = 1; c < kinds; c++) {
      most = math.max(most, points[i + c]);
    }
    var all = 0.0;
    for (var c = 0; c < kinds; c++) {
      all += shares[i + c] = math.exp(points[i + c] - most);
    }
    for (var c = 0; c < kinds; c++) {
      shares[i + c] /= all;
    }
  }
  return shares;
}
