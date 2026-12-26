import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models.dart';
import '../screens/opening_screen.dart';
import '../services/ink.dart';
import '../theme.dart';

/// The picture of the introduction: the page of the app icon, which is scanned,
/// signed and locked. [swipe] goes from one to the next and back, and each has a
/// part of its own that plays once.
class IntroductionPicture extends CustomPainter {
  IntroductionPicture({required this.swipe, required this.scan, required this.sign, required this.lock})
      : super(repaint: Listenable.merge([swipe, scan, sign, lock]));

  final PageController swipe;
  final Animation<double> scan, sign, lock;

  /// Half the page, which is drawn around (0, 0).
  static const _right = 44.0, _bottom = 56.0;

  /// The corners from the top left, clockwise: as a camera sees a page on a
  /// table, and as ScanDoc makes it.
  static const _seen = [Offset(-26, -54), Offset(46, -40), Offset(38, 54), Offset(-54, 34)];
  static const _straight = [
    Offset(-_right, -_bottom),
    Offset(_right, -_bottom),
    Offset(_right, _bottom),
    Offset(-_right, _bottom),
  ];

  /// Each line of text: how far down, how long and how thick.
  static const _text = [(-34.0, 36.0, 5.0), (-19.0, 62.0, 3.4), (-10.5, 62.0, 3.4), (-2.0, 62.0, 3.4), (6.5, 41.0, 3.4)];
  static const _left = -31.0;

  static double _part(double t, double from, double to) => ((t - from) / (to - from)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final at = swipe.hasClients && swipe.position.haveDimensions ? swipe.page! : swipe.initialPage.toDouble();
    final scale = math.min(size.height * 0.76 / (2 * _bottom), size.width * 0.6 / (2 * _right));
    final center = size.center(Offset.zero);
    // Whoever swipes on before a part is over sees it finished on the way.
    final signing = at.clamp(0.0, 1.0), locking = (at - 1).clamp(0.0, 1.0);
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(scale)
      ..drawCircle(Offset.zero, 100, _light)
      // It leans a little with the finger.
      ..rotate((at.roundToDouble() - at) * 0.16)
      ..scale(1 - 0.05 * math.sin(math.pi * (at - at.floor())));

    final straight = math.max(Curves.easeInOutCubic.transform(_part(scan.value, 0.36, 0.58)), signing);
    final corners = [for (var i = 0; i < 4; i++) Offset.lerp(_seen[i], _straight[i], straight)!];
    final hidden = locking * _part(lock.value, 0.05, 0.4);
    final read = math.max(_part(scan.value, 0.6, 0.94), signing);
    final line = -_bottom - 8 + (2 * _bottom + 16) * Curves.easeInOutSine.transform(read);
    canvas
      ..save()
      ..transform(_onto(corners).storage);
    if (read < 1) _paintPage(canvas, 0, clear: false);
    if (read > 0) {
      canvas
        ..save()
        ..clipRect(Rect.fromLTRB(-_right, -_bottom, _right, line));
      _paintPage(canvas, hidden, clear: true);
      _paintInk(canvas, math.max(sign.value, locking), signing * (1 - 0.8 * hidden));
      canvas.restore();
    }
    canvas.restore();

    if (read > 0 && read < 1) _paintLine(canvas, line, 1 - signing);
    _paintCorners(canvas, corners, 1 - _part(at, 0, 0.4));
    if (locking > 0) _paintLock(canvas, locking);
    canvas.restore();
  }

  static final _light = Paint()
    ..shader = RadialGradient(colors: [Brand.scanCyan.withValues(alpha: 0.24), Brand.scanCyan.withValues(alpha: 0)])
        .createShader(Rect.fromCircle(center: Offset.zero, radius: 100));

  /// Puts the page on these four corners.
  static Matrix4 _onto(List<Offset> to) {
    final [a, b, c, d] = to;
    final p = b - c, q = d - c, r = a - b + c - d;
    final all = p.dx * q.dy - q.dx * p.dy;
    final g = (r.dx * q.dy - q.dx * r.dy) / all, h = (p.dx * r.dy - r.dx * p.dy) / all;
    final right = b - a + b * g, down = d - a + d * h;
    return Matrix4(right.dx, right.dy, 0, g, down.dx, down.dy, 0, h, 0, 0, 1, 0, a.dx, a.dy, 0, 1)
      ..scaleByDouble(0.5 / _right, 0.5 / _bottom, 1, 1)
      ..translateByDouble(_right, _bottom, 0, 1);
  }

  /// The page as a photo, or [clear] after scanning. [hidden] turns its words
  /// into dots, like a password.
  void _paintPage(Canvas canvas, double hidden, {required bool clear}) {
    canvas
      ..drawPath(OpeningPainter.page, Paint()..color = clear ? Brand.paper : const Color(0xFF93A7BA))
      ..drawPath(OpeningPainter.flap, Paint()..color = clear ? const Color(0xFFD5E0EA) : const Color(0xFF7E93A8));
    final dark = clear ? Brand.navy : const Color(0xFF6D8297), usual = clear ? const Color(0xFF92A5B9) : const Color(0xFF7B90A5);
    for (final (y, length, thickness) in _text) {
      final paint = Paint()
        ..color = (y == _text.first.$1 ? dark : usual).withValues(alpha: 1 - hidden)
        ..strokeWidth = thickness
        ..strokeCap = StrokeCap.round;
      if (hidden < 1) canvas.drawLine(Offset(_left + 2, y), Offset(_left + length - 2, y), paint);
      if (hidden <= 0) continue;
      paint.color = usual.withValues(alpha: hidden);
      for (var x = _left + 2; x < _left + length; x += 6.4) {
        canvas.drawCircle(Offset(x, y), 1.7, paint);
      }
    }
    canvas.drawLine(
      const Offset(_left, 41),
      const Offset(-_left, 41),
      Paint()
        ..color = usual
        ..strokeWidth = 0.9,
    );
  }

  /// A marker over a line, and then a signature. [done] is how much of both.
  void _paintInk(Canvas canvas, double done, double shown) {
    final marked = Curves.easeInOut.transform(_part(done, 0.1, 0.34));
    if (shown <= 0 || marked <= 0) return;
    canvas.drawRect(
      Rect.fromLTWH(_left - 2, -14.8, 66 * marked, 8.6),
      Paint()
        ..color = const Color(0xFFFFE34D).withValues(alpha: shown)
        ..blendMode = BlendMode.multiply,
    );
    final written = _part(done, 0.42, 0.96);
    if (written <= 0) return;
    final strokes = <List<double>>[];
    var left = (_name.fold(0, (sum, s) => sum + s.length ~/ 2) * written).ceil();
    for (final stroke in _name) {
      if (left > 1) strokes.add(stroke.sublist(0, math.min(left * 2, stroke.length)));
      left -= stroke.length ~/ 2;
    }
    if (strokes.isEmpty) return;
    const width = 60.0;
    canvas
      ..save()
      ..translate(_left + 1, 16)
      ..drawPath(
        inkPath(strokes, const SignatureInk(thickness: 0.021), width),
        Paint()..color = const Color(0xFF1D4ED8).withValues(alpha: shown),
      );
    if (written < 1) {
      final [..., x, y] = strokes.last;
      canvas.drawCircle(Offset(x, y) * width, 3, Paint()..color = Brand.scanCyan.withValues(alpha: 0.55));
    }
    canvas.restore();
  }

  /// A signature, 1 wide, through the places a hand would pass.
  static final _name = [
    _curve(const [
      (0.05, 0.27), (0.12, 0.08), (0.20, 0.00), (0.21, 0.10), (0.15, 0.30), (0.08, 0.42), (0.03, 0.36), (0.14, 0.27), //
      (0.27, 0.20), (0.29, 0.29), (0.36, 0.20), (0.38, 0.29), (0.45, 0.19), (0.47, 0.29), (0.55, 0.14), (0.60, 0.01), //
      (0.57, 0.02), (0.56, 0.22), (0.61, 0.28), (0.67, 0.19), (0.70, 0.28), (0.78, 0.20), (0.86, 0.23), (1.00, 0.12),
    ]),
    _curve(const [(0.90, 0.30), (0.60, 0.36), (0.30, 0.42), (0.52, 0.39), (0.80, 0.38)]),
  ];

  static List<double> _curve(List<(double, double)> places) {
    double at(double a, double b, double c, double d, double t) =>
        b + t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a))) / 2;
    final points = <double>[];
    for (var i = 0; i < places.length - 1; i++) {
      final a = places[math.max(0, i - 1)], b = places[i];
      final c = places[i + 1], d = places[math.min(places.length - 1, i + 2)];
      for (var step = 0; step < 7; step++) {
        points.addAll([at(a.$1, b.$1, c.$1, d.$1, step / 7), at(a.$2, b.$2, c.$2, d.$2, step / 7)]);
      }
    }
    return points..addAll([places.last.$1, places.last.$2]);
  }

  /// The light that reads the page, and the shine behind it.
  void _paintLine(Canvas canvas, double y, double shown) {
    final trail = Rect.fromLTRB(-_right, math.max(-_bottom, y - 30), _right, y.clamp(-_bottom, _bottom));
    if (trail.height > 0) {
      canvas.drawRect(
        trail,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Brand.scanCyan.withValues(alpha: 0), Brand.scanCyan.withValues(alpha: 0.34 * shown)],
          ).createShader(trail),
      );
    }
    for (final (thickness, color) in const [(2.4, Brand.scanCyan), (0.9, Brand.glowCyan)]) {
      final line = Rect.fromCenter(center: Offset(0, y), width: 2 * _right + 40, height: thickness);
      canvas.drawRect(
        line,
        Paint()
          ..shader = LinearGradient(
            colors: [for (final a in const [0.0, 1.0, 1.0, 0.0]) color.withValues(alpha: a * shown)],
            stops: const [0, 0.2, 0.8, 1],
          ).createShader(line),
      );
    }
  }

  /// The edges ScanDoc found.
  void _paintCorners(Canvas canvas, List<Offset> corners, double shown) {
    final found = Curves.easeOutCubic.transform(_part(scan.value, 0.18, 0.36));
    if (shown <= 0 || found <= 0) return;
    final paint = Paint()
      ..color = Brand.scanCyan.withValues(alpha: found * shown)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (var i = 0; i < 4; i++) {
      Offset toward(Offset other) => (other - corners[i]) / (other - corners[i]).distance;
      final one = toward(corners[(i + 1) % 4]), two = toward(corners[(i + 3) % 4]);
      // They come from outside, and stay just beside the page.
      final corner = corners[i] - (one + two) * (6 + 22 * (1 - found));
      canvas.drawPath(
        Path()
          ..moveTo(corner.dx + one.dx * 13, corner.dy + one.dy * 13)
          ..lineTo(corner.dx, corner.dy)
          ..lineTo(corner.dx + two.dx * 13, corner.dy + two.dy * 13),
        paint,
      );
    }
  }

  void _paintLock(Canvas canvas, double shown) {
    final shut = Curves.easeOutBack.transform(_part(lock.value, 0.3, 0.55));
    final ring = _part(lock.value, 0.42, 1);
    if (ring > 0 && ring < 1) {
      canvas.drawCircle(
        const Offset(0, 6),
        26 + 44 * Curves.easeOut.transform(ring),
        Paint()
          ..color = Brand.scanCyan.withValues(alpha: 0.7 * (1 - ring) * shown)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
    }
    final body = RRect.fromRectAndRadius(const Rect.fromLTWH(-20, 0, 40, 31), const Radius.circular(7));
    final keyhole = Paint()..color = Brand.midnight.withValues(alpha: shown);
    canvas
      ..save()
      ..scale(0.8 + 0.2 * shown)
      // Open, its bow stands higher and only one end is in the lock.
      ..drawPath(
        Path()
          ..moveTo(-11.5, 8)
          ..lineTo(-11.5, -9 - 8 * (1 - shut))
          ..arcToPoint(Offset(11.5, -9 - 8 * (1 - shut)), radius: const Radius.circular(11.5))
          ..lineTo(11.5, 3 - 8 * (1 - shut)),
        Paint()
          ..color = Brand.tide.withValues(alpha: shown)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6,
      )
      ..drawRRect(
        body,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [Brand.scanCyan.withValues(alpha: shown), Brand.deepCyan.withValues(alpha: shown)],
          ).createShader(body.outerRect),
      )
      ..drawCircle(const Offset(0, 13), 4, keyhole)
      ..drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-1.6, 14, 3.2, 8.5), const Radius.circular(1.6)), keyhole)
      ..restore();
  }

  @override
  bool shouldRepaint(IntroductionPicture old) => old.swipe != swipe || old.scan != scan || old.sign != sign || old.lock != lock;
}
