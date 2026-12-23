import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/models.dart';
import 'package:scandoc/services/edge_detector.dart';
import 'package:scandoc/services/image_ops.dart';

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
    final original = img.encodeJpg(photo(sheets['straight']!));
    final previews = renderFilterPreviews(original, const PageEdits());
    expect(previews.keys, PageFilter.values);
    final r = renderEdits(original, const PageEdits(contrast: 20));
    expect((r.width, r.height), (900, 1200));
  });
}
