import 'dart:math' as math;
import 'dart:ui';

import '../models.dart';

/// How the lines of a signature are given their shape. A finger only leaves
/// points behind. Real ink is thin where the pen was fast, wide where it was
/// slow, and ends in a point, so each line is drawn as a filled shape with two
/// edges instead of a line of one width with round ends.

/// How heavy a pen is on the paper at this speed, from 0 to 1. The speed is in
/// heights of the signing area per second, so a tablet gives the same as a phone.
double forceAt(double speed) => 1 / (1 + math.max(0, speed) / 2.5);

/// A whole signature as one shape, [scale] wide. One shape, so that see-through
/// ink is not darker where lines cross.
Path inkPath(List<List<double>> strokes, SignatureInk ink, double scale) {
  final path = Path();
  for (final (i, stroke) in strokes.indexed) {
    addInk(path, stroke, i < ink.forces.length ? ink.forces[i] : const [], ink.line, ink.thickness, scale);
  }
  return path;
}

/// Takes the shaking of a finger out of a line, and leaves as many points as its
/// bends need. Both ends stay where they are. In heights of the signing area.
(List<double> stroke, List<double> forces) steady(List<double> stroke, List<double> forces) {
  const step = 0.006;
  final raw = _points(stroke, forces, 0.01);
  if (raw.isEmpty) return (stroke, forces);
  final ink = _spread(raw, step);
  final length = ink.last.along;
  final smooth = <_Point>[];
  for (var i = 0; i < ink.length; i++) {
    final p = ink[i];
    // Further where the pen was fast, because the touches are further apart
    // there. Shorter near the ends, so that the line keeps all of its length.
    final reach = 0.011 + 0.013 * (1 / math.max(p.force, 0.2) - 1);
    final spread = math.min(reach, math.min(p.along, length - p.along) / 2.5);
    var x = p.x, y = p.y, force = p.force, total = 1.0;
    void add(_Point other) {
      final far = (other.along - p.along) / spread, weight = math.exp(-far * far / 2);
      x += other.x * weight;
      y += other.y * weight;
      force += other.force * weight;
      total += weight;
    }

    if (spread > 0) {
      for (var j = i - 1; j >= 0 && p.along - ink[j].along < spread * 2.5; j--) {
        add(ink[j]);
      }
      for (var j = i + 1; j < ink.length && ink[j].along - p.along < spread * 2.5; j++) {
        add(ink[j]);
      }
    }
    smooth.add(_Point(x / total, y / total, force / total));
  }

  // A signature is written down for every page it is on, so its straight parts
  // get few points. The curve through them stays the same.
  final points = <double>[], weights = <double>[];
  var last = 0, turned = 0.0;
  double? way;
  for (final (i, p) in smooth.indexed) {
    if (i > 0) {
      final now = math.atan2(p.y - smooth[i - 1].y, p.x - smooth[i - 1].x);
      if (way != null) turned += (math.pi - ((now - way).abs() % (2 * math.pi) - math.pi).abs()).abs();
      way = now;
    }
    final bends = turned > 0.15 && i - last >= 2;
    if (i > 0 && i < smooth.length - 1 && !bends && i - last < 8) continue;
    points.addAll([p.x, p.y]);
    weights.add(p.force);
    last = i;
    turned = 0;
  }
  return (points, weights);
}

/// Adds one line to [path]. The points are x, y pairs, [forces] has a number for
/// each of them, and [thickness] is measured like the points.
void addInk(Path path, List<double> stroke, List<double> forces, InkLine line, double thickness, double scale) {
  final points = _points(stroke, forces, thickness);
  if (points.isEmpty) return;
  final ink = _spread(points, math.max(thickness * 0.25, 0.003));
  final length = ink.last.along;
  if (length < thickness) return _addDot(path, points, line, thickness, scale);

  if (line == InkLine.calligraphy) _addNib(path, ink, thickness, scale);
  _evenOut(ink, thickness * 2.5);
  _setWidths(ink, line, thickness, length);
  _addOutline(path, ink, scale);
}

class _Point {
  _Point(this.x, this.y, this.force);

  double x, y, force;

  /// How far along the line it is, the direction there, and the width.
  double along = 0, dx = 1, dy = 0, width = 0;

  double to(_Point other) => math.sqrt(math.pow(other.x - x, 2) + math.pow(other.y - y, 2));
}

/// The points without those on top of each other.
List<_Point> _points(List<double> stroke, List<double> forces, double thickness) {
  final points = <_Point>[];
  final count = stroke.length ~/ 2;
  for (var i = 0; i < count; i++) {
    final point = _Point(stroke[i * 2], stroke[i * 2 + 1], i < forces.length ? forces[i].clamp(0.0, 1.0) : -1);
    final close = points.isNotEmpty && points.last.to(point) < thickness * 0.1;
    if (!close) {
      points.add(point);
    } else if (i == count - 1 && points.length > 1) {
      points.last = point; // Where the pen left the paper counts most.
    }
  }
  if (points.any((p) => p.force < 0)) _guessForces(points);
  // A finger always starts from standing still, which is not a heavy start.
  if (points.length > 2) points.first.force = points[1].force;
  return points;
}

/// Signatures from before version 0.5 have no forces. Touches come at a steady
/// pace, so points far apart were drawn fast.
void _guessForces(List<_Point> points) {
  final gaps = [for (var i = 1; i < points.length; i++) points[i - 1].to(points[i])];
  final usual = gaps.isEmpty ? 1.0 : ([...gaps]..sort())[gaps.length ~/ 2];
  for (final (i, point) in points.indexed) {
    point.force = i == 0 || usual == 0 ? 0.5 : 1 / (1 + gaps[i - 1] / usual);
  }
}

/// Points close together on a smooth curve through all of [points]: a
/// centripetal Catmull-Rom spline, which makes no loops of its own.
List<_Point> _spread(List<_Point> points, double step) {
  final result = [_Point(points.first.x, points.first.y, points.first.force)];
  var along = 0.0;
  for (var i = 0; i + 1 < points.length; i++) {
    final p1 = points[i], p2 = points[i + 1];
    final p0 = i == 0 ? p1 : points[i - 1], p3 = i + 2 < points.length ? points[i + 2] : p2;
    final d1 = math.sqrt(p0.to(p1)), d2 = math.sqrt(p1.to(p2)), d3 = math.sqrt(p2.to(p3));
    if (d2 == 0) continue;
    double before(double a, double b, double c) => d1 == 0
        ? b
        : (d1 * d1 * c - d2 * d2 * a + (2 * d1 * d1 + 3 * d1 * d2 + d2 * d2) * b) / (3 * d1 * (d1 + d2));
    double after(double b, double c, double d) => d3 == 0
        ? c
        : (d3 * d3 * b - d2 * d2 * d + (2 * d3 * d3 + 3 * d3 * d2 + d2 * d2) * c) / (3 * d3 * (d3 + d2));
    final bx = before(p0.x, p1.x, p2.x), by = before(p0.y, p1.y, p2.y);
    final cx = after(p1.x, p2.x, p3.x), cy = after(p1.y, p2.y, p3.y);
    final steps = math.max(1, (p1.to(p2) / step).ceil());
    for (var s = 1; s <= steps; s++) {
      final t = s / steps, u = 1 - t;
      final a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t;
      final point = _Point(
        a * p1.x + b * bx + c * cx + d * p2.x,
        a * p1.y + b * by + c * cy + d * p2.y,
        p1.force + (p2.force - p1.force) * t,
      );
      along += result.last.to(point);
      result.add(point..along = along);
    }
  }
  for (var i = 0; i < result.length; i++) {
    final a = result[math.max(0, i - 1)], b = result[math.min(result.length - 1, i + 1)];
    final far = a.to(b);
    if (far > 0) {
      result[i]
        ..dx = (b.x - a.x) / far
        ..dy = (b.y - a.y) / far;
    } else if (i > 0) {
      result[i]
        ..dx = result[i - 1].dx
        ..dy = result[i - 1].dy;
    }
  }
  return result;
}

/// Ink swells and thins over some distance, never at once.
void _evenOut(List<_Point> ink, double distance) {
  void go(_Point from, _Point to) {
    final keep = math.exp(-(to.along - from.along).abs() / distance);
    to.force += (from.force - to.force) * keep;
  }

  for (var i = 1; i < ink.length; i++) {
    go(ink[i - 1], ink[i]);
  }
  for (var i = ink.length - 2; i >= 0; i--) {
    go(ink[i + 1], ink[i]);
  }
}

void _setWidths(List<_Point> ink, InkLine line, double thickness, double length) {
  // How far the ends run to a point, in line widths, and what is left there.
  final (start, end, point) = switch (line) {
    InkLine.fountain => (3.0, 8.0, 0.05),
    InkLine.ballpoint => (1.5, 3.0, 0.25),
    InkLine.brush => (4.0, 12.0, 0.02),
    InkLine.calligraphy => (0.1, 0.1, 1.0),
  };
  final starts = math.min(start * thickness, length * 0.3), ends = math.min(end * thickness, length * 0.45);
  for (final p in ink) {
    // A hand presses more on the way down than on the way up.
    final width = switch (line) {
      InkLine.fountain => (0.15 + 1.6 * math.pow(p.force, 1.3)) * (1 + 0.2 * p.dy),
      InkLine.ballpoint => (0.5 + 0.3 * p.force) * (1 + 0.08 * p.dy),
      InkLine.brush => (0.12 + 2.6 * p.force * p.force) * (1 + 0.3 * p.dy),
      // The hairline of a flat nib; the rest is drawn by [_addNib].
      InkLine.calligraphy => 0.16,
    };
    final fromStart = (p.along / starts).clamp(0.0, 1.0), fromEnd = ((length - p.along) / ends).clamp(0.0, 1.0);
    p.width = thickness * width * _taper(fromStart, math.max(point, 0.15)) * _taper(fromEnd, point);
  }
}

/// From [least] at 0 to 1 at 1, slower towards the end.
double _taper(double at, double least) => least + (1 - least) * math.sin(at * math.pi / 2);

/// Held at 40 degrees, as people do when they write with their right hand.
const _nib = -40 * math.pi / 180;

/// What a flat nib leaves on the paper: wide across it, hardly anything along
/// it, and ends that are cut at an angle.
void _addNib(Path path, List<_Point> ink, double thickness, double scale) {
  final half = Offset(math.cos(_nib), math.sin(_nib)) * thickness * 0.75 * scale;
  bool side(int i) {
    final step = Offset(ink[i + 1].x - ink[i].x, ink[i + 1].y - ink[i].y);
    return step.dx * half.dy - step.dy * half.dx > 0;
  }

  var from = 0;
  for (var i = 1; i < ink.length; i++) {
    if (i < ink.length - 1 && side(i) == side(from)) continue;
    // Always the same way around, or shapes on top of each other leave a hole.
    final by = side(from) ? half : -half;
    path.addPolygon([
      for (var j = from; j <= i; j++) Offset(ink[j].x, ink[j].y) * scale - by,
      for (var j = i; j >= from; j--) Offset(ink[j].x, ink[j].y) * scale + by,
    ], true);
    from = i;
  }
}

/// Both edges of the line, as shapes that all turn the same way.
void _addOutline(Path path, List<_Point> ink, double scale) {
  Offset edge(_Point p, double side) =>
      Offset(p.x - p.dy * p.width / 2 * side, p.y + p.dx * p.width / 2 * side) * scale;

  var from = 0;
  void close(int to) {
    if (to > from) {
      path.addPolygon([
        for (var i = from; i <= to; i++) edge(ink[i], -1),
        for (var i = to; i >= from; i--) edge(ink[i], 1),
      ], true);
    }
    from = to;
  }

  void corner(_Point p) => path.addOval(Rect.fromCircle(center: Offset(p.x, p.y) * scale, radius: p.width / 2 * scale));

  for (var i = 0; i + 1 < ink.length; i++) {
    final a = ink[i], b = ink[i + 1];
    bool forward(double side) {
      final step = edge(b, side) - edge(a, side);
      return step.dx * a.dx + step.dy * a.dy > 0 && step.dx * b.dx + step.dy * b.dy > 0;
    }

    if (forward(-1) && forward(1)) continue;
    // A sharp turn: the inner edge would run backwards and leave a hole.
    close(i);
    corner(a);
    corner(b);
    from = i + 1;
  }
  close(ink.length - 1);
}

/// A tap, like the dot on an i: a small slanted drop.
void _addDot(Path path, List<_Point> points, InkLine line, double thickness, double scale) {
  final a = points.first, b = points.last;
  final size = thickness * (line == InkLine.ballpoint ? 0.95 : 1.25) * scale;
  final middle = Offset((a.x + b.x) / 2, (a.y + b.y) / 2) * scale;
  final cos = math.cos(-_nib), sin = math.sin(-_nib);
  path.addPolygon([
    for (var i = 0; i < 24; i++)
      () {
        final angle = i * math.pi / 12;
        final x = math.cos(angle) * size * 0.6, y = math.sin(angle) * size * 0.42;
        return middle + Offset(x * cos - y * sin, x * sin + y * cos);
      }(),
  ], true);
}
