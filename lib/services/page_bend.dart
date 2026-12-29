import 'dart:math';
import 'dart:typed_data';

// A photo of a sheet of paper is hardly ever flat: its lines of text bend a
// little, and are not quite parallel. Letters then don't stand at the same height,
// like handwriting, and drawn lines are not straight. The places of the words say
// how the paper was curved, because every line of text was straight on it.

/// How much lower each place of a page is than it was on the flat paper.
class PageBend {
  const PageBend._(this._parts, this._left, this._right, this._top, this._bottom);

  final Float64List _parts;

  /// Where there is text to go by, in points. Outside of it the slope goes on.
  final double _left, _right, _top, _bottom;

  static const _across = 5, _count = _across * 3;

  /// Finds it from places on lines of text, from left to right. Null if the page is
  /// flat, or if there is too little text to tell. [before] was found earlier, and
  /// is already taken out of the places.
  static PageBend? find(List<List<Point<double>>> lines, {PageBend? before}) {
    final use = [for (final line in lines) if (line.length > 1) line];
    final points = [for (final line in use) ...line];
    if (points.length < 12 || use.length < 3) return null;
    double sorted(double Function(Point<double>) of, double part) =>
        ([for (final p in points) of(p)]..sort())[((points.length - 1) * part).round()];
    final bend = PageBend._(
      Float64List(_count),
      before?._left ?? sorted((p) => p.x, 0.02),
      before?._right ?? sorted((p) => p.x, 0.98),
      before?._top ?? sorted((p) => p.y, 0.02),
      before?._bottom ?? sorted((p) => p.y, 0.98),
    );
    if (bend._right - bend._left < 100) return null;

    final terms = [for (final line in use) [for (final p in line) bend._terms(p.x, p.y)]];
    final sure = [for (final line in use) Float64List(line.length)..fillRange(0, line.length, 1)];
    for (var round = 0; round < 6; round++) {
      final m = [for (var r = 0; r < _count; r++) Float64List(_count + 1)];
      for (final (i, line) in use.indexed) {
        // Where the line itself is on the paper is not known, so only what its
        // places differ from each other counts.
        final total = sure[i].reduce((a, b) => a + b), middle = Float64List(_count + 1);
        if (total <= 0) continue;
        for (final (k, p) in line.indexed) {
          for (var c = 0; c < _count; c++) {
            middle[c] += terms[i][k][c] * sure[i][k] / total;
          }
          middle[_count] += p.y * sure[i][k] / total;
        }
        for (final (k, p) in line.indexed) {
          final t = [for (var c = 0; c < _count; c++) terms[i][k][c] - middle[c], p.y - middle[_count]];
          for (var r = 0; r < _count; r++) {
            for (var c = r; c <= _count; c++) {
              m[r][c] += t[r] * t[c] * sure[i][k];
            }
          }
        }
      }
      for (var r = 0; r < _count; r++) {
        for (var c = 0; c < r; c++) {
          m[r][c] = m[c][r];
        }
        // Without enough to go by it stays flat, and strange shapes are unlikely.
        final wave = r % _across, down = r ~/ _across;
        m[r][r] += 0.15 * (1 + wave * wave) * (1 + down * 2);
      }
      final next = solve(m);
      if (next == null) return null;
      bend._parts.setAll(0, next);
      // Some words are higher than others, or belong to another line.
      for (final (i, line) in use.indexed) {
        final away = [for (final (k, p) in line.indexed) p.y - bend._sum(terms[i][k])];
        final middle = ([...away]..sort())[away.length ~/ 2];
        for (final (k, a) in away.indexed) {
          final off = (a - middle).abs();
          sure[i][k] = off < 1 ? 1 : off > 8 ? 0 : 1 / off;
        }
      }
    }
    var most = 0.0;
    for (final line in use) {
      final all = [for (final p in line) bend.at(p.x, p.y)];
      most = max(most, all.reduce(max) - all.reduce(min));
    }
    // Less than this doesn't matter.
    if (most < (before == null ? 0.8 : 0.4)) return null;
    if (before != null) {
      for (var i = 0; i < _count; i++) {
        bend._parts[i] += before._parts[i];
      }
    }
    return bend;
  }

  List<double> _terms(double x, double y) {
    final u = (x - _left) / (_right - _left) * 2 - 1, v = _bottom - _top < 1 ? 0.0 : (y - _top) / (_bottom - _top) * 2 - 1;
    final ways = [u, u * u, u * u * u, u * u * u * u, u * u * u * u * u];
    return [for (final down in [1.0, v, v * v]) for (final way in ways) way * down];
  }

  double _sum(List<double> terms) {
    var sum = 0.0;
    for (var i = 0; i < _count; i++) {
      sum += _parts[i] * terms[i];
    }
    return sum;
  }

  double at(double x, double y) {
    final inside = x.clamp(_left, _right), down = y.clamp(_top, _bottom);
    final here = _sum(_terms(inside, down));
    if (inside == x) return here;
    final next = inside == _left ? _left + 4 : _right - 4;
    return here + (here - _sum(_terms(next, down))) / (inside - next) * (x - inside);
  }
}

/// Solves equations of which each row has its answer at the end. Null if there
/// is not one solution.
Float64List? solve(List<Float64List> m) {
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
