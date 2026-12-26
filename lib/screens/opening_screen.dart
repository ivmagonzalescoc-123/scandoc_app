import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// What people see while ScanDoc starts: the page of the app icon, which the
/// scan line reads until everything is loaded. Then the page opens, with the app
/// behind it.
///
/// Before Flutter can draw, Android shows the same empty page at the same place.
/// It is in `android/app/src/main/res/drawable/splash_page.xml` and
/// `splash_icon.xml`, so change all three together.
class Opening extends StatefulWidget {
  const Opening({super.key, required this.load});

  /// Loads what is needed, and returns the app.
  final Future<Widget> Function() load;

  @override
  State<Opening> createState() => _OpeningState();
}

class _OpeningState extends State<Opening> with TickerProviderStateMixin {
  /// Counts the passes of the line: down from 0 to 1, up from 1 to 2, and so on.
  late final _scan = AnimationController.unbounded(vsync: this);
  late final _open = AnimationController(vsync: this, duration: const Duration(milliseconds: 560));
  Widget? _app;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    // First the picture, so the screen is never empty.
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _scan.dispose();
    _open.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    Widget? app;
    final loading = _load().then((loaded) => app = loaded);
    final still = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (still) {
      await loading;
    } else {
      // One pass at least, and more when loading takes longer.
      for (var pass = 1.0; app == null || pass == 1; pass++) {
        await _scan.animateTo(pass, duration: const Duration(milliseconds: 900));
        if (!mounted) return;
      }
    }
    if (!mounted) return;
    setState(() => _app = app);
    if (!still) {
      // Building the home page is the heaviest moment, so nothing moves until it
      // has been drawn behind the picture.
      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      if (!mounted) return;
      await _open.forward();
      if (!mounted) return;
    }
    setState(() => _over = true);
  }

  Future<Widget> _load() async {
    try {
      return await widget.load();
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack, library: 'opening'));
      return _StartFailed(error: error, onRetry: _retry);
    }
  }

  void _retry() {
    setState(() {
      _app = null;
      _over = false;
    });
    _scan.value = 0;
    _open.value = 0;
    _start();
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_app case final app?) KeyedSubtree(key: const ValueKey('app'), child: app),
            if (!_over)
              IgnorePointer(
                key: const ValueKey('opening'),
                ignoring: _app != null,
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: SystemUiOverlayStyle.light.copyWith(
                    statusBarColor: Colors.transparent,
                    systemNavigationBarColor: Brand.midnight,
                  ),
                  child: RepaintBoundary(
                    child: CustomPaint(painter: OpeningPainter(scan: _scan, open: _open, below: _below(context))),
                  ),
                ),
              ),
          ],
        ),
      );

  /// How much of the screen is under this one. Android puts its picture in the
  /// middle of the whole screen, but before version 15 the app doesn't get the
  /// part behind the phone's own buttons.
  static double _below(BuildContext context) {
    final view = View.of(context);
    final rest = (view.display.size.height - view.physicalSize.height) / view.devicePixelRatio;
    return rest > 0 && rest < 100 ? rest : 0;
  }
}

/// Draws the page of the icon on the dark blue of the brand. [scan] counts the
/// passes of the line, and [open] makes the page grow into a window.
class OpeningPainter extends CustomPainter {
  OpeningPainter({required this.scan, required this.open, this.below = 0})
      : super(repaint: Listenable.merge([scan, open]));

  final Animation<double> scan, open;
  final double below;

  static const _width = 88.0, _height = 112.0, _corner = 8.0, _fold = 24.0;

  /// The page around (0, 0), and its folded corner.
  static final page = () {
    const right = _width / 2, bottom = _height / 2, corner = Radius.circular(_corner);
    return Path()
      ..moveTo(-right + _corner, -bottom)
      ..lineTo(right - _fold, -bottom)
      ..lineTo(right, -bottom + _fold)
      ..lineTo(right, bottom - _corner)
      ..arcToPoint(const Offset(right - _corner, bottom), radius: corner)
      ..lineTo(-right + _corner, bottom)
      ..arcToPoint(const Offset(-right, bottom - _corner), radius: corner)
      ..lineTo(-right, -bottom + _corner)
      ..arcToPoint(const Offset(-right + _corner, -bottom), radius: corner)
      ..close();
  }();

  static final flap = () {
    const right = _width / 2, top = -_height / 2, corner = Radius.circular(_corner);
    return Path()
      ..moveTo(right - _fold, top)
      ..lineTo(right - _fold, top + _fold - _corner)
      ..arcToPoint(const Offset(right - _fold + _corner, top + _fold), radius: corner, clockwise: false)
      ..lineTo(right, top + _fold)
      ..close();
  }();

  /// Each line of text: how far down, how long and how thick.
  static const _text = [
    (22.0, 34.0, 5.0),
    (39.0, 62.0, 3.6),
    (47.5, 62.0, 3.6),
    (56.0, 62.0, 3.6),
    (64.5, 43.0, 3.6),
    (78.0, 62.0, 3.6),
    (86.5, 62.0, 3.6),
    (95.0, 37.0, 3.6),
  ];

  static double _part(double t, double from, double to) => ((t - from) / (to - from)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final (width, height) = (size.width, size.height + below);
    final center = Offset(width / 2, height / 2);
    final t = open.value;
    final background = Paint()..color = Brand.midnight;

    // It draws back a little, and then opens faster and faster.
    final full = 1.15 *
        [width / _width, height / _height, (width + height) / (_width + _height - 2 * _fold)].reduce(math.max);
    const least = 0.94;
    final scale = t <= 0
        ? 1.0
        : t < 0.24
            ? 1 - (1 - least) * Curves.easeOut.transform(t / 0.24)
            : least * math.pow(full / least, Curves.easeInQuad.transform(_part(t, 0.24, 1)));

    if (t <= 0) {
      canvas.drawRect(Offset.zero & size, background);
    } else {
      final place = Matrix4.translationValues(center.dx, center.dy, 0)..scaleByDouble(scale, scale, 1, 1);
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addPath(page.transform(place.storage), Offset.zero),
        background,
      );
    }

    final shown = 1 - Curves.easeInOut.transform(_part(t, 0.24, 0.66));
    if (shown <= 0) return;
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(scale)
      ..drawPath(page, Paint()..color = Brand.paper.withValues(alpha: shown))
      ..drawPath(flap, Paint()..color = const Color(0xFFD5E0EA).withValues(alpha: shown));
    _paintText(canvas, 1 - _part(t, 0.1, 0.4));
    canvas.restore();
  }

  void _paintText(Canvas canvas, double shown) {
    const left = -_width / 2, top = -_height / 2, over = 10.0;
    final pass = scan.value.floor(), part = scan.value - pass, down = pass.isEven;
    // From just above the page to just below it, or back.
    final y = top - over + (_height + 2 * over) * Curves.easeInOutSine.transform(down ? part : 1 - part);

    for (final (at, length, thickness) in _text) {
      // The first pass writes each line from the left, right behind the scan line.
      final read = pass == 0 ? Curves.easeOut.transform(_part(y - top - at, 0, 16)) : 1.0;
      if (read <= 0) continue;
      final start = Offset(left + 13 + thickness / 2, top + at);
      canvas.drawLine(
        start,
        start.translate((length - thickness) * read, 0),
        Paint()
          ..color = Color.lerp(Brand.scanCyan, const Color(0xFFB3C0CE), read)!.withValues(alpha: shown)
          ..strokeWidth = thickness
          ..strokeCap = StrokeCap.round,
      );
    }

    // The light: it is brightest at the line, and stays behind it for a moment.
    final light = math.min(_part(part, 0, 0.1), 1 - _part(part, 0.9, 1)) * shown;
    if (light <= 0) return;
    final trail = Rect.fromLTRB(left, down ? y - 34 : y, -left, down ? y : y + 34);
    canvas
      ..save()
      ..clipPath(page)
      ..drawRect(
        trail,
        Paint()
          ..shader = LinearGradient(
            begin: down ? Alignment.topCenter : Alignment.bottomCenter,
            end: down ? Alignment.bottomCenter : Alignment.topCenter,
            colors: [Brand.scanCyan.withValues(alpha: 0), Brand.scanCyan.withValues(alpha: 0.3 * light)],
          ).createShader(trail),
      )
      ..restore();
    // A soft glow, and in it a thin line that fades out at both ends.
    const reach = _width / 2 + 24;
    final glow = Rect.fromCircle(center: Offset.zero, radius: reach);
    canvas
      ..save()
      ..translate(0, y)
      ..scale(1, 0.14)
      ..drawCircle(
        Offset.zero,
        reach,
        Paint()
          ..shader = RadialGradient(
            colors: [Brand.scanCyan.withValues(alpha: 0.5 * light), Brand.scanCyan.withValues(alpha: 0)],
          ).createShader(glow),
      )
      ..restore();
    for (final (thickness, color) in const [(3.0, Brand.scanCyan), (1.2, Brand.glowCyan)]) {
      final line = Rect.fromCenter(center: Offset(0, y), width: 2 * reach, height: thickness);
      canvas.drawRect(
        line,
        Paint()
          ..shader = LinearGradient(
            colors: [for (final a in const [0.0, 1.0, 1.0, 0.0]) color.withValues(alpha: a * light)],
            stops: const [0, 0.2, 0.8, 1],
          ).createShader(line),
      );
    }
  }

  @override
  bool shouldRepaint(OpeningPainter old) => old.below != below || old.scan != scan || old.open != open;
}

/// Better than a line that goes up and down forever.
class _StartFailed extends StatelessWidget {
  const _StartFailed({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: lightTheme,
        darkTheme: darkTheme,
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'ScanDoc could not start',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Your documents are still on this phone. Make sure there is free space, then try again.\n\n$error',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    FilledButton(onPressed: onRetry, child: const Text('Try again')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
