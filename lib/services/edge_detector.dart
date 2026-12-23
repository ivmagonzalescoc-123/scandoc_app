import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Finds the sheet of paper in a photo. Returns its corners as x, y pairs from
/// 0 to 1 (top left, top right, bottom right, bottom left), or null when no
/// clear sheet is found. Slow; run it on an isolate.
///
/// Straight edges are found with a Hough transform. Every pair of upright and
/// flat lines is a candidate sheet, scored by how much of its outline lies on
/// real edges with a brighter inside, and by its size.
List<double>? detectDocument(img.Image photo) {
  const side = 360;
  final small = photo.width >= photo.height
      ? img.copyResize(photo, width: side, interpolation: img.Interpolation.average)
      : img.copyResize(photo, height: side, interpolation: img.Interpolation.average);
  final w = small.width, h = small.height;
  final rgb = small.convert(format: img.Format.uint8, numChannels: 3).getBytes(order: img.ChannelOrder.rgb);
  if (w < 40 || h < 40) return null;

  var gray = Float64List(w * h);
  for (var i = 0; i < gray.length; i++) {
    // Paper has little colour, so weighing in the weakest channel separates it
    // better from wood, skin and coloured cloth than plain brightness.
    final r = rgb[i * 3], g = rgb[i * 3 + 1], b = rgb[i * 3 + 2];
    gray[i] = 0.5 * (0.299 * r + 0.587 * g + 0.114 * b) + 0.5 * math.min(r, math.min(g, b));
  }
  gray = _blur(_blur(gray, w, h), w, h);

  final gx = Float64List(w * h), gy = Float64List(w * h), mag = Float64List(w * h);
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      gx[i] = gray[i + 1 - w] + 2 * gray[i + 1] + gray[i + 1 + w] - gray[i - 1 - w] - 2 * gray[i - 1] - gray[i - 1 + w];
      gy[i] = gray[i + w - 1] + 2 * gray[i + w] + gray[i + w + 1] - gray[i - w - 1] - 2 * gray[i - w] - gray[i - w + 1];
      mag[i] = math.sqrt(gx[i] * gx[i] + gy[i] * gy[i]);
    }
  }
  final sorted = Float64List.fromList(mag)..sort();
  final threshold = math.max(14.0, sorted[(sorted.length * 0.88).floor()]);

  // Thin edges: only the strongest pixel across the edge.
  final edge = Uint8List(w * h);
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      if (mag[i] < threshold) continue;
      final step = gx[i].abs() > gy[i].abs() ? 1 : w;
      if (mag[i] >= mag[i - step] && mag[i] >= mag[i + step]) edge[i] = 1;
    }
  }

  final lines = _houghLines(edge, gx, gy, w, h);
  final flat = lines.where((l) => l.sin.abs() > 0.7).take(14).toList();
  final upright = lines.where((l) => l.sin.abs() <= 0.7).take(14).toList();

  List<(double, double)>? best;
  var bestScore = 0.0;
  for (var a = 0; a < flat.length; a++) {
    for (var b = a + 1; b < flat.length; b++) {
      for (var c = 0; c < upright.length; c++) {
        for (var d = c + 1; d < upright.length; d++) {
          final quad = _quad(flat[a], flat[b], upright[c], upright[d], w, h);
          if (quad == null) continue;
          final size = _area(quad) / (w * h);
          if (size < 0.12) continue;
          var total = 0.0, worst = 1.0;
          for (var s = 0; s < 4 && worst > 0.3; s++) {
            final support = _support(quad[s], quad[(s + 1) % 4], gx, gy, mag, threshold, w, h);
            total += support;
            worst = math.min(worst, support);
          }
          if (worst <= 0.3) continue;
          final score = (total / 4) * (0.5 + 0.5 * worst) * math.pow(size, 0.35);
          if (score > bestScore) {
            bestScore = score;
            best = quad;
          }
        }
      }
    }
  }
  if (best == null) return null;
  // Pull the corners in a touch, so no sliver of table is left at the edges.
  final cx = best.fold(0.0, (s, p) => s + p.$1) / 4, cy = best.fold(0.0, (s, p) => s + p.$2) / 4;
  double inset(double v, double centre) => v + (centre - v) * 0.012;
  return [
    for (final (x, y) in best) ...[
      (inset(x, cx) / (w - 1)).clamp(0.0, 1.0),
      (inset(y, cy) / (h - 1)).clamp(0.0, 1.0),
    ],
  ];
}

class _Line {
  _Line(double angle, this.rho)
      : cos = math.cos(angle),
        sin = math.sin(angle);
  final double cos, sin, rho;
}

Float64List _blur(Float64List s, int w, int h) {
  final t = Float64List(s.length), out = Float64List(s.length);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      t[i] = (s[x > 0 ? i - 1 : i] + 2 * s[i] + s[x < w - 1 ? i + 1 : i]) / 4;
    }
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      out[i] = (t[y > 0 ? i - w : i] + 2 * t[i] + t[y < h - 1 ? i + w : i]) / 4;
    }
  }
  return out;
}

/// Strongest straight lines, best first, without near duplicates.
List<_Line> _houghLines(Uint8List edge, Float64List gx, Float64List gy, int w, int h) {
  const angles = 180;
  final reach = math.sqrt(w * w + h * h).ceil();
  final votes = Int32List(angles * (2 * reach + 1));
  final cos = [for (var t = 0; t < angles; t++) math.cos(t * math.pi / angles)];
  final sin = [for (var t = 0; t < angles; t++) math.sin(t * math.pi / angles)];
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      if (edge[i] == 0) continue;
      // The edge direction is known, so only nearby angles get a vote.
      final centre = (math.atan2(gy[i], gx[i]) * angles / math.pi).round();
      for (var k = centre - 6; k <= centre + 6; k++) {
        final t = k % angles;
        votes[t * (2 * reach + 1) + (x * cos[t] + y * sin[t]).round() + reach]++;
      }
    }
  }

  final lines = <_Line>[];
  final minVotes = math.min(w, h) * 0.18;
  while (lines.length < 40) {
    var top = 0, at = 0;
    for (var i = 0; i < votes.length; i++) {
      if (votes[i] > top) {
        top = votes[i];
        at = i;
      }
    }
    if (top < minVotes) break;
    final t = at ~/ (2 * reach + 1), r = at % (2 * reach + 1) - reach;
    lines.add(_Line(t * math.pi / angles, r.toDouble()));
    for (var dt = -5; dt <= 5; dt++) {
      // Going past 180 degrees gives the same line with a negated distance.
      final wrapped = (t + dt) % angles;
      final rr = t + dt == wrapped ? r : -r;
      for (var dr = -5; dr <= 5; dr++) {
        final n = rr + dr + reach;
        if (n >= 0 && n <= 2 * reach) votes[wrapped * (2 * reach + 1) + n] = 0;
      }
    }
  }
  return lines;
}

(double, double)? _cross(_Line a, _Line b) {
  final det = a.cos * b.sin - b.cos * a.sin;
  if (det.abs() < 0.2) return null;
  return ((a.rho * b.sin - b.rho * a.sin) / det, (a.cos * b.rho - b.cos * a.rho) / det);
}

List<(double, double)>? _quad(_Line f1, _Line f2, _Line u1, _Line u2, int w, int h) {
  double yAtMiddle(_Line l) => (l.rho - l.cos * w / 2) / l.sin;
  double xAtMiddle(_Line l) => (l.rho - l.sin * h / 2) / l.cos;
  final (top, bottom) = yAtMiddle(f1) < yAtMiddle(f2) ? (f1, f2) : (f2, f1);
  final (left, right) = xAtMiddle(u1) < xAtMiddle(u2) ? (u1, u2) : (u2, u1);
  final corners = [_cross(top, left), _cross(top, right), _cross(bottom, right), _cross(bottom, left)];
  final quad = <(double, double)>[];
  for (final c in corners) {
    if (c == null) return null;
    final (x, y) = c;
    // Corners may be just outside the photo.
    if (x < -w * 0.03 || x > w * 1.03 || y < -h * 0.03 || y > h * 1.03) return null;
    quad.add(c);
  }
  for (var i = 0; i < 4; i++) {
    final (ax, ay) = quad[i];
    final (bx, by) = quad[(i + 1) % 4];
    final (cx, cy) = quad[(i + 2) % 4];
    final ux = bx - ax, uy = by - ay, vx = cx - bx, vy = cy - by;
    final lengths = math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
    // Convex, and no corner sharper than about 50 degrees.
    if (lengths < 1 || (ux * vy - uy * vx) / lengths < 0.77) return null;
  }
  return quad;
}

double _area(List<(double, double)> q) {
  var sum = 0.0;
  for (var i = 0; i < 4; i++) {
    final (ax, ay) = q[i];
    final (bx, by) = q[(i + 1) % 4];
    sum += ax * by - bx * ay;
  }
  return sum.abs() / 2;
}

/// Share of the side a-b that lies on an edge which is brighter on the inside.
/// Corners go clockwise on screen, so the inside is on the right-hand side.
double _support(
  (double, double) a,
  (double, double) b,
  Float64List gx,
  Float64List gy,
  Float64List mag,
  double threshold,
  int w,
  int h,
) {
  final (ax, ay) = a;
  final (bx, by) = b;
  final dx = bx - ax, dy = by - ay;
  final length = math.sqrt(dx * dx + dy * dy);
  final nx = -dy / length, ny = dx / length;
  final steps = math.max(8, length ~/ 3);
  var hits = 0.0;
  for (var s = 1; s < steps; s++) {
    final x = ax + dx * s / steps, y = ay + dy * s / steps;
    var hit = 0.0;
    for (var o = -2; o <= 2 && hit < 1; o++) {
      final px = (x + nx * o).round(), py = (y + ny * o).round();
      if (px < 1 || py < 1 || px >= w - 1 || py >= h - 1) continue;
      final i = py * w + px;
      if (mag[i] < threshold * 0.7) continue;
      final across = (gx[i] * nx + gy[i] * ny) / mag[i];
      if (across > 0.8) {
        hit = 1;
      } else if (across < -0.8) {
        hit = math.max(hit, 0.35); // Dark paper on a bright table.
      }
    }
    hits += hit;
  }
  return hits / (steps - 1);
}
