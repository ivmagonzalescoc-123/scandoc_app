import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

typedef NavItem = ({IconData icon, IconData selectedIcon, String label});

/// The tab bar. The icon of the open tab sits in a circle that rests in a notch
/// of the bar. Both slide along to the next tab, and the icons rise and sink as
/// the circle passes.
class NotchedNavBar extends StatelessWidget {
  const NotchedNavBar({super.key, required this.items, required this.index, required this.onSelected});

  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onSelected;

  /// Without the phone's own buttons below it.
  static const height = _overhang + _barHeight;

  static Color colorOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF172B5E) : Brand.navy;

  static const _barHeight = 68.0;
  static const _circle = 26.0;

  /// How far the center of the circle is below the top of the bar.
  static const _sink = 10.0;

  /// How far the circle stands out above the bar.
  static const _overhang = _circle - _sink;
  static const _iconSize = 24.0;
  static const _iconTop = 14.0;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = colorOf(context);
    final inset = MediaQuery.paddingOf(context).bottom;
    return RepaintBoundary(
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.5,
        child: SizedBox(
          height: height + inset,
          child: LayoutBuilder(
            builder: (context, box) {
              // On a wide screen the tabs stay together in the middle.
              final width = math.min(box.maxWidth - 32, 480.0);
              final left = (box.maxWidth - width) / 2;
              final tab = width / items.length;
              return TweenAnimationBuilder<double>(
                tween: Tween(end: index.toDouble()),
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 380),
                curve: Curves.easeOutCubic,
                builder: (context, at, _) {
                  final center = left + tab * (at + 0.5);
                  return Stack(
                    children: [
                      Positioned.fill(
                        top: _overhang,
                        child: CustomPaint(
                          painter: _BarPainter(center: center, color: color, edge: dark ? const Color(0x33FFFFFF) : null),
                        ),
                      ),
                      Positioned(
                        left: center - _circle,
                        top: 0,
                        // Keeps taps on the circle from reaching the page behind it.
                        child: AbsorbPointer(
                          child: Container(
                            width: _circle * 2,
                            height: _circle * 2,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: dark ? Border.all(color: const Color(0x33FFFFFF)) : null,
                              boxShadow: const [
                                BoxShadow(color: Color(0x330B1E4A), blurRadius: 10, offset: Offset(0, 3)),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: left,
                        top: _overhang,
                        width: width,
                        height: _barHeight,
                        child: Material(
                          type: MaterialType.transparency,
                          child: Row(
                            children: [
                              for (final (i, item) in items.indexed)
                                Expanded(child: _tab(i, item, (1 - (at - i).abs()).clamp(0.0, 1.0))),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  /// One tab. [near] is 1 while the circle is on it, and 0 from the next tab on.
  Widget _tab(int i, NavItem item, double near) {
    final up = Curves.easeInOut.transform(near);
    final color = Color.lerp(const Color(0xFFB4C4DC), Brand.beam, up)!;
    return Semantics(
      button: true,
      selected: i == index,
      child: InkWell(
        onTap: () {
          if (i != index) HapticFeedback.selectionClick();
          onSelected(i);
        },
        splashFactory: NoSplash.splashFactory,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            Positioned(
              // In the circle, the icon is centered on the circle's center.
              top: _iconTop + (_sink - _iconSize / 2 - _iconTop) * up,
              child: Icon(near > 0.5 ? item.selectedIcon : item.icon, size: _iconSize, color: color),
            ),
            Positioned.fill(
              top: 40,
              bottom: 4,
              child: Center(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The bar with round top corners and a notch around [center].
class _BarPainter extends CustomPainter {
  _BarPainter({required this.center, required this.color, this.edge});

  final double center;
  final Color color;
  final Color? edge;

  static const _corner = 28.0;

  /// The notch follows the circle with this much room around it.
  static const _notch = NotchedNavBar._circle + 5;

  /// How softly the top of the bar bends into the notch.
  static const _shoulder = 22.0;

  Path _path(Size size) {
    // The shoulders and the notch are parts of circles that touch each other,
    // so the outline has no corners.
    const drop = _shoulder - NotchedNavBar._sink;
    final reach = math.sqrt(math.pow(_notch + _shoulder, 2) - drop * drop);
    const share = _notch / (_notch + _shoulder);
    final touch = Offset(reach * share, NotchedNavBar._sink + drop * share);
    // Next to the first or last tab there is less room for the corner.
    final start = Radius.elliptical((center - reach).clamp(0.0, _corner), _corner);
    final end = Radius.elliptical((size.width - center - reach).clamp(0.0, _corner), _corner);
    const shoulder = Radius.circular(_shoulder);
    return Path()
      ..moveTo(0, size.height)
      ..lineTo(0, _corner)
      ..arcToPoint(Offset(start.x, 0), radius: start)
      ..lineTo(center - reach, 0)
      ..arcToPoint(Offset(center - touch.dx, touch.dy), radius: shoulder)
      ..arcToPoint(Offset(center + touch.dx, touch.dy), radius: const Radius.circular(_notch), clockwise: false)
      ..arcToPoint(Offset(center + reach, 0), radius: shoulder)
      ..lineTo(size.width - end.x, 0)
      ..arcToPoint(Offset(size.width, _corner), radius: end)
      ..lineTo(size.width, size.height)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _path(size);
    canvas.drawPath(
      path.shift(const Offset(0, -2)),
      Paint()
        ..color = const Color(0x260B1E4A)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawPath(path, Paint()..color = color);
    if (edge case final edge?) {
      canvas.drawPath(
        path,
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.center != center || old.color != color || old.edge != edge;
}
