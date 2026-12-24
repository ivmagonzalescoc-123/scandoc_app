import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';
import '../widgets/glass.dart';

/// Shown once after signing up: a page is scanned and gets its check mark.
/// [onDone] continues to where the user was going.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.user, required this.onDone});

  final ApiUser user;
  final void Function(BuildContext context) onDone;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> with SingleTickerProviderStateMixin {
  late final _play = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
  late final _text = CurvedAnimation(parent: _play, curve: const Interval(0.72, 1, curve: Curves.easeOut));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_play.isAnimating || _play.isCompleted) return;
    MediaQuery.disableAnimationsOf(context) ? _play.value = 1 : _play.forward();
  }

  @override
  void dispose() {
    _text.dispose();
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = widget.user.firstName ?? widget.user.name;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) => popped ? null : widget.onDone(context),
      child: AppScaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 3,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: AnimatedBuilder(
                        animation: _play,
                        builder: (_, _) => CustomPaint(
                          painter: _ScannedPainter(_play.value, theme.brightness == Brightness.dark),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: FadeTransition(
                    opacity: _text,
                    child: Column(
                      children: [
                        const SizedBox(height: 20),
                        Text(
                          'Welcome, $first',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Your account is ready.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 16, color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
                FilledButton(onPressed: () => widget.onDone(context), child: const Text('Continue')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScannedPainter extends CustomPainter {
  const _ScannedPainter(this.t, this.dark);

  final double t;
  final bool dark;

  static double _part(double t, double from, double to, [Curve curve = Curves.easeInOut]) =>
      curve.transform(((t - from) / (to - from)).clamp(0, 1));

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = size.center(Offset.zero);
    final appear = _part(t, 0, 0.16, Curves.easeOutCubic);
    final scan = _part(t, 0.16, 0.6);
    final badge = _part(t, 0.58, 0.78, Curves.easeOutBack);
    final check = _part(t, 0.68, 0.86);
    final burst = _part(t, 0.66, 1, Curves.easeOut);

    final page = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center.translate(0, (1 - appear) * s * 0.06), width: s * 0.5, height: s * 0.66),
      Radius.circular(s * 0.04),
    );
    final beamY = page.top + page.height * scan;

    canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, appear));
    canvas.drawRRect(
      page.shift(Offset(0, s * 0.03)),
      Paint()
        ..color = Brand.navy.withValues(alpha: dark ? 0.5 : 0.22)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.04),
    );
    canvas.drawRRect(page, Paint()..color = Colors.white);
    canvas.save();
    canvas.clipRRect(page);

    // Lines of text turn from grey to ink as the beam passes them.
    const widths = [0.5, 0.78, 0.72, 0.8, 0.64, 0.76, 0.42];
    for (final (i, width) in widths.indexed) {
      final y = page.top + page.height * (0.13 + i * 0.105);
      final read = y < beamY;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(page.left + page.width * 0.1, y, page.width * width, s * (i == 0 ? 0.03 : 0.018)),
          Radius.circular(s * 0.01),
        ),
        Paint()..color = read ? (i == 0 ? Brand.navy : Brand.tide) : const Color(0xFFD5DFEA),
      );
    }
    if (scan > 0 && scan < 1) {
      canvas.drawRect(
        Rect.fromLTRB(page.left, beamY - s * 0.16, page.right, beamY),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Brand.beam.withValues(alpha: 0), Brand.beam.withValues(alpha: 0.4)],
          ).createShader(Rect.fromLTRB(page.left, beamY - s * 0.16, page.right, beamY)),
      );
    }
    canvas.restore();
    if (scan > 0 && scan < 1) {
      final beam = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(center.dx, beamY), width: page.width * 1.24, height: s * 0.012),
        Radius.circular(s * 0.006),
      );
      canvas.drawRRect(
        beam,
        Paint()
          ..color = Brand.beam
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.02),
      );
      canvas.drawRRect(beam, Paint()..color = Brand.beam);
    }
    canvas.restore();

    if (badge <= 0) return;
    final spot = Offset(page.right - s * 0.02, page.bottom - s * 0.04);
    final radius = s * 0.13 * badge;

    // A short burst of light around the check mark.
    if (burst < 1) {
      final ray = Paint()
        ..color = Brand.beam.withValues(alpha: 1 - burst)
        ..strokeWidth = s * 0.012
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 12; i++) {
        final way = Offset.fromDirection(i * math.pi / 6);
        canvas.drawLine(spot + way * s * (0.14 + burst * 0.06), spot + way * s * (0.16 + burst * 0.1), ray);
      }
    }
    final circle = Rect.fromCircle(center: spot, radius: radius);
    canvas.drawCircle(spot, radius + s * 0.012, Paint()..color = Colors.white);
    canvas.drawCircle(spot, radius, Paint()..shader = Brand.bed.createShader(circle));
    if (check > 0) {
      final path = Path()
        ..moveTo(spot.dx - radius * 0.42, spot.dy + radius * 0.04)
        ..lineTo(spot.dx - radius * 0.1, spot.dy + radius * 0.36)
        ..lineTo(spot.dx + radius * 0.46, spot.dy - radius * 0.3);
      final line = path.computeMetrics().first;
      canvas.drawPath(
        line.extractPath(0, line.length * check),
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.028
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(_ScannedPainter old) => old.t != t || old.dark != dark;
}
