import 'dart:math' as math;

import '../models.dart';

/// A text of the watermark or a page number, and where it goes on the paper.
typedef PlacedStamp = ({
  String text,
  StampLook look,

  /// Height of the letters, which can be smaller than chosen so the text fits.
  double size,

  /// Middle of the text, in points from the top left of the paper.
  double x,
  double y,

  /// Clockwise, in radians.
  double angle,
});

/// How wide a text is when its letters are 1 high.
typedef MeasureText = double Function(StampFont font, String text);

/// Letters stand this far above the middle, so capitals look centered.
const stampBaseline = 0.35;

/// Works out where everything goes on one page. Used by the PDF, the pictures
/// and the screen, so what you see is what you export. [page] counts from 0.
List<PlacedStamp> placeStamps(
  Stamps stamps, {
  required int page,
  required int pages,
  required double width,
  required double height,
  required MeasureText measure,
}) {
  final watermark = stamps.watermark, numbers = stamps.numbers;
  return [
    if (watermark != null && watermark.text.trim().isNotEmpty) ..._watermark(watermark, width, height, measure),
    if (numbers != null) _number(numbers, watermark, page, pages, width, height, measure),
  ];
}

List<PlacedStamp> _watermark(OwnWatermark mark, double width, double height, MeasureText measure) {
  final text = mark.text.trim();
  final angle = switch (mark.direction) {
    WatermarkDirection.horizontal => 0.0,
    WatermarkDirection.vertical => -math.pi / 2,
    WatermarkDirection.diagonal => -math.pi / 4,
    WatermarkDirection.diagonalDown => math.pi / 4,
  };
  final cos = math.cos(angle), sin = math.sin(angle);
  final natural = math.max(measure(mark.look.font, text), 0.1);
  PlacedStamp at(double x, double y, double size) =>
      (text: text, look: mark.look, size: size, x: x, y: y, angle: angle);

  if (mark.amount == WatermarkAmount.everywhere) {
    final size = mark.look.size;
    final step = natural * size + size * 2, row = size * 3;
    // Enough rows and columns for the paper's diagonal, whatever the angle.
    final reach = math.sqrt(width * width + height * height) / 2;
    final columns = (reach / step).ceil() + 1, rows = (reach / row).ceil();
    final half = natural * size / 2;
    // The parts outside of the paper are cut off.
    final overX = half * cos.abs() + size * sin.abs(), overY = half * sin.abs() + size * cos.abs();
    final placed = <PlacedStamp>[];
    for (var r = -rows; r <= rows; r++) {
      for (var c = -columns; c <= columns; c++) {
        final along = step * (c + (r.isOdd ? 0.5 : 0)), down = row * r;
        final x = width / 2 + along * cos - down * sin, y = height / 2 + along * sin + down * cos;
        if (x > -overX && x < width + overX && y > -overY && y < height + overY) placed.add(at(x, y, size));
      }
    }
    return placed;
  }

  final vertical = mark.direction == WatermarkDirection.vertical;
  final places = [
    for (final part in mark.amount == WatermarkAmount.once ? const [1 / 2] : const [1 / 6, 1 / 2, 5 / 6])
      vertical ? (width * part, height / 2) : (width / 2, height * part),
  ];
  // The longest text that stays on the paper everywhere, with some room left.
  var size = mark.look.size;
  for (final (x, y) in places) {
    final roomX = 2 * math.min(x, width - x) * 0.94, roomY = 2 * math.min(y, height - y) * 0.94;
    // A text that is `size` high and `natural * size` long needs this much.
    final needX = natural * cos.abs() + sin.abs(), needY = natural * sin.abs() + cos.abs();
    size = math.min(size, math.min(roomX / needX, roomY / needY));
  }
  return [for (final (x, y) in places) at(x, y, size)];
}

PlacedStamp _number(
  PageNumbers numbers,
  OwnWatermark? watermark,
  int page,
  int pages,
  double width,
  double height,
  MeasureText measure,
) {
  final look = numberLook(numbers, watermark);
  final text = numbers.style.write(numbers.first + page, numbers.first + pages - 1);
  final natural = measure(look.font, text);
  final edge = (math.min(width, height) * 0.05).clamp(18.0, 30.0);
  final size = math.min(look.size, (width - 2 * edge) / natural);
  final x = width / 2 + numbers.place.side * (width / 2 - edge - natural * size / 2);
  final y = numbers.place.isTop ? edge + size / 2 : height - edge - size / 2;
  return (text: text, look: look, size: size, x: x, y: y, angle: 0);
}

/// The look of the page numbers, which can follow the watermark.
StampLook numberLook(PageNumbers numbers, OwnWatermark? watermark) => numbers.likeWatermark && watermark != null
    ? watermark.look.copyWith(size: numbers.look.size)
    : numbers.look;

/// What all [StampFont]s can write: letters, also with accents, and the signs on
/// a keyboard. Not the peso sign, which three of them don't have.
final stampCharacters = RegExp('[ -~\u00A1-\u00B4\u00B6-\u00FF\u2013\u2014\u2018\u2019\u201C\u201D\u2022\u2026\u20AC\u2122]');
