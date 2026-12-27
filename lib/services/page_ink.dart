import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'image_ops.dart';

/// A straight line that was drawn or printed, in points from the top left.
class Rule {
  const Rule(this.start, this.end, this.at, this.thickness, [this.solid = 1]);

  /// Along the line: from left to right, or from top to bottom.
  final double start, end;

  /// Its place across: how far down, or how far to the right.
  final double at, thickness;

  /// How much of it is really drawn, up to 1.
  final double solid;

  double get length => end - start;
}

/// A rectangle in points from the top left.
typedef Box = ({double left, double top, double right, double bottom});

double overlap(Box a, Box b) =>
    max(0, min(a.right, b.right) - max(a.left, b.left)) * max(0, min(a.bottom, b.bottom) - max(a.top, b.top));

double areaOf(Box a) => (a.right - a.left) * (a.bottom - a.top);

/// Ink that belongs together: where it is, and how many square points of it.
class InkPart {
  const InkPart(this.ids, this.box, this.ink);

  final Set<int> ids;
  final Box box;
  final double ink;

  double get fill => ink / areaOf(box);

  InkPart operator +(InkPart other) => InkPart(
        {...ids, ...other.ids},
        (
          left: min(box.left, other.box.left),
          top: min(box.top, other.box.top),
          right: max(box.right, other.box.right),
          bottom: max(box.bottom, other.box.bottom),
        ),
        ink + other.ink,
      );
}

/// What a page looks like without its shadows, upright and straight: how dark
/// every spot is compared with the paper around it. Places are in points of the
/// paper it goes on.
class PageInk {
  PageInk._(this._source, this._cos, this._sin, this._turn, this._scale, this.width, this.height)
      : _w = max(1, (width * dots).round()),
        _h = max(1, (height * dots).round()) {
    _findPaper();
    _measure();
  }

  /// Makes the page [width] points wide after [rotation], in degrees, and turns
  /// it by [tilt] more, in radians, to make its lines straight.
  factory PageInk(Pixels source, {required double width, required int rotation, required double tilt}) {
    final sideways = rotation == 90 || rotation == 270;
    final across = sideways ? source.height : source.width, down = sideways ? source.width : source.height;
    return PageInk._(source, cos(tilt), sin(tilt), rotation, across / width, width, down / across * width);
  }

  /// Spots per point: 180 per inch.
  static const dots = 2.5;

  final Pixels _source;
  final double _cos, _sin, _scale;
  final int _turn;

  /// The size of the page in points.
  final double width, height;
  final int _w, _h;

  /// From 0 for paper to 255 for black. Colors count as dark too.
  late final Uint8List _dark = Uint8List(_w * _h);

  static const _ink = 72, _block = 24;
  late final int _across = (_w / _block).ceil(), _down = (_h / _block).ceil();

  /// How light the paper is in each block, for red, green and blue.
  late final List<Float32List> _paper = [for (var c = 0; c < 3; c++) Float32List(_across * _down)];

  /// Where a place on this page is in the source, as a byte offset.
  int _from(double x, double y) {
    // Turned back around the middle of the page.
    final dx = x - _w / 2, dy = y - _h / 2;
    final ux = (dx * _cos - dy * _sin + _w / 2) / dots * _scale, uy = (dx * _sin + dy * _cos + _h / 2) / dots * _scale;
    final w = _source.width, h = _source.height;
    final (sx, sy) = switch (_turn) {
      90 => (uy, h - 1 - ux),
      180 => (w - 1 - ux, h - 1 - uy),
      270 => (w - 1 - uy, ux),
      _ => (ux, uy),
    };
    final ix = sx < 0 ? 0 : sx >= w ? w - 1 : sx.toInt(), iy = sy < 0 ? 0 : sy >= h ? h - 1 : sy.toInt();
    return (iy * w + ix) * 4;
  }

  /// The place on this page of a spot on the picture, with both from 0 to 1
  /// before it was rotated.
  Point<double> place(double x, double y) {
    final (ux, uy) = switch (_turn) {
      90 => (1 - y, x),
      180 => (1 - x, 1 - y),
      270 => (y, 1 - x),
      _ => (x, y),
    };
    final dx = (ux - 0.5) * width, dy = (uy - 0.5) * height;
    return Point(dx * _cos + dy * _sin + width / 2, dy * _cos - dx * _sin + height / 2);
  }

  void _findPaper() {
    final rgba = _source.rgba;
    final light = [for (var c = 0; c < 3; c++) Float32List(_across * _down)];
    final counts = Int32List(256);
    for (var by = 0; by < _down; by++) {
      for (var bx = 0; bx < _across; bx++) {
        final spots = <int>[
          for (var y = by * _block + 2; y < (by + 1) * _block; y += 5)
            for (var x = bx * _block + 2; x < (bx + 1) * _block; x += 5) _from(x.toDouble(), y.toDouble()),
        ];
        for (var c = 0; c < 3; c++) {
          counts.fillRange(0, 256, 0);
          for (final at in spots) {
            counts[rgba.getUint8(at + c)]++;
          }
          // A little below the lightest, which can be noise.
          var left = spots.length ~/ 6, value = 255;
          while (value > 0 && (left -= counts[value]) >= 0) {
            value--;
          }
          light[c][by * _across + bx] = value.toDouble();
        }
      }
    }
    // Paper is light for some distance around, while a logo or a photo is not.
    const reach = 6;
    for (var c = 0; c < 3; c++) {
      final rows = Float32List(light[c].length), sorted = Float32List.fromList(light[c])..sort();
      final least = sorted[(sorted.length * 0.9).toInt()] * 0.5;
      for (var y = 0; y < _down; y++) {
        for (var x = 0; x < _across; x++) {
          var most = least;
          for (var i = max(0, x - reach); i <= min(_across - 1, x + reach); i++) {
            most = max(most, light[c][y * _across + i]);
          }
          rows[y * _across + x] = most;
        }
      }
      final high = Float32List(rows.length);
      for (var y = 0; y < _down; y++) {
        for (var x = 0; x < _across; x++) {
          var most = least;
          for (var i = max(0, y - reach); i <= min(_down - 1, y + reach); i++) {
            most = max(most, rows[i * _across + x]);
          }
          high[y * _across + x] = most;
        }
      }
      // The light changes slowly, and the paper itself is mostly what is seen.
      for (var y = 0; y < _down; y++) {
        for (var x = 0; x < _across; x++) {
          final here = light[c][y * _across + x], most = high[y * _across + x];
          _paper[c][y * _across + x] = max(1, here > most * 0.86 ? here : most * 0.93);
        }
      }
    }
  }

  void _measure() {
    final rgba = _source.rgba;
    for (var y = 0, o = 0; y < _h; y++) {
      final row = (y ~/ _block) * _across;
      for (var x = 0; x < _w; x++, o++) {
        final at = _from(x.toDouble(), y.toDouble()), block = row + x ~/ _block;
        final r = rgba.getUint8(at) / _paper[0][block];
        final g = rgba.getUint8(at + 1) / _paper[1][block];
        final b = rgba.getUint8(at + 2) / _paper[2][block];
        final least = r < g ? (r < b ? r : b) : (g < b ? g : b);
        _dark[o] = least >= 1 ? 0 : (255 - least * 255).toInt();
      }
    }
  }

  int _x(double points) => (points * dots).round().clamp(0, _w);
  int _y(double points) => (points * dots).round().clamp(0, _h);

  // ---------------------------------------------------------------- Letters

  /// The part of [box] with ink in it, or null if it is empty.
  Box? inkIn(Box box) {
    final left = _x(box.left), right = _x(box.right), top = _y(box.top), bottom = _y(box.bottom);
    var (l, t, r, b) = (right, bottom, left - 1, top - 1);
    for (var y = top; y < bottom; y++) {
      for (var x = left, o = y * _w + left; x < right; x++, o++) {
        if (_dark[o] < _ink) continue;
        if (x < l) l = x;
        if (x > r) r = x;
        if (y < t) t = y;
        if (y > b) b = y;
      }
    }
    return r < l ? null : (left: l / dots, top: t / dots, right: (r + 1) / dots, bottom: (b + 1) / dots);
  }

  /// The line the letters in [boxes] stand on: where most of them end.
  double? baseline(Iterable<Box> boxes) {
    final ends = <int, int>{};
    for (final box in boxes) {
      final top = _y(box.top), bottom = _y(box.bottom);
      for (var x = _x(box.left); x < _x(box.right); x++) {
        for (var y = bottom - 1; y >= top; y--) {
          if (_dark[y * _w + x] < _ink) continue;
          ends[y] = (ends[y] ?? 0) + 1;
          break;
        }
      }
    }
    if (ends.isEmpty) return null;
    int around(int y) => (ends[y - 1] ?? 0) + (ends[y] ?? 0) + (ends[y + 1] ?? 0);
    final most = ends.keys.reduce((a, b) => around(b) > around(a) ? b : a);
    var sum = 0, count = 0;
    for (var y = most - 1; y <= most + 1; y++) {
      sum += y * (ends[y] ?? 0);
      count += ends[y] ?? 0;
    }
    // Blurred edges make it a little lower than it is.
    return (sum / count + 1) / dots - 0.15;
  }

  /// How wide the strokes of the letters are, in points.
  double strokeIn(Box box) {
    final left = _x(box.left), right = _x(box.right);
    var mass = 0, strokes = 0;
    for (var y = _y(box.top); y < _y(box.bottom); y++) {
      var on = false;
      for (var x = left, o = y * _w + left; x < right; x++, o++) {
        final dark = _dark[o];
        mass += dark;
        if (on ? dark < _ink : dark >= _ink) {
          on = !on;
          if (on) strokes++;
        }
      }
    }
    return strokes == 0 ? 0 : mass / 230 / strokes / dots;
  }

  /// Whether the letters lean to the right. Upright strokes are sharpest when
  /// seen from the angle they were made at.
  bool leans(Iterable<Box> boxes, {bool sure = false}) => leaning(boxes) > (sure ? 1.05 : 1);

  /// How much sharper they are when seen from the right than from above.
  double leaning(Iterable<Box> boxes) {
    double sharpness(double slant) {
      var sum = 0.0;
      for (final box in boxes) {
        final left = _x(box.left), right = _x(box.right), top = _y(box.top), bottom = _y(box.bottom);
        final reach = ((bottom - top) * slant).ceil();
        final columns = Float64List(right - left + reach + 1);
        for (var y = top; y < bottom; y++) {
          final shift = ((y - top) * slant).round();
          for (var x = left, o = y * _w + left; x < right; x++, o++) {
            columns[x - left + shift] += _dark[o];
          }
        }
        for (final c in columns) {
          sum += c * c;
        }
      }
      return sum;
    }

    return max(sharpness(0.2), sharpness(0.27)) / max(1, max(sharpness(0), sharpness(0.05)));
  }

  /// The color of the letters, with each part from 0 to 1. Null without letters.
  (double, double, double)? colorIn(Box box) {
    var most = 0;
    for (var y = _y(box.top); y < _y(box.bottom); y++) {
      for (var x = _x(box.left), o = y * _w + x; x < _x(box.right); x++, o++) {
        most = max(most, _dark[o]);
      }
    }
    if (most < _ink) return null;
    // Only the middle of the strokes, because their edges are mixed with paper.
    final red = <double>[], green = <double>[], blue = <double>[];
    for (var y = _y(box.top); y < _y(box.bottom); y++) {
      for (var x = _x(box.left), o = y * _w + x; x < _x(box.right); x++, o++) {
        if (_dark[o] < most * 0.8) continue;
        red.add(_part(0, x, y));
        green.add(_part(1, x, y));
        blue.add(_part(2, x, y));
      }
    }
    double middle(List<double> v) => (v..sort())[v.length ~/ 2];
    return (middle(red), middle(green), middle(blue));
  }

  /// How light a spot is compared with the paper, from 0 to 1.
  double _part(int c, int x, int y) =>
      min(1, _source.rgba.getUint8(_from(x.toDouble(), y.toDouble()) + c) / _lights[c][(y ~/ _step) * _cellsAcross + x ~/ _step]);

  /// The light on each square of two points. It changes slowly.
  late final List<Float32List> _lights = [
    for (var c = 0; c < 3; c++)
      Float32List.fromList([
        for (var y = 0; y < _cellsDown; y++)
          for (var x = 0; x < _cellsAcross; x++) _light(c, (x + 0.5) / _cellsAcross, (y + 0.5) / _cellsDown),
      ]),
  ];

  /// The color of the paper itself as 0xRRGGBB, or null if it is white.
  late final int? tint = () {
    final parts = [for (var c = 0; c < 3; c++) _light(c, 0.5, 0.5)], most = parts.reduce(max);
    // Paper looks a little yellow in most light.
    if (most - parts.reduce(min) < most * 0.13) return null;
    return _color((parts[0] / most, parts[1] / most, parts[2] / most));
  }();

  static int _color((double, double, double) parts) {
    int part(double v) => (v * 255).round().clamp(0, 255);
    return part(parts.$1) << 16 | part(parts.$2) << 8 | part(parts.$3);
  }

  /// [parts] as 0xRRGGBB, on the paper they are printed on.
  int onPaper((double, double, double) parts) {
    final paper = tint;
    if (paper == null) return _color(parts);
    return _color((parts.$1 * (paper >> 16) / 255, parts.$2 * (paper >> 8 & 255) / 255, parts.$3 * (paper & 255) / 255));
  }

  /// Looks at letters on a colored ground, such as white ones on blue, as if
  /// they were on paper. Returns false if they are on paper, or on a picture.
  bool lift(Box box) {
    final h = box.bottom - box.top, away = h * 0.14;
    final left = _x(box.left - away), right = _x(box.right + away) - 1;
    final top = _y(box.top - away), bottom = _y(box.bottom + away) - 1;
    if (right <= left || bottom <= top) return false;
    final spots = [
      for (var x = left; x <= right; x += 2) ...[(x, top), (x, bottom)],
      for (var y = top; y <= bottom; y += 2) ...[(left, y), (right, y)],
    ];
    final ground = <double>[];
    for (var c = 0; c < 3; c++) {
      final values = [for (final (x, y) in spots) _part(c, x, y)]..sort();
      ground.add(values[values.length ~/ 2]);
      if (values[(values.length * 0.8).toInt()] - values[values.length ~/ 5] > 0.16) return false;
    }
    if (ground.reduce(min) > 0.93) return false;
    // Pictures keep light sharper than color, so light is better to measure.
    double light(double Function(int c) part) => part(0) * 0.3 + part(1) * 0.59 + part(2) * 0.11;
    final base = light((c) => ground[c]), wide = right - left + 1;
    final lift = Float32List(wide * (bottom - top + 1));
    var most = 0.0, lighter = false;
    for (var y = top, i = 0; y <= bottom; y++) {
      for (var x = left; x <= right; x++, i++) {
        final more = light((c) => _part(c, x, y)) - base;
        lift[i] = more.abs();
        if (lift[i] <= most) continue;
        most = lift[i];
        lighter = more > 0;
      }
    }
    if (most < 0.12) return false;
    // White letters on this ground, or black ones, are as dark as can be.
    most = max(most, lighter ? 1 - base : base);
    for (var y = top, i = 0; y <= bottom; y++) {
      for (var x = left, o = y * _w + left; x <= right; x++, o++, i++) {
        if (_taken[o] == 0) _dark[o] = lift[i] < 0.05 ? 0 : (lift[i] / most * 255).toInt();
      }
    }
    return true;
  }

  /// The color behind the letters in [box] as 0xRRGGBB, or null if it is paper.
  int? shadeOf(Box box) {
    final left = _x(box.left + 1.5), right = _x(box.right - 1.5), top = _y(box.top + 1.5), bottom = _y(box.bottom - 1.5);
    if (right - left < 6 || bottom - top < 6) return null;
    final parts = <double>[];
    for (var c = 0; c < 3; c++) {
      final values = [
        for (var y = top; y < bottom; y += 3)
          for (var x = left; x < right; x += 3) _part(c, x, y),
      ]..sort();
      parts.add(values[values.length ~/ 2]);
    }
    return parts.reduce(min) > 0.95 ? null : onPaper((parts[0], parts[1], parts[2]));
  }

  /// White paper at a place, as if the light changed slowly over the page.
  double _light(int c, double x, double y) {
    final k = _curves[c];
    return max(1, k[0] + k[1] * x + k[2] * y + k[3] * x * x + k[4] * y * y + k[5] * x * y);
  }

  late final List<Float64List> _curves = [for (var c = 0; c < 3; c++) _curve(_paper[c])];

  /// The curved surface through the lightest blocks.
  Float64List _curve(Float32List paper) {
    var use = [for (var i = 0; i < paper.length; i++) i];
    final sorted = [...paper]..sort();
    var fit = Float64List(6)..[0] = sorted[(sorted.length * 0.8).toInt()];
    List<double> terms(int i) {
      final x = (i % _across + 0.5) / _across, y = (i ~/ _across + 0.5) / _down;
      return [1, x, y, x * x, y * y, x * y];
    }

    final all = [for (var i = 0; i < paper.length; i++) terms(i)];
    double at(int i) {
      var sum = 0.0;
      for (var k = 0; k < 6; k++) {
        sum += fit[k] * all[i][k];
      }
      return sum;
    }

    for (var round = 0; round < 8; round++) {
      // Blocks with ink or a colored ground are darker than those around them.
      use = [for (var i = 0; i < paper.length; i++) if (paper[i] > at(i) * (round < 4 ? 0.985 : 0.97)) i];
      if (use.length < max(12, paper.length ~/ 10)) break;
      final m = [for (var r = 0; r < 6; r++) Float64List(7)];
      for (final i in use) {
        final t = all[i];
        for (var r = 0; r < 6; r++) {
          for (var c = 0; c < 6; c++) {
            m[r][c] += t[r] * t[c];
          }
          m[r][6] += t[r] * paper[i];
        }
      }
      for (var r = 0; r < 6; r++) {
        // Keeps it flat where there is nothing to go by.
        if (r > 0) m[r][r] += use.length * 0.002;
      }
      final next = _solve(m);
      if (next == null) break;
      fit = next;
    }
    return fit;
  }

  static Float64List? _solve(List<Float64List> m) {
    final n = m.length;
    for (var i = 0; i < n; i++) {
      var best = i;
      for (var r = i + 1; r < n; r++) {
        if (m[r][i].abs() > m[best][i].abs()) best = r;
      }
      if (m[best][i].abs() < 1e-9) return null;
      final row = m[i];
      m[i] = m[best];
      m[best] = row;
      for (var r = 0; r < n; r++) {
        if (r == i) continue;
        final part = m[r][i] / m[i][i];
        for (var c = i; c <= n; c++) {
          m[r][c] -= part * m[i][c];
        }
      }
    }
    return Float64List.fromList([for (var i = 0; i < n; i++) m[i][n] / m[i][i]]);
  }

  // ------------------------------------------------------------- Lines drawn

  /// Straight lines from left to right, and from top to bottom.
  late final List<Rule> across = _rules(true, 15);
  late final List<Rule> down = _rules(false, 13);

  List<Rule> _rules(bool across, double least) {
    final length = across ? _w : _h, count = across ? _h : _w, need = (least * dots).round();
    // Runs of dark spots that touch, on the same row or the next, are one line.
    final open = <_Run>[], done = <_Run>[];
    for (var at = 0; at < count; at++) {
      final found = <(int, int, int, int)>[];
      var start = -1, last = -1, sum = 0, drawn = 0;
      void end() {
        if (start >= 0 && last - start >= need ~/ 2) found.add((start, last + 1, sum, drawn));
        start = -1;
        sum = 0;
        drawn = 0;
      }

      for (var i = 0; i < length; i++) {
        final dark = _dark[across ? at * _w + i : i * _w + at];
        if (dark > 56) {
          if (start < 0) start = i;
          last = i;
          sum += dark;
          drawn++;
        } else if (start >= 0 && i - last > 2) {
          end();
        }
      }
      end();
      for (final (from, to, mass, drawn) in found) {
        final part = drawn / (to - from);
        final touching = [for (final r in open) if (r.start <= to + 6 && r.end >= from - 6) r];
        if (touching.isEmpty) {
          open.add(_Run(from, to, at, mass, part));
          continue;
        }
        final first = touching.first..add(from, to, at, mass, part);
        for (final other in touching.skip(1)) {
          first.join(other);
          open.remove(other);
        }
      }
      for (final r in [for (final r in open) if (at - r.last > 2) r]) {
        open.remove(r);
        done.add(r);
      }
    }
    done.addAll(open);
    return [
      for (final r in done)
        // Letters that stand close look like a line with holes.
        if (r.end - r.start >= need && r.solid > 0.95)
          // Thicker ones are bars, letters or parts of a picture.
          if (r.mass / 215 / (r.end - r.start) case final thick when thick < 4 * dots && r.last - r.first < 5.5 * dots)
            Rule(r.start / dots, r.end / dots, (r.first + r.last + 1) / 2 / dots, max(0.25, thick / dots), r.solid),
    ];
  }

  /// Puts lines together that were printed or scanned with holes in them. Strokes
  /// of letters must not be among them.
  List<Rule> whole(List<Rule> rules, {required bool across}) {
    final sorted = [...rules]..sort((a, b) => a.start.compareTo(b.start)), result = <Rule>[];
    for (final r in sorted) {
      final i = result.indexWhere((o) {
        final gap = r.start - o.end;
        return (o.at - r.at).abs() < 0.9 && gap > -2 && (gap < 5 || gap < 14 && _goesOn(o, r, across));
      });
      if (i < 0) {
        result.add(r);
        continue;
      }
      final o = result[i], all = o.length + r.length;
      result[i] = Rule(
        o.start,
        max(o.end, r.end),
        (o.at * o.length + r.at * r.length) / all,
        max(o.thickness, r.thickness),
      );
    }
    return result;
  }

  /// Whether the source has a line between two others. Those of one dot can fall
  /// between the spots that were measured.
  bool _goesOn(Rule a, Rule b, bool across) {
    var drawn = 0, count = 0;
    for (var along = a.end * dots; along < b.start * dots; along++) {
      count++;
      for (var off = -2.5; off <= 2.5; off += 0.4) {
        final at = (a.at + b.at) / 2 * dots - 0.5 + off;
        final (x, y) = across ? (along, at) : (at, along);
        if (x < 0 || y < 0 || x >= _w || y >= _h) continue;
        final from = _from(x, y), block = (y ~/ _block) * _across + x ~/ _block;
        if ([for (var c = 0; c < 3; c++) _source.rgba.getUint8(from + c) / _paper[c][block]].reduce(min) < 0.75) {
          drawn++;
          break;
        }
      }
    }
    return drawn > count * 0.85;
  }

  /// Where letters and drawn lines were taken away. Pictures under them are
  /// filled up with what is around the letters.
  late final Uint8List _taken = Uint8List(_w * _h);

  /// Takes the letters in [box] away.
  void take(Box box) {
    final left = _x(box.left), right = max(left, _x(box.right));
    for (var y = _y(box.top); y < _y(box.bottom); y++) {
      for (var x = left, o = y * _w + left; x < right; x++, o++) {
        if (_dark[o] >= 28) _taken[o] = 1;
        _dark[o] = 0;
      }
    }
  }

  /// Makes [box] empty, with everything in it.
  void clear(Box box) {
    final left = _x(box.left), right = max(left, _x(box.right));
    for (var y = _y(box.top); y < _y(box.bottom); y++) {
      _dark.fillRange(y * _w + left, y * _w + right, 0);
      _taken.fillRange(y * _w + left, y * _w + right, 2);
    }
  }

  // ---------------------------------------------------------------- Pictures

  static const _step = 5;
  late final int _cellsAcross = (_w / _step).ceil(), _cellsDown = (_h / _step).ceil();

  /// Which part each square of two points belongs to, or 0.
  late final Int32List _owner = Int32List(_cellsAcross * _cellsDown);
  int _parts = 0;

  /// Everything that is still there: logos, stamps, signatures, photos.
  List<InkPart> leftovers() {
    final ink = Int32List(_cellsAcross * _cellsDown);
    for (var y = 0, o = 0; y < _h; y++) {
      final row = (y ~/ _step) * _cellsAcross;
      for (var x = 0; x < _w; x++, o++) {
        if (_dark[o] >= 60) ink[row + x ~/ _step]++;
      }
    }
    // What is within four points belongs together.
    return _group(ink, least: 2, reach: 2);
  }

  /// Leaves out a part from [leftovers]. With [paper], what is there can still be
  /// a [faint] one.
  void drop(InkPart part, {required bool paper}) {
    for (var i = 0; i < _owner.length; i++) {
      if (part.ids.contains(_owner[i])) _owner[i] = paper ? 0 : -1;
    }
  }

  /// What is a little darker than paper, and was no part of the rest: a
  /// watermark, or a colored box behind text.
  List<InkPart> faint() {
    final cells = Int32List(_cellsAcross * _cellsDown), level = Float32List(cells.length);
    for (var cy = 0; cy < _cellsDown; cy++) {
      for (var cx = 0; cx < _cellsAcross; cx++) {
        final cell = cy * _cellsAcross + cx;
        if (_owner[cell] != 0) continue;
        var sum = 0.0, count = 0, letters = 0;
        // Every second dot is enough.
        for (var y = cy * _step; y < min(_h, (cy + 1) * _step); y += 2) {
          for (var x = cx * _step; x < min(_w, (cx + 1) * _step); x += 2) {
            if (_taken[y * _w + x] != 0) {
              letters++;
              continue;
            }
            sum += 1 - min(_part(0, x, y), min(_part(1, x, y), _part(2, x, y)));
            count++;
          }
        }
        // Next to letters, their blurred edges are dark too.
        level[cell] = letters > 0 || count == 0 ? -1 : sum / count;
        if (letters > 5 || count == 0) {
          cells[cell] = -1;
        } else if (sum / count > (letters > 0 ? 0.11 : 0.05)) {
          cells[cell] = 25;
        }
      }
    }
    // Squares full of letters are like the ones around them.
    for (var round = 0; round < 6; round++) {
      final known = Int32List.fromList(cells);
      for (var cell = 0; cell < cells.length; cell++) {
        if (known[cell] != -1) continue;
        final x = cell % _cellsAcross, y = cell ~/ _cellsAcross;
        var yes = 0, no = 0;
        for (final (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]) {
          if (nx < 0 || ny < 0 || nx >= _cellsAcross || ny >= _cellsDown) continue;
          final next = known[ny * _cellsAcross + nx];
          if (next > 0) yes++;
          if (next == 0) no++;
        }
        if (yes + no > 0) cells[cell] = yes > no ? 25 : 0;
      }
    }
    // The ground right around letters belongs to the part that is around it.
    return [
      for (final part in _group(cells, least: 1, reach: 1))
        if (!_inside(part) && _sharp(part, level)) part,
    ];
  }

  /// Whether a faint part ends suddenly. A shadow slowly gets lighter.
  bool _sharp(InkPart part, Float32List level) {
    final id = part.ids.single;
    var sum = 0.0, count = 0;
    for (var i = 0; i < _owner.length; i++) {
      if (_owner[i] != id || level[i] < 0) continue;
      final x = i % _cellsAcross;
      // Two squares away, because an edge can be in the middle of one.
      for (final next in [if (x > 1) i - 2, if (x < _cellsAcross - 2) i + 2, i - 2 * _cellsAcross, i + 2 * _cellsAcross]) {
        if (next < 0 || next >= _owner.length || _owner[next] != 0 || level[next] < 0) continue;
        sum += level[i] - level[next];
        count++;
      }
    }
    if (count > 0 && sum / count > 0.045) return true;
    drop(part, paper: false);
    return false;
  }

  /// Gives a part to the one that is around it, if there is one.
  bool _inside(InkPart part) {
    const size = _step / dots;
    final id = part.ids.single, beside = <int, int>{};
    final left = (part.box.left / size).round(), right = min(_cellsAcross, (part.box.right / size).round());
    final top = (part.box.top / size).round(), bottom = min(_cellsDown, (part.box.bottom / size).round());
    var edge = 0;
    for (var y = top; y < bottom; y++) {
      for (var x = left; x < right; x++) {
        if (_owner[y * _cellsAcross + x] != id) continue;
        for (final (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]) {
          final next = nx < 0 || ny < 0 || nx >= _cellsAcross || ny >= _cellsDown ? 0 : _owner[ny * _cellsAcross + nx];
          if (next == id) continue;
          edge++;
          if (next > 0) beside[next] = (beside[next] ?? 0) + 1;
        }
      }
    }
    if (beside.isEmpty) return false;
    final around = beside.keys.reduce((a, b) => beside[b]! > beside[a]! ? b : a);
    if (beside[around]! < edge * 0.5) return false;
    for (var y = top; y < bottom; y++) {
      for (var x = left; x < right; x++) {
        if (_owner[y * _cellsAcross + x] == id) _owner[y * _cellsAcross + x] = around;
      }
    }
    return true;
  }

  List<InkPart> _group(Int32List ink, {required int least, required int reach}) {
    final w = _cellsAcross, h = _cellsDown, found = <InkPart>[];
    for (var i = 0; i < ink.length; i++) {
      if (_owner[i] != 0 || ink[i] < least) continue;
      final id = ++_parts, todo = [i];
      _owner[i] = id;
      var (l, t, r, b, sum) = (w, h, 0, 0, 0);
      while (todo.isNotEmpty) {
        final at = todo.removeLast(), x = at % w, y = at ~/ w;
        l = min(l, x);
        r = max(r, x);
        t = min(t, y);
        b = max(b, y);
        sum += ink[at];
        for (var ny = max(0, y - reach); ny <= min(h - 1, y + reach); ny++) {
          for (var nx = max(0, x - reach); nx <= min(w - 1, x + reach); nx++) {
            final next = ny * w + nx;
            if (_owner[next] != 0 || ink[next] < least) continue;
            _owner[next] = id;
            todo.add(next);
          }
        }
      }
      const size = _step / dots;
      found.add(InkPart(
        {id},
        (left: l * size, top: t * size, right: min(width, (r + 1) * size), bottom: min(height, (b + 1) * size)),
        sum / dots / dots,
      ));
    }
    return found;
  }

  /// A JPEG of [part], without the letters over it and the parts beside it.
  /// Large ones get fewer dots.
  Uint8List cut(InkPart part) {
    final box = part.box, large = areaOf(box) > width * height * 0.3;
    // Up to about 220 dots per inch, which is what Word keeps too.
    final more = large ? 0.8 : 1.2;
    final w = max(1, ((box.right - box.left) * dots * more).round());
    final h = max(1, ((box.bottom - box.top) * dots * more).round());
    final red = Float32List(w * h), green = Float32List(w * h), blue = Float32List(w * h);
    var open = <int>[];
    final known = Uint8List(w * h)..fillRange(0, w * h, 1);
    bool mine(int sx, int sy) {
      final cx = sx ~/ _step, cy = sy ~/ _step;
      for (var y = max(0, cy - 1); y <= min(_cellsDown - 1, cy + 1); y++) {
        for (var x = max(0, cx - 1); x <= min(_cellsAcross - 1, cx + 1); x++) {
          if (part.ids.contains(_owner[y * _cellsAcross + x])) return true;
        }
      }
      return false;
    }

    for (var y = 0, o = 0; y < h; y++) {
      final sy = min(_h - 1, (box.top * dots + (y + 0.5) / more).toInt());
      for (var x = 0; x < w; x++, o++) {
        final sx = min(_w - 1, (box.left * dots + (x + 0.5) / more).toInt());
        red[o] = green[o] = blue[o] = 1;
        if (!mine(sx, sy)) continue;
        var letter = false;
        for (var ny = max(0, sy - 1); ny <= min(_h - 1, sy + 1) && !letter; ny++) {
          for (var nx = max(0, sx - 1); nx <= min(_w - 1, sx + 1); nx++) {
            if (_taken[ny * _w + nx] != 0) letter = true;
          }
        }
        if (letter) {
          known[o] = 0;
          open.add(o);
          continue;
        }
        red[o] = _clean(_part(0, sx, sy));
        green[o] = _clean(_part(1, sx, sy));
        blue[o] = _clean(_part(2, sx, sy));
      }
    }
    // From the edges of the letters inwards.
    for (var round = 0; round < 60 && open.isNotEmpty; round++) {
      final next = <int>[], filled = <int>[];
      for (final o in open) {
        final x = o % w, y = o ~/ w;
        var r = 0.0, g = 0.0, b = 0.0, n = 0;
        for (var ny = max(0, y - 1); ny <= min(h - 1, y + 1); ny++) {
          for (var nx = max(0, x - 1); nx <= min(w - 1, x + 1); nx++) {
            final at = ny * w + nx;
            if (known[at] == 0) continue;
            r += red[at];
            g += green[at];
            b += blue[at];
            n++;
          }
        }
        if (n == 0) {
          next.add(o);
          continue;
        }
        red[o] = r / n;
        green[o] = g / n;
        blue[o] = b / n;
        filled.add(o);
      }
      if (filled.isEmpty) break;
      for (final o in filled) {
        known[o] = 1;
      }
      open = next;
    }
    final paper = tint ?? 0xFFFFFF, image = img.Image(width: w, height: h);
    for (var o = 0; o < w * h; o++) {
      image.setPixelRgb(
        o % w,
        o ~/ w,
        (red[o] * (paper >> 16)).round(),
        (green[o] * (paper >> 8 & 255)).round(),
        (blue[o] * (paper & 255)).round(),
      );
    }
    return img.encodeJpg(image, quality: large ? 82 : 88);
  }

  /// Paper is white, without its spots.
  static double _clean(double part) => part > 0.965 ? 1 : part;

  /// Takes drawn lines away, so that only letters and pictures are left.
  void erase(Iterable<Rule> rules, {required bool across}) {
    for (final r in rules) {
      final reach = r.thickness / 2 + 1.2;
      final (left, right) = across ? (r.start - 1, r.end + 1) : (r.at - reach, r.at + reach);
      final (top, bottom) = across ? (r.at - reach, r.at + reach) : (r.start - 1, r.end + 1);
      for (var y = _y(top); y < _y(bottom); y++) {
        for (var o = y * _w + _x(left); o < y * _w + _x(right); o++) {
          if (_dark[o] >= 28) _taken[o] = 1;
          _dark[o] = 0;
        }
      }
    }
  }
}

class _Run {
  _Run(this.start, this.end, this.first, this.mass, this.solid) : last = first;

  int start, end, first, last, mass;
  double solid;

  void add(int from, int to, int at, int more, double part) {
    solid = max(solid, part);
    start = min(start, from);
    end = max(end, to);
    last = at;
    mass += more;
  }

  void join(_Run other) {
    start = min(start, other.start);
    end = max(end, other.end);
    first = min(first, other.first);
    last = max(last, other.last);
    mass += other.mass;
    solid = max(solid, other.solid);
  }
}
