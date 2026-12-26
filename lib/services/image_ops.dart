import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models.dart';
import 'edge_detector.dart';

/// Longest side of an edited page: about 210 dpi on A4. Larger is slower and
/// hardly visible in print.
const maxEditedSide = 2500;

typedef Rendered = ({Uint8List bytes, int width, int height});

/// The pixels of a picture that the phone opened, four bytes each. That is many
/// times faster than opening it with Dart.
typedef Pixels = ({ByteData rgba, int width, int height});

img.Image _image(Pixels p) => img.Image.fromBytes(
      width: p.width,
      height: p.height,
      bytes: p.rgba.buffer,
      bytesOffset: p.rgba.offsetInBytes,
      numChannels: 4,
    );

/// Applies [edits] to an original page image. Slow; run it on an isolate.
Rendered renderEdits(Pixels original, PageEdits edits) {
  final out = applyEdits(_image(original), edits);
  // Marks are added to this picture, which is then compressed once more.
  final quality = edits.marks.isEmpty ? 90 : 97;
  // Without colors there is no need to save them as sharp as the rest.
  final gray = edits.filter == PageFilter.blackWhite || edits.filter == PageFilter.grayscale;
  final chroma = gray ? img.JpegChroma.yuv420 : img.JpegChroma.yuv444;
  return (bytes: img.encodeJpg(out, quality: quality, chroma: chroma), width: out.width, height: out.height);
}

/// Small previews of every filter, for the filter picker.
Map<PageFilter, Uint8List> renderFilterPreviews(Pixels original, PageEdits edits, {required int maxSide}) {
  final small = applyEdits(_image(original), PageEdits(corners: edits.corners), maxSide: maxSide);
  return {
    for (final f in PageFilter.values)
      f: img.encodeJpg(applyEdits(img.Image.from(small), PageEdits(filter: f)), quality: 80),
  };
}

img.Image applyEdits(img.Image source, PageEdits edits, {int maxSide = maxEditedSide}) {
  var image = _plain(source);
  if (edits.corners != null) {
    image = straighten(image, edits.corners!, maxSide: maxSide);
  } else if (math.max(image.width, image.height) > maxSide) {
    image = _fit(image, maxSide);
  }
  // The filters that clean up a page also make its text crisper.
  final cleans = edits.filter != PageFilter.original && edits.filter != PageFilter.lighten;
  _sharpen(image, (cleans ? 0.5 : 0) + edits.sharpness / 50);
  _applyFilter(image, edits.filter);
  _adjust(image, edits.brightness, edits.contrast);
  return image;
}

img.Image _fit(img.Image image, int maxSide) => image.width >= image.height
    ? img.copyResize(image, width: maxSide, interpolation: img.Interpolation.average)
    : img.copyResize(image, height: maxSide, interpolation: img.Interpolation.average);

// The loops below go over millions of pixels. They compare numbers themselves,
// because `clamp`, `round` and `min` are many times slower there.

/// A copy in plain 8-bit RGB, so that the loops can work on the bytes directly.
/// See-through parts, which the phone gives multiplied by how solid they are, get
/// white like paper.
img.Image _plain(img.Image source) {
  if (source.format != img.Format.uint8 || source.numChannels != 4 || source.hasPalette) {
    return source.convert(format: img.Format.uint8, numChannels: 3);
  }
  final from = source.toUint8List(), to = Uint8List(source.width * source.height * 3);
  for (var i = 0, o = 0; o < to.length; i += 4, o += 3) {
    final paper = 255 - from[i + 3];
    to[o] = from[i] + paper;
    to[o + 1] = from[i + 1] + paper;
    to[o + 2] = from[i + 2] + paper;
  }
  return img.Image.fromBytes(width: source.width, height: source.height, bytes: to.buffer, numChannels: 3);
}

Uint8List _bytes(img.Image image) => image.getBytes(order: img.ChannelOrder.rgb);

// ---------------------------------------------------------------- Straighten

/// Cuts out the four-cornered area [corners] (x, y pairs from 0 to 1: top left,
/// top right, bottom right, bottom left) and flattens it to a rectangle.
img.Image straighten(img.Image image, List<double> corners, {int maxSide = maxEditedSide}) {
  final w = image.width, h = image.height;
  final p = [for (var i = 0; i < 4; i++) (corners[i * 2] * (w - 1), corners[i * 2 + 1] * (h - 1))];
  double side(int a, int b) => math.sqrt(math.pow(p[a].$1 - p[b].$1, 2) + math.pow(p[a].$2 - p[b].$2, 2));
  var outW = math.max(side(0, 1), side(3, 2)), outH = math.max(side(0, 3), side(1, 2));
  final scale = math.min(1.0, maxSide / math.max(outW, outH));
  outW = math.max(1, outW * scale);
  outH = math.max(1, outH * scale);
  final tw = outW.round(), th = outH.round();

  // Projective map from the unit square to the four corners.
  final (x0, y0) = p[0];
  final (x1, y1) = p[1];
  final (x2, y2) = p[2];
  final (x3, y3) = p[3];
  final dx1 = x1 - x2, dx2 = x3 - x2, sx = x0 - x1 + x2 - x3;
  final dy1 = y1 - y2, dy2 = y3 - y2, sy = y0 - y1 + y2 - y3;
  final det = dx1 * dy2 - dx2 * dy1;
  if (det.abs() < 1e-6) return image;
  final g = (sx * dy2 - dx2 * sy) / det, k = (dx1 * sy - sx * dy1) / det;
  final a = x1 - x0 + g * x1, b = x3 - x0 + k * x3;
  final d = y1 - y0 + g * y1, e = y3 - y0 + k * y3;

  final src = _bytes(image);
  final dst = Uint8List(tw * th * 3);
  final right = math.max(0.0, w - 1.001), low = math.max(0.0, h - 1.001);
  var o = 0;
  for (var j = 0; j < th; j++) {
    final v = (j + 0.5) / th;
    for (var i = 0; i < tw; i++) {
      final u = (i + 0.5) / tw;
      final z = g * u + k * v + 1;
      var fx = (a * u + b * v + x0) / z, fy = (d * u + e * v + y0) / z;
      fx = fx < 0 ? 0 : fx > right ? right : fx;
      fy = fy < 0 ? 0 : fy > low ? low : fy;
      final ix = fx.toInt(), iy = fy.toInt();
      final rx = fx - ix, ry = fy - iy;
      final q = (iy * w + ix) * 3;
      final qx = ix + 1 < w ? 3 : 0, qy = iy + 1 < h ? w * 3 : 0;
      for (var c = 0; c < 3; c++) {
        final top = src[q + c] * (1 - rx) + src[q + qx + c] * rx;
        final bottom = src[q + qy + c] * (1 - rx) + src[q + qy + qx + c] * rx;
        dst[o++] = (top * (1 - ry) + bottom * ry + 0.5).toInt();
      }
    }
  }
  return img.Image.fromBytes(width: tw, height: th, bytes: dst.buffer, numChannels: 3);
}

// ------------------------------------------------------------------- Filters

void _applyFilter(img.Image image, PageFilter filter) {
  if (filter == PageFilter.original) return;
  final px = _bytes(image);
  final w = image.width, h = image.height;

  if (filter == PageFilter.lighten) {
    final lut = Uint8List.fromList([for (var i = 0; i < 256; i++) (255 * math.pow(i / 255, 0.65)).round()]);
    for (var i = 0; i < px.length; i++) {
      px[i] = lut[px[i]];
    }
    return _write(image, px);
  }

  // Dividing by the local paper colour turns the paper white and removes
  // shadows and yellow light, wherever they are on the page.
  final paper = _PaperMap(px, w, h);
  final colour = filter == PageFilter.enhance || filter == PageFilter.vivid;
  final curve = Uint8List(1025);
  final (black, white) = switch (filter) {
    PageFilter.vivid => (0.22, 0.90),
    PageFilter.blackWhite => (0.58, 0.80),
    PageFilter.grayscale => (0.10, 0.94),
    _ => (0.12, 0.93),
  };
  for (var i = 0; i <= 1024; i++) {
    final t = ((i / 1024 - black) / (white - black)).clamp(0.0, 1.0);
    curve[i] = (255 * (filter == PageFilter.blackWhite ? t * t * (3 - 2 * t) : t)).round();
  }

  final boost = filter == PageFilter.vivid ? 1.6 : 1.1;
  final local = Float64List(w * 3);
  for (var y = 0, q = 0; y < h; y++) {
    paper.row(y, local);
    for (var i = 0; i < w * 3; i += 3, q += 3) {
      var r = px[q] / local[i], g = px[q + 1] / local[i + 1], b = px[q + 2] / local[i + 2];
      if (r > 1) r = 1;
      if (g > 1) g = 1;
      if (b > 1) b = 1;
      final lum = 0.299 * r + 0.587 * g + 0.114 * b;
      if (colour) {
        px[q] = curve[_step(lum + (r - lum) * boost)];
        px[q + 1] = curve[_step(lum + (g - lum) * boost)];
        px[q + 2] = curve[_step(lum + (b - lum) * boost)];
      } else {
        px[q] = px[q + 1] = px[q + 2] = curve[_step(lum)];
      }
    }
  }
  _write(image, px);
}

/// Where a value from 0 to 1 is in the curve of a filter.
int _step(double value) => value <= 0 ? 0 : value >= 1 ? 1024 : (value * 1024 + 0.5).toInt();

/// Pushes every pixel away from the average of its neighbours.
void _sharpen(img.Image image, double amount) {
  if (amount <= 0) return;
  final px = _bytes(image);
  final src = Uint8List.fromList(px);
  final row = image.width * 3;
  // In whole numbers: 4096 stands for four times the amount.
  final part = (amount * 1024).round();
  for (var y = 1; y < image.height - 1; y++) {
    for (var i = y * row + 3, end = (y + 1) * row - 3; i < end; i++) {
      final v = src[i];
      final more = v * 4 - src[i - 3] - src[i + 3] - src[i - row] - src[i + row];
      final out = v + ((more * part + 2048) >> 12);
      px[i] = out < 0 ? 0 : out > 255 ? 255 : out;
    }
  }
  _write(image, px);
}

void _adjust(img.Image image, int brightness, int contrast) {
  if (brightness == 0 && contrast == 0) return;
  final gain = contrast >= 0 ? 1 + contrast / 50 : 1 + contrast / 125;
  final lut = Uint8List.fromList([
    for (var i = 0; i < 256; i++) ((i - 128) * gain + 128 + brightness * 1.2).round().clamp(0, 255),
  ]);
  final px = _bytes(image);
  for (var i = 0; i < px.length; i++) {
    px[i] = lut[px[i]];
  }
  _write(image, px);
}

void _write(img.Image image, Uint8List px) {
  final target = image.toUint8List();
  if (!identical(target.buffer, px.buffer)) target.setAll(0, px);
}

/// The colour of the bare paper across the page, on a coarse grid.
class _PaperMap {
  _PaperMap(Uint8List px, int w, int h)
      : _cell = math.max(4, math.max(w, h) ~/ 60),
        _w = w {
    gw = (w / _cell).ceil();
    gh = (h / _cell).ceil();
    var grid = Float64List(gw * gh * 3);
    final hist = Uint32List(256);
    for (var gy = 0; gy < gh; gy++) {
      for (var gx = 0; gx < gw; gx++) {
        for (var c = 0; c < 3; c++) {
          hist.fillRange(0, 256, 0);
          var total = 0;
          final step = math.max(1, _cell ~/ 16);
          for (var y = gy * _cell; y < math.min(h, (gy + 1) * _cell); y += step) {
            for (var x = gx * _cell; x < math.min(w, (gx + 1) * _cell); x += step) {
              hist[px[(y * w + x) * 3 + c]]++;
              total++;
            }
          }
          // The 85th percentile skips both text and bright specks.
          var left = (total * 0.15).floor(), value = 255;
          while (value > 0 && hist[value] <= left) {
            left -= hist[value--];
          }
          grid[(gy * gw + gx) * 3 + c] = value.toDouble();
        }
      }
    }
    // Spread bright paper over dark print, then smooth.
    grid = _spread(_spread(grid));
    grid = _smooth(_smooth(grid));
    // Large dark areas (photos, dark covers) are content, not shadow: don't
    // brighten anything by more than about three times.
    final brightest = [for (var c = 0; c < 3; c++) _max(grid, c)];
    for (var i = 0; i < grid.length; i++) {
      grid[i] = math.max(grid[i], math.max(24, brightest[i % 3] * 0.33));
    }
    _grid = grid;
  }

  final int _cell, _w;
  late final int gw, gh;
  late final Float64List _grid;
  late final Float64List _row = Float64List(gw * 3);

  /// For every pixel of a row: the cells on both sides of it, and how far it is
  /// between them.
  late final Int32List _before = Int32List(_w), _after = Int32List(_w);
  late final Float64List _part = _parts();

  Float64List _parts() {
    final parts = Float64List(_w);
    for (var x = 0; x < _w; x++) {
      final f = ((x + 0.5) / _cell - 0.5).clamp(0.0, gw - 1.0), cell = f.toInt();
      _before[x] = cell * 3;
      _after[x] = math.min(gw - 1, cell + 1) * 3;
      parts[x] = f - cell;
    }
    return parts;
  }

  static double _max(Float64List g, int c) {
    var m = 0.0;
    for (var i = c; i < g.length; i += 3) {
      m = math.max(m, g[i]);
    }
    return m;
  }

  Float64List _neighbours(Float64List g, double Function(double sum, double max, int n) pick) {
    final out = Float64List(g.length);
    for (var y = 0; y < gh; y++) {
      for (var x = 0; x < gw; x++) {
        for (var c = 0; c < 3; c++) {
          var sum = 0.0, max = 0.0, n = 0;
          for (var j = math.max(0, y - 1); j <= math.min(gh - 1, y + 1); j++) {
            for (var i = math.max(0, x - 1); i <= math.min(gw - 1, x + 1); i++) {
              final v = g[(j * gw + i) * 3 + c];
              sum += v;
              max = math.max(max, v);
              n++;
            }
          }
          out[(y * gw + x) * 3 + c] = pick(sum, max, n);
        }
      }
    }
    return out;
  }

  Float64List _spread(Float64List g) => _neighbours(g, (_, max, _) => max);
  Float64List _smooth(Float64List g) => _neighbours(g, (sum, _, n) => sum / n);

  /// Puts the paper colour of every pixel of row [y] in [out].
  void row(int y, Float64List out) {
    final f = ((y + 0.5) / _cell - 0.5).clamp(0.0, gh - 1.0);
    final a = f.toInt() * gw * 3, b = math.min(gh - 1, f.toInt() + 1) * gw * 3, down = f - f.toInt();
    for (var i = 0; i < gw * 3; i++) {
      _row[i] = _grid[a + i] * (1 - down) + _grid[b + i] * down;
    }
    final parts = _part;
    for (var x = 0, o = 0; x < _w; x++, o += 3) {
      final t = parts[x], a = _before[x], b = _after[x];
      out[o] = _row[a] * (1 - t) + _row[b] * t;
      out[o + 1] = _row[a + 1] * (1 - t) + _row[b + 1] * t;
      out[o + 2] = _row[a + 2] * (1 - t) + _row[b + 2] * t;
    }
  }
}

// ------------------------------------------------------------ Capture modes

/// A4 at 400 dpi, and an ID card on it at its real size (85.6 x 54 mm).
const _a4 = (3307, 4677), _card = (1348, 850);

/// Puts the front of a card, and the back below it, on one white A4 page.
Uint8List composeCard(List<Pixels> sides) {
  final page = img.Image(width: _a4.$1, height: _a4.$2)..clear(img.ColorRgb8(255, 255, 255));
  var top = 827;
  for (final side in sides) {
    final photo = _plain(_image(side));
    final (w, h) = photo.width >= photo.height ? _card : (_card.$2, _card.$1);
    final scale = math.min(w / photo.width, h / photo.height);
    final card = img.copyResize(
      photo,
      width: (photo.width * scale).round(),
      height: (photo.height * scale).round(),
      interpolation: scale < 1 ? img.Interpolation.average : img.Interpolation.cubic,
    );
    img.compositeImage(page, card, dstX: (page.width - card.width) ~/ 2, dstY: top, blend: img.BlendMode.direct);
    top += card.height + 240;
  }
  return img.encodeJpg(page, quality: 95);
}

/// Where the fold of an open book is, from 0 (left) to 1, or null if the photo
/// is upright and so not of two pages. The fold is the darkest strip near the
/// middle; without a clear one it is taken to be in the middle.
double? findFold(img.Image photo) {
  if (photo.width <= photo.height) return null;
  final small = img.copyResize(photo, width: 400, interpolation: img.Interpolation.average);
  final light = [
    for (var x = 0; x < small.width; x++)
      [for (var y = 0; y < small.height; y++) small.getPixel(x, y).luminance].fold<double>(0, (a, b) => a + b) /
          small.height,
  ];
  double around(int x, int reach) {
    var sum = 0.0;
    for (var i = x - reach; i <= x + reach; i++) {
      sum += light[i];
    }
    return sum / (reach * 2 + 1);
  }

  var best = 200;
  var depth = 0.0;
  for (var x = 168; x <= 232; x++) {
    // A narrow dip compared to both sides, not just a darker page.
    final dip = math.min(around(x - 24, 6), around(x + 24, 6)) - around(x, 2);
    if (dip > depth) {
      depth = dip;
      best = x;
    }
  }
  return depth < 6 ? 0.5 : (best + 0.5) / 400;
}

// ------------------------------------------------- File helpers for isolates

double? findFoldIn(Pixels photo) => findFold(_image(photo));

List<double>? detectDocumentIn(Pixels photo) => detectDocument(_image(photo));

/// Phone photos are often stored sideways with a note on how to turn them.
bool isUpright(Uint8List jpeg) {
  final exif = img.decodeJpgExif(jpeg);
  return exif == null || !exif.imageIfd.hasOrientation || exif.imageIfd.orientation == 1;
}

/// A page as a JPEG with its rotation applied, for sharing as a picture.
Uint8List pageAsJpeg(String path, int rotation) {
  final bytes = File(path).readAsBytesSync();
  if (rotation == 0 && path.endsWith('.jpg')) return bytes;
  final image = img.decodeImage(bytes);
  if (image == null) throw const FormatException('This page image could not be read.');
  return img.encodeJpg(rotation == 0 ? image : img.copyRotate(image, angle: rotation), quality: 92);
}
