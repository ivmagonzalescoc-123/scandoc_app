import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/models.dart';
import 'package:scandoc/services/edge_detector.dart';
import 'package:scandoc/services/image_ops.dart';

/// The pixels of [image], as the phone gives them.
Pixels pixels(img.Image image) => (
      rgba: ByteData.sublistView(image.convert(numChannels: 4).toUint8List()),
      width: image.width,
      height: image.height,
    );

/// Draws a "photo": a sheet with lines of text on a table, with noise and a
/// shadow falling across it.
img.Image photo(List<double> c, {int w = 900, int h = 1200, List<int> table = const [120, 85, 60], int paper = 225}) {
  final rnd = math.Random(4);
  final out = img.Image(width: w, height: h);
  final q = [for (var i = 0; i < 4; i++) (c[i * 2] * w, c[i * 2 + 1] * h)];
  for (final p in out) {
    var inside = true;
    for (var i = 0; i < 4 && inside; i++) {
      final (ax, ay) = q[i];
      final (bx, by) = q[(i + 1) % 4];
      inside = (bx - ax) * (p.y - ay) - (by - ay) * (p.x - ax) >= 0;
    }
    final light = 1 - 0.35 * (p.x / w) + (rnd.nextDouble() - 0.5) * 0.08;
    var rgb = inside ? [paper, paper, paper - 8] : [for (final v in table) v + (8 * math.sin(p.y / 9)).round()];
    if (inside) {
      // Text rows inside the sheet, following its middle.
      final cx = (q[0].$1 + q[1].$1 + q[2].$1 + q[3].$1) / 4, cy = (q[0].$2 + q[1].$2 + q[2].$2 + q[3].$2) / 4;
      if ((p.x - cx).abs() < w * 0.2 && (p.y - cy).abs() < h * 0.22 && p.y % 28 < 7 && p.x % 40 < 31) rgb = [40, 40, 45];
    }
    p.setRgb(rgb[0] * light, rgb[1] * light, rgb[2] * light);
  }
  return out;
}

void main() {
  final sheets = {
    'straight': [0.12, 0.10, 0.88, 0.10, 0.88, 0.90, 0.12, 0.90],
    'tilted': [0.20, 0.08, 0.90, 0.16, 0.82, 0.92, 0.10, 0.84],
    'perspective': [0.25, 0.15, 0.75, 0.14, 0.93, 0.90, 0.07, 0.88],
    'small': [0.30, 0.30, 0.72, 0.28, 0.74, 0.70, 0.31, 0.72],
  };
  void near(List<double>? found, List<double> expected) {
    expect(found, isNotNull);
    for (var i = 0; i < 8; i++) {
      expect(found![i], closeTo(expected[i], 0.015), reason: 'corner ${i ~/ 2}: $found');
    }
  }

  sheets.forEach((name, corners) {
    test('finds a $name sheet', () => near(detectDocument(photo(corners)), corners));
  });
  test('finds a sheet on a light table', () {
    near(detectDocument(photo(sheets['tilted']!, table: [175, 165, 150])), sheets['tilted']!);
  });
  test('finds a sheet in a landscape photo', () {
    final c = [0.2, 0.12, 0.85, 0.1, 0.88, 0.9, 0.17, 0.88];
    near(detectDocument(photo(c, w: 1200, h: 900, table: [50, 55, 60])), c);
  });
  test('finds nothing in a plain image', () {
    expect(detectDocument(img.Image(width: 600, height: 800)..clear(img.ColorRgb8(200, 200, 200))), isNull);
  });

  test('straightening keeps only the sheet, the right way up', () {
    final p = photo(sheets['perspective']!);
    p.getPixel(0, 0);
    final flat = applyEdits(p, PageEdits(corners: sheets['perspective']));
    expect(flat.height, greaterThan(flat.width));
    for (final (x, y) in [(6, 6), (flat.width - 7, 6), (6, flat.height - 7), (flat.width - 7, flat.height - 7)]) {
      expect(flat.getPixel(x, y).b, greaterThan(120), reason: '$x,$y should be paper, not table');
    }
  });

  test('filters whiten the paper under a shadow and keep the text dark', () {
    final flat = applyEdits(photo(sheets['straight']!), PageEdits(corners: sheets['straight']));
    // Darkest, most shadowed blank part: right-hand edge.
    num blank(img.Image i) => i.getPixel(i.width - 20, i.height ~/ 2).luminance;
    num darkest(img.Image i) =>
        [for (var y = 0; y < 60; y++) i.getPixel(i.width ~/ 2, i.height ~/ 2 + y).luminance].reduce(math.min);
    expect(blank(flat), lessThan(180));
    for (final f in [PageFilter.enhance, PageFilter.vivid, PageFilter.grayscale, PageFilter.blackWhite]) {
      final out = applyEdits(img.Image.from(flat), PageEdits(filter: f));
      expect(blank(out), greaterThan(235), reason: '$f');
      expect(darkest(out), lessThan(70), reason: '$f');
    }
  });

  test('filters even out a bright glare spot and keep the text in it', () {
    final page = img.Image(width: 600, height: 800);
    for (final p in page) {
      final d = math.sqrt(math.pow(p.x - 300, 2) + math.pow(p.y - 400, 2));
      final light = 0.62 + 0.36 * math.exp(-d * d / 30000);
      final v = (p.y % 40 < 6 && p.x % 50 < 34 ? 70 : 250) * light;
      p.setRgb(v, v, v);
    }
    expect(page.getPixel(290, 380).r - page.getPixel(40, 20).r, greaterThan(60));
    final out = applyEdits(page, const PageEdits(filter: PageFilter.enhance));
    expect(out.getPixel(290, 380).r, closeTo(out.getPixel(40, 20).r, 12));
    expect(out.getPixel(310, 402).r, lessThan(90));
  });

  test('sharpening makes the edge of a letter steeper', () {
    final page = img.Image(width: 60, height: 60);
    for (final p in page) {
      final v = p.x < 28 ? 90 : p.x > 32 ? 180 : 90 + (p.x - 27) * 15;
      p.setRgb(v, v, v);
    }
    num step(img.Image i) => i.getPixel(33, 30).r - i.getPixel(27, 30).r;
    expect(step(applyEdits(page, const PageEdits(sharpness: 100))), greaterThan(step(page) + 8));
    expect(applyEdits(page, const PageEdits(sharpness: 100)).getPixel(5, 30).r, 90);
  });

  test('both sides of a card go on one A4 page at their real size', () {
    Pixels card(int r, int b) => pixels(img.Image(width: 860, height: 540)..clear(img.ColorRgb8(r, 0, b)));
    final page = img.decodeJpg(composeCard([card(255, 0), card(0, 255)]))!;
    expect(page.width / page.height, closeTo(210 / 297, 0.001));
    final middle = [for (var y = 0; y < page.height; y++) page.getPixel(page.width ~/ 2, y)];
    final red = middle.where((p) => p.r > 200 && p.b < 60).length, blue = middle.where((p) => p.b > 200 && p.r < 60).length;
    expect(red / page.height * 297, closeTo(54, 1));
    expect(blue, closeTo(red, 3));
    expect(page.getPixel(page.width ~/ 2, page.height - 5).luminance, greaterThan(250));
  });

  test('see-through pictures get white behind them', () {
    final clear = (rgba: ByteData(20 * 30 * 4), width: 20, height: 30);
    final out = img.decodeJpg(renderEdits(clear, const PageEdits(sharpness: 10)).bytes)!;
    expect([out.getPixel(3, 3).r, out.getPixel(10, 20).b], everyElement(greaterThan(250)));
  });

  test('a book is cut at its fold, or in the middle without a clear one', () {
    img.Image book(double? fold, {int w = 1000, int h = 700}) {
      final page = img.Image(width: w, height: h);
      for (final p in page) {
        final d = fold == null ? 1e9 : (p.x - fold * w).abs();
        final v = 225 - 110 * math.exp(-d / 9) - (p.y % 30 < 6 && (p.x + p.y ~/ 30 * 7) % 20 < 12 ? 120 : 0);
        p.setRgb(v, v, v);
      }
      return page;
    }

    expect(findFold(book(0.46)), closeTo(0.46, 0.006));
    expect(findFold(book(0.55)), closeTo(0.55, 0.006));
    expect(findFold(book(null)), 0.5);
    expect(findFold(book(0.5, w: 700, h: 1000)), isNull);
  });

  test('colour survives Enhance and is removed by Grayscale', () {
    final page = img.Image(width: 300, height: 400)..clear(img.ColorRgb8(230, 225, 210));
    img.fillRect(page, x1: 130, y1: 190, x2: 150, y2: 200, color: img.ColorRgb8(190, 30, 40));
    final colour = applyEdits(page, const PageEdits(filter: PageFilter.enhance)).getPixel(140, 195);
    expect(colour.r - colour.g, greaterThan(100));
    final gray = applyEdits(page, const PageEdits(filter: PageFilter.grayscale)).getPixel(140, 195);
    expect(gray.r, gray.g);
  });

  test('brightness, contrast and size limit', () {
    final page = img.Image(width: 4000, height: 2000)..clear(img.ColorRgb8(100, 100, 100));
    final out = applyEdits(page, const PageEdits(brightness: 50));
    expect((out.width, out.height), (maxEditedSide, maxEditedSide ~/ 2));
    expect(out.getPixel(5, 5).r, 160);
    final scan = photo(sheets['straight']!);
    final previews = renderFilterPreviews(pixels(scan), const PageEdits(), maxSide: 220);
    expect(previews.keys, PageFilter.values);
    final r = renderEdits(pixels(scan), const PageEdits(contrast: 20));
    expect((r.width, r.height), (900, 1200));
  });
}
