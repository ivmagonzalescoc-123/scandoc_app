import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// A scaffold on the app's background, which glass surfaces let through.
class AppScaffold extends StatelessWidget {
  const AppScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.floatingActionButton,
    this.bottomNavigationBar,
    this.extendBody = false,
  });

  final PreferredSizeWidget? appBar;
  final Widget body;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBar;

  /// Lets the body scroll behind [bottomNavigationBar].
  final bool extendBody;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Stack(
        children: [
          Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _BackgroundPainter(dark)))),
          Scaffold(
            backgroundColor: Colors.transparent,
            appBar: appBar,
            body: body,
            extendBody: extendBody,
            floatingActionButton: floatingActionButton,
            bottomNavigationBar: bottomNavigationBar,
          ),
        ],
      ),
    );
  }
}

/// Light from the scan line falling on the bed: cyan at the top right, deeper
/// blue at the bottom left.
class _BackgroundPainter extends CustomPainter {
  _BackgroundPainter(this.dark);

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.drawRect(area, Paint()..color = dark ? const Color(0xFF081129) : Brand.mist);
    void glow(Alignment at, double radius, Color color) => canvas.drawRect(
          area,
          Paint()
            ..shader = RadialGradient(center: at, radius: radius, colors: [color, color.withValues(alpha: 0)])
                .createShader(area),
        );
    glow(const Alignment(1.1, -0.95), 1.2, Brand.beam.withValues(alpha: dark ? 0.24 : 0.34));
    glow(const Alignment(-1.2, 0.25), 1.1, Brand.tide.withValues(alpha: dark ? 0.32 : 0.20));
    glow(const Alignment(0.9, 1.1), 1.0, const Color(0xFF3B6BD6).withValues(alpha: dark ? 0.22 : 0.18));
  }

  @override
  bool shouldRepaint(_BackgroundPainter old) => old.dark != dark;
}

/// Frosted glass that blurs what is behind it. For the few surfaces content
/// scrolls under; use a `Card` for anything inside a list.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.color,
  });

  final Widget child;
  final BorderRadius borderRadius;

  /// Replaces the usual tint, for example over a dimmed page.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = GlassStyle.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [BoxShadow(color: style.shadow, blurRadius: 28, offset: const Offset(0, 10))],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color ?? style.bar,
              borderRadius: borderRadius,
              border: Border.all(color: style.edge),
            ),
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ),
      ),
    );
  }
}

/// A frosted sheet from the bottom of the screen. [builder] gets the scroll
/// controller to use, so the sheet can grow taller than the screen's half.
Future<T?> showGlassSheet<T>(BuildContext context, {String? title, required List<Widget> Function(BuildContext) builder}) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      barrierColor: const Color(0x660B1E4A),
      builder: (sheet) => Container(
        // Stays above the keyboard.
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        constraints: BoxConstraints(
          maxHeight: math.max(
            MediaQuery.sizeOf(sheet).height * 0.85,
            MediaQuery.viewInsetsOf(sheet).bottom == 0
                ? 0
                : MediaQuery.sizeOf(sheet).height - MediaQuery.viewPaddingOf(sheet).top - 8,
          ),
        ),
        child: Glass(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          color: Theme.of(sheet).colorScheme.surface.withValues(alpha: 0.9),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(top: 12, bottom: 12),
                    decoration: BoxDecoration(
                      color: Theme.of(sheet).colorScheme.onSurface.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(sheet).textTheme.titleLarge,
                    ),
                  ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: builder(sheet)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
