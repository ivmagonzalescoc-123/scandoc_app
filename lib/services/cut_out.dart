import 'dart:math' as math;
import 'dart:typed_data';

// Cuts a person out of a photo, pixel by pixel. The model (`matte.dart`) already
// tells how see-through every place is, but on a smaller picture. Here the photo
// itself makes those edges sharp again, and what is left of the old background is
// taken out of the colors. Everything here runs on an isolate.

/// Pixels with straight sides: red, green, blue and alpha.
typedef Cut = ({Uint8List rgba, int width, int height});

double _smooth(double from, double to, double value) {
  final t = ((value - from) / (to - from)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Small pictures of a color that is only known in some places, spread out to
/// where it is not.
class _Spread {
  _Spread(this.width, this.height)
      : _sum = [for (var i = 0; i < 3; i++) Float32List(width * height)],
        _weight = Float32List(width * height);

  final int width, height;
  final List<Float32List> _sum;
  final Float32List _weight;

  void add(int cell, int r, int g, int b) {
    _sum[0][cell] += r;
    _sum[1][cell] += g;
    _sum[2][cell] += b;
    _weight[cell]++;
  }

  /// Fills every cell from the known ones around it, the near ones most.
  void fill(double cellPixels, [List<int> reaches = const [2, 5, 14]]) {
    for (var i = 0; i < _weight.length; i++) {
      // A few pixels are not enough to go by.
      final w = _weight[i] < cellPixels * 0.25 ? 0.0 : 1 / _weight[i];
      for (final c in _sum) {
        c[i] *= w;
      }
      _weight[i] = w == 0 ? 0 : 1;
    }
    var near = [_weight, ..._sum];
    final far = <List<Float32List>>[];
    for (final reach in reaches) {
      near = [for (final layer in near) _blur(_blur(layer, width, height, reach), width, height, reach)];
      far.add(near);
    }
    for (var i = 0; i < _weight.length; i++) {
      // From far to near, so that nobody sees where one goes over in the other.
      final whole = far.last[0][i];
      final color = [for (var c = 1; c < 4; c++) whole > 0 ? far.last[c][i] / whole : -1.0];
      for (final layer in far.reversed.skip(1)) {
        final w = layer[0][i], part = _smooth(0.01, 0.35, w);
        if (part == 0) continue;
        for (var c = 0; c < 3; c++) {
          final own = layer[c + 1][i] / w;
          color[c] = color[c] < 0 ? own : color[c] + (own - color[c]) * part;
        }
      }
      for (var c = 0; c < 3; c++) {
        _sum[c][i] = color[c];
      }
    }
  }

  /// The color at a place in cells, between the cells around it. Below 0 when
  /// nothing is known.
  void at(double x, double y, Float64List into) {
    final cx = x.clamp(0.0, width - 1.001), cy = y.clamp(0.0, height - 1.001);
    final x0 = cx.floor(), y0 = cy.floor();
    final fx = cx - x0, fy = cy - y0;
    final i = y0 * width + x0, right = width > 1 ? 1 : 0, down = height > 1 ? width : 0;
    for (var c = 0; c < 3; c++) {
      final s = _sum[c];
      into[c] = (s[i] * (1 - fx) + s[i + right] * fx) * (1 - fy) +
          (s[i + down] * (1 - fx) + s[i + down + right] * fx) * fy;
    }
  }
}

Float32List _blur(Float32List from, int width, int height, int reach) {
  final across = Float32List(from.length), out = Float32List(from.length);
  final part = 1 / (reach * 2 + 1);
  for (var y = 0; y < height; y++) {
    final row = y * width;
    var sum = 0.0;
    for (var x = -reach; x <= reach; x++) {
      sum += from[row + x.clamp(0, width - 1)];
    }
    for (var x = 0; x < width; x++) {
      across[row + x] = sum * part;
      sum += from[row + math.min(width - 1, x + reach + 1)] - from[row + math.max(0, x - reach)];
    }
  }
  for (var x = 0; x < width; x++) {
    var sum = 0.0;
    for (var y = -reach; y <= reach; y++) {
      sum += across[y.clamp(0, height - 1) * width + x];
    }
    for (var y = 0; y < height; y++) {
      out[y * width + x] = sum * part;
      sum += across[math.min(height - 1, y + reach + 1) * width + x] - across[math.max(0, y - reach) * width + x];
    }
  }
  return out;
}

/// A value of a small picture at a place of a larger one, both from 0 to 1.
double _sample(List<double> values, int width, int height, double u, double v) {
  final x = (u * width - 0.5).clamp(0.0, width - 1.0), y = (v * height - 0.5).clamp(0.0, height - 1.0);
  final x0 = x.floor(), y0 = y.floor(), x1 = math.min(width - 1, x0 + 1), y1 = math.min(height - 1, y0 + 1);
  final fx = x - x0, fy = y - y0;
  return (values[y0 * width + x0] * (1 - fx) + values[y0 * width + x1] * fx) * (1 - fy) +
      (values[y1 * width + x0] * (1 - fx) + values[y1 * width + x1] * fx) * fy;
}

/// Takes away what the model saw apart from the person, such as a lamp, and fills
/// small holes in them. Changes [sure].
void _keepPerson(Float32List sure, int width, int height) {
  final groups = Int32List(sure.length), sizes = <int>[0];
  void walk(bool Function(double s) belongs, void Function(int group, List<int> cells, bool atEdge) found) {
    groups.fillRange(0, groups.length, 0);
    sizes.length = 1;
    for (var i = 0; i < sure.length; i++) {
      if (groups[i] != 0 || !belongs(sure[i])) continue;
      final id = sizes.length, cells = [i];
      var edge = false;
      groups[i] = id;
      for (var k = 0; k < cells.length; k++) {
        final at = cells[k], x = at % width, y = at ~/ width;
        if (x == 0 || y == 0 || x == width - 1 || y == height - 1) edge = true;
        for (final next in [if (x > 0) at - 1, if (x < width - 1) at + 1, if (y > 0) at - width, if (y < height - 1) at + width]) {
          if (groups[next] != 0 || !belongs(sure[next])) continue;
          groups[next] = id;
          cells.add(next);
        }
      }
      sizes.add(cells.length);
      found(id, cells, edge);
    }
  }

  final parts = <List<int>>[];
  walk((s) => s > 0.08, (_, cells, _) => parts.add(cells));
  if (parts.isEmpty) return;
  final most = parts.map((p) => p.length).reduce(math.max);
  for (final part in parts) {
    if (part.length > most * 0.12) continue;
    for (final i in part) {
      sure[i] = 0;
    }
  }
  walk((s) => s < 0.6, (_, cells, atEdge) {
    if (atEdge || cells.length > sure.length * 0.002) return;
    for (final i in cells) {
      sure[i] = 1;
    }
  });
}

/// Makes the edges of a small [mask] as sharp as those in the photo: close to each
/// place, how much of the person there is follows from how light the photo is.
Float32List _sharpen(Uint8List photo, int width, int height, Float32List mask, int maskWidth, int maskHeight) {
  final light = Float32List(mask.length), count = Float32List(mask.length);
  for (var y = 0; y < height; y++) {
    final row = (y * maskHeight ~/ height) * maskWidth;
    for (var x = 0; x < width; x++) {
      final at = row + x * maskWidth ~/ width, p = (y * width + x) * 4;
      light[at] += photo[p] * 0.299 + photo[p + 1] * 0.587 + photo[p + 2] * 0.114;
      count[at]++;
    }
  }
  for (var i = 0; i < light.length; i++) {
    light[i] /= math.max(1, count[i]) * 255;
  }
  Float32List mean(double Function(int i) of) {
    final values = Float32List(mask.length);
    for (var i = 0; i < values.length; i++) {
      values[i] = of(i);
    }
    return _blur(values, maskWidth, maskHeight, 3);
  }

  final i1 = mean((i) => light[i]), p1 = mean((i) => mask[i]);
  final ii = mean((i) => light[i] * light[i]), ip = mean((i) => light[i] * mask[i]);
  final a = Float32List(mask.length), b = Float32List(mask.length);
  for (var i = 0; i < a.length; i++) {
    a[i] = (ip[i] - i1[i] * p1[i]) / (ii[i] - i1[i] * i1[i] + 0.0012);
    b[i] = p1[i] - a[i] * i1[i];
  }
  final a1 = _blur(a, maskWidth, maskHeight, 2), b1 = _blur(b, maskWidth, maskHeight, 2);
  final out = Float32List(width * height);
  for (var y = 0; y < height; y++) {
    final v = (y + 0.5) / height;
    for (var x = 0; x < width; x++) {
      final u = (x + 0.5) / width, i = y * width + x, p = i * 4;
      final own = _sample(mask, maskWidth, maskHeight, u, v);
      if (own < 0.004 || own > 0.996) {
        out[i] = own < 0.5 ? 0 : 1;
        continue;
      }
      final here = (photo[p] * 0.299 + photo[p + 1] * 0.587 + photo[p + 2] * 0.114) / 255;
      final sharp = _sample(a1, maskWidth, maskHeight, u, v) * here + _sample(b1, maskWidth, maskHeight, u, v);
      // Only between, so that nothing far from the edge changes.
      final edge = 1 - (own * 2 - 1).abs();
      out[i] = (own + (sharp - own) * _smooth(0.0, 0.35, edge)).clamp(0.0, 1.0);
    }
  }
  return out;
}

/// The person in a photo, with nothing left of the background in the hair.
/// [sure] says for each pixel of a small picture of it how much of the person is
/// there, from 0 to 1. Null if there is hardly anybody.
Cut? cutPerson(Uint8List photo, int width, int height, List<double> sure, int sureWidth, int sureHeight) {
  final small = Float32List.fromList(sure);
  _keepPerson(small, sureWidth, sureHeight);
  var there = 0;
  for (final s in small) {
    if (s > 0.55) there++;
  }
  if (there < small.length * 0.03) return null;
  final mask = _sharpen(photo, width, height, small, sureWidth, sureHeight);

  // The colors of the person and of what is behind, in cells of some pixels.
  final cell = math.max(2, (math.max(width, height) / 200).round());
  final cellsX = (width / cell).ceil(), cellsY = (height / cell).ceil();
  final person = _Spread(cellsX, cellsY), behind = _Spread(cellsX, cellsY);
  for (var y = 0; y < height; y++) {
    final row = (y ~/ cell) * cellsX;
    for (var x = 0; x < width; x++) {
      final i = y * width + x, m = mask[i];
      if (m > 0.98) {
        person.add(row + x ~/ cell, photo[i * 4], photo[i * 4 + 1], photo[i * 4 + 2]);
      } else if (m < 0.02) {
        behind.add(row + x ~/ cell, photo[i * 4], photo[i * 4 + 1], photo[i * 4 + 2]);
      }
    }
  }
  final full = (cell * cell).toDouble();
  person.fill(full);
  behind.fill(full);

  final out = Uint8List(width * height * 4);
  final f = Float64List(3), b = Float64List(3);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final i = y * width + x, p = i * 4;
      // Neither a haze around the person, nor a person one can look through.
      final alpha = _smooth(0.04, 0.96, mask[i]);
      if (alpha <= 0.004) continue;
      var (red, green, blue) = (photo[p].toDouble(), photo[p + 1].toDouble(), photo[p + 2].toDouble());
      if (alpha < 0.995) {
        final cx = (x + 0.5) / cell - 0.5, cy = (y + 0.5) / cell - 0.5;
        person.at(cx, cy, f);
        behind.at(cx, cy, b);
        if (f[0] >= 0 && b[0] >= 0) {
          // What is left of the background is taken out of the color.
          double own(double color, double back, double front) {
            final clean = ((color - (1 - alpha) * back) / alpha).clamp(0.0, 255.0);
            final t = _smooth(0.15, 0.6, alpha);
            return front + (clean - front) * t;
          }

          red = own(red, b[0], f[0]);
          green = own(green, b[1], f[1]);
          blue = own(blue, b[2], f[2]);
        }
      }
      out[p] = red.round();
      out[p + 1] = green.round();
      out[p + 2] = blue.round();
      out[p + 3] = (alpha * 255).round();
    }
  }
  return (rgba: out, width: width, height: height);
}

/// Where the head is in a photo: the chin, the height from the chin to the top
/// of the head, and how far it leans, in radians.
typedef HeadPlace = ({double chinX, double chinY, double size, double lean});

/// What each place of a square around the head is, by another model: how sure it is
/// of each [Part], from 0 to 1. The square starts at [left] and [top] of the photo.
typedef PartsMask = ({List<double> sure, int side, double left, double top, double size});

/// In the order of the model.
enum Part { behind, hair, body, face, clothes, other }

/// How wide the neck and the shoulders are, and how far below the chin the clothes
/// start, in heads. 0 for what is hidden or outside of the photo.
typedef BodyShape = ({double neck, double shoulders, double neckline});

/// Only the head and the neck of a [person], to put other clothes below it. What
/// was worn goes away, long hair stays, and skin fills the neckline.
(Cut, BodyShape) keepHead(Cut person, HeadPlace head, PartsMask parts) {
  final (:rgba, :width, :height) = person;
  final cos = math.cos(head.lean), sin = math.sin(head.lean);
  (double, double) headAt(int x, int y) {
    final dx = x - head.chinX, dy = y - head.chinY;
    return ((dx * cos + dy * sin) / head.size, (dy * cos - dx * sin) / head.size);
  }

  // Next to the edge of a person, the model is hardly sure of anything. There it
  // is what the person is a bit further in.
  final side = parts.side, count = Part.values.length;
  final own = [
    for (var c = 1; c < count; c++)
      _blur(Float32List.fromList([for (var i = 0; i < side * side; i++) parts.sure[i * count + c]]), side, side, 2),
  ];
  for (var i = 0; i < side * side; i++) {
    final all = own.fold(0.0, (sum, layer) => sum + layer[i]);
    for (final layer in own) {
      layer[i] = all < 0.001 ? 0 : layer[i] / all;
    }
  }

  /// How much of a pixel of the person each [Part] is.
  final found = Float64List(count);
  void partsAt(int x, int y) {
    final u = (x + 0.5 - parts.left) / parts.size, v = (y + 0.5 - parts.top) / parts.size;
    for (var c = 1; c < count; c++) {
      found[c] = _sample(own[c - 1], side, side, u, v);
    }
  }

  // The skin of the neck, going on below the clothes.
  final cell = math.max(2, (head.size / 60).round());
  final skin = _Spread((width / cell).ceil(), (height / cell).ceil());
  final all = [<int>[], <int>[], <int>[]];
  for (var y = math.max(0, (head.chinY - head.size * 0.3).round()); y < math.min(height, head.chinY + head.size); y++) {
    for (var x = math.max(0, (head.chinX - head.size * 0.5).round()); x < math.min(width, head.chinX + head.size * 0.5); x++) {
      final p = (y * width + x) * 4;
      if (rgba[p + 3] < 250) continue;
      final (hx, hy) = headAt(x, y);
      if (hy < 0.04 && hx.abs() > 0.2) continue;
      partsAt(x, y);
      if (found[Part.body.index] < 0.9) continue;
      skin.add((y ~/ cell) * skin.width + x ~/ cell, rgba[p], rgba[p + 1], rgba[p + 2]);
      if ((x + y) % 3 != 0) continue;
      for (var c = 0; c < 3; c++) {
        all[c].add(rgba[p + c]);
      }
    }
  }
  final sees = all[0].length > 40;
  if (!sees) {
    // The neck is hidden: the cheeks, a little darker.
    for (var i = 0; i < 400; i++) {
      final hx = (-0.2 + 0.4 * (i % 20) / 19) * head.size, hy = (-0.40 + 0.12 * (i ~/ 20) / 19) * head.size;
      final x = (head.chinX + hx * cos - hy * sin).round(), y = (head.chinY + hx * sin + hy * cos).round();
      if (x < 0 || y < 0 || x >= width || y >= height) continue;
      for (var c = 0; c < 3; c++) {
        all[c].add(rgba[(y * width + x) * 4 + c]);
      }
    }
  }
  final neck = all[0].isEmpty
      ? const [165.0, 125.0, 104.0]
      : [for (final c in all) (c..sort())[c.length ~/ 2] * (sees ? 1.0 : 0.84)];
  skin.fill((cell * cell).toDouble(), const [2, 5, 12, 30]);

  // How wide things are at some heights below the chin.
  double across(double hy, bool Function(int p, int x, int y) belongs) {
    double way(int to) {
      var last = 0.0, missed = 0;
      for (var hx = 0.0; hx < 1.6; hx += 0.01) {
        final sx = hx * to * head.size, sy = hy * head.size;
        final x = (head.chinX + sx * cos - sy * sin).round(), y = (head.chinY + sx * sin + sy * cos).round();
        if (x < 0 || y < 0 || x >= width || y >= height || !belongs((y * width + x) * 4, x, y)) {
          if (++missed > 4) break;
          continue;
        }
        missed = 0;
        last = hx;
      }
      return last;
    }

    return way(-1) + way(1);
  }

  double middle(List<double> v) => (v..sort())[v.length ~/ 2];
  bool isSkin(int p, int x, int y) {
    if (rgba[p + 3] < 128) return false;
    partsAt(x, y);
    return found[Part.body.index] + found[Part.face.index] > 0.5;
  }

  final necks = [for (var hy = 0.06; hy < 0.24; hy += 0.02) across(hy, isSkin)];
  final wide = [for (var hy = 0.5; hy < 0.8; hy += 0.05) across(hy, (p, _, _) => rgba[p + 3] > 128)];
  var neckline = 0.0;
  for (final (i, wide) in necks.indexed) {
    if (wide > 0.12) neckline = 0.08 + i * 0.02;
  }
  final necksSeen = [for (final n in necks) if (n > 0.28) n];
  final shape = (neck: necksSeen.isEmpty ? 0.0 : middle(necksSeen), shoulders: middle(wide), neckline: neckline);

  // Half of the neck, which goes on behind the jaw: a collar may have hidden it.
  final half = shape.neck == 0 ? 0.2 : (shape.neck / 2).clamp(0.17, 0.26);
  final under = Float64List(3), out = Uint8List(rgba.length);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final (hx, hy) = headAt(x, y);
      if (hy > 1.25) continue;
      final p = (y * width + x) * 4, beside = hx.abs(), alpha = rgba[p + 3] / 255;
      // Nobody wears a shirt up there.
      if (hy < -0.55) {
        out.setRange(p, p + 4, rgba, p);
        continue;
      }

      var own = 0.0;
      if (alpha > 0) {
        partsAt(x, y);
        final hair = found[Part.hair.index], bare = found[Part.face.index] + found[Part.body.index];
        final low = _smooth(-0.1, 0.05, hy);
        // Beside the neck only hair stays, and below it the skin ends too.
        final edge = half + 0.04 + math.max(0, hy - 0.10) * 0.35;
        final near = (1 - _smooth(edge - 0.03, edge + 0.01, beside)) * (1 - _smooth(0.55, 0.75, hy));
        final rest = bare + found[Part.other.index] * (1 - low);
        own = alpha * _smooth(0.45 + 0.2 * low, 0.7 + 0.2 * low, hair + rest * (1 - low * (1 - near))) * (1 - _smooth(1.0, 1.25, hy));
      }
      final wide = half + math.max(0, math.min(hy, 0.5) - 0.12) * 0.55;
      final skinHere = _smooth(-0.2, -0.12, hy) * (1 - _smooth(wide - 0.02, wide + 0.01, beside)) * (1 - _smooth(0.85, 0.95, hy));
      final full = own + skinHere * (1 - own);
      if (full < 0.004) continue;
      if (own > 0.995) {
        out.setRange(p, p + 4, rgba, p);
        continue;
      }
      skin.at((x + 0.5) / cell - 0.5, (y + 0.5) / cell - 0.5, under);
      final fill = under[0] < 0 ? neck : under;
      // Darker at its sides, and in the shadow of the chin.
      final dark = (1 - 0.12 * _smooth(half * 0.6, half * 1.4, beside)) * (sees ? 1 : 1 - 0.14 * (1 - _smooth(0.0, 0.22, hy)));
      for (var c = 0; c < 3; c++) {
        out[p + c] = ((rgba[p + c] * own + fill[c] * dark * (full - own)) / full).round().clamp(0, 255);
      }
      out[p + 3] = (full * 255).round().clamp(0, 255);
    }
  }
  return ((rgba: out, width: width, height: height), shape);
}

/// Where the person's head ends at the top, in pixels: hair makes it higher than
/// the face alone says. Null if nothing is above [chinX].
int? topOf(Cut person, double chinX, double reach) {
  final from = math.max(0, (chinX - reach).round()), to = math.min(person.width - 1, (chinX + reach).round());
  for (var y = 0; y < person.height; y++) {
    var seen = 0;
    for (var x = from; x <= to; x += 2) {
      if (person.rgba[(y * person.width + x) * 4 + 3] > 150) seen++;
    }
    if (seen * 2 > reach * 0.2) return y;
  }
  return null;
}

/// The colors of a cut-out person without anything see-through. Where nobody is, the
/// [photo] itself is seen, so that a brush can bring it back.
Uint8List solidColors(Uint8List person, Uint8List photo) {
  final out = Uint8List(person.length);
  for (var p = 0; p < out.length; p += 4) {
    // Of what is hardly there, the color isn't known well enough.
    final from = person[p + 3] > 12 ? person : photo;
    out[p] = from[p];
    out[p + 1] = from[p + 1];
    out[p + 2] = from[p + 2];
    out[p + 3] = 255;
  }
  return out;
}

/// Flutter wants colors that are already as dark as they are see-through.
Uint8List premultiplied(Uint8List rgba) {
  final out = Uint8List(rgba.length);
  for (var p = 0; p < rgba.length; p += 4) {
    final a = rgba[p + 3];
    out[p] = (rgba[p] * a + 127) ~/ 255;
    out[p + 1] = (rgba[p + 1] * a + 127) ~/ 255;
    out[p + 2] = (rgba[p + 2] * a + 127) ~/ 255;
    out[p + 3] = a;
  }
  return out;
}
