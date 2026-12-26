import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// What is different between a scan and the page it became. [picture] is the page
/// in pale gray, with the differences in color. [share] is the part of the page
/// that changed, from 0 to 1.
typedef PageChanges = ({Uint8List picture, double share});

/// Blue and orange, which people who can't tell red from green see as well.
const addedColor = 0xFF1D4ED8, removedColor = 0xFFEA580C;

/// Smaller differences come from saving a page as a JPEG, not from a change.
const _least = 36;

/// Compares two pictures of the same place. Slow; run it on an isolate.
PageChanges findChanges(Uint8List before, Uint8List after, {int maxSide = 1400}) {
  final a = img.decodeImage(before), b = img.decodeImage(after);
  if (a == null || b == null) throw const FormatException('This page image could not be read.');
  final scale = math.min(1.0, maxSide / math.max(b.width, b.height));
  final width = math.max(1, (b.width * scale).round()), height = math.max(1, (b.height * scale).round());
  Uint8List pixels(img.Image image) {
    final plain = image.convert(format: img.Format.uint8, numChannels: 3);
    final small = plain.width == width && plain.height == height
        ? plain
        : img.copyResize(plain, width: width, height: height, interpolation: img.Interpolation.average);
    return small.getBytes(order: img.ChannelOrder.rgb);
  }

  final old = pixels(a), now = pixels(b);
  final out = Uint8List(now.length);
  var changed = 0;
  for (var i = 0; i < now.length; i += 3) {
    // The color that changed most: a yellow marker hardly makes paper darker.
    var most = 0, sum = 0;
    for (var c = 0; c < 3; c++) {
      final by = now[i + c] - old[i + c];
      sum += by;
      if (by.abs() > most) most = by.abs();
    }
    final gray = (now[i] * 299 + now[i + 1] * 587 + now[i + 2] * 114) ~/ 1000;
    final pale = 255 - (255 - gray) * 0.3;
    final strength = most < _least ? 0.0 : math.min(1.0, 0.35 + most / 160);
    if (strength > 0) changed++;
    final color = sum <= 0 ? addedColor : removedColor;
    out[i] = (pale + ((color >> 16 & 0xFF) - pale) * strength).round();
    out[i + 1] = (pale + ((color >> 8 & 0xFF) - pale) * strength).round();
    out[i + 2] = (pale + ((color & 0xFF) - pale) * strength).round();
  }
  final picture = img.Image.fromBytes(width: width, height: height, bytes: out.buffer, numChannels: 3);
  return (picture: img.encodeJpg(picture, quality: 88), share: changed * 3 / now.length);
}

PageChanges findChangesFile(Uint8List before, String afterPath) =>
    findChanges(before, File(afterPath).readAsBytesSync());
