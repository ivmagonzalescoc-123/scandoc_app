import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

typedef NavItem = ({IconData icon, IconData selectedIcon, String label});

/// A round bar that floats above the bottom of the page, for the tabs and for the
/// tools that take their place. The page scrolls on behind it.
class Island extends StatelessWidget {
  const Island({super.key, required this.child, this.width = 480});

  final Widget child;

  /// How wide it is, if the screen has that much room.
  final double width;

  static const barHeight = 68.0;

  /// With the room around it, but without the phone's own buttons below it.
  static const height = _above + barHeight + _below;
  static const _above = 8.0, _below = 10.0, _beside = 16.0;

  static Color colorOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF172B5E) : Brand.navy;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final page = dark ? const Color(0xFF0A1431) : const Color(0xFFDAE6F4);
    return SizedBox(
      height: height + MediaQuery.paddingOf(context).bottom,
      child: Stack(
        children: [
          // The list fades away behind it, so that its text stays easy to read.
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [page.withValues(alpha: 0), page.withValues(alpha: 0.92)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: _beside,
            right: _beside,
            bottom: _below + MediaQuery.paddingOf(context).bottom,
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: barHeight, maxWidth: width),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorOf(context),
                    borderRadius: BorderRadius.circular(barHeight / 2),
                    border: Border.all(color: Color(dark ? 0x33FFFFFF : 0x1FFFFFFF)),
                    boxShadow: const [BoxShadow(color: Color(0x4D0B1E4A), blurRadius: 24, offset: Offset(0, 8))],
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(barHeight / 2),
                    clipBehavior: Clip.antiAlias,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The tabs, in an [Island]. A circle is behind the icon of the open one. It
/// stretches to the next tab, like a drop, and becomes a circle again there.
class IslandNavBar extends StatelessWidget {
  const IslandNavBar({super.key, required this.items, required this.index, required this.onSelected});

  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onSelected;

  static const _circle = 40.0, _circleTop = 6.0;

  /// Left and right of all tabs, inside the round ends.
  static const _ends = 10.0;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.4,
          child: Island(
            width: _ends * 2 + 88 * items.length,
            child: LayoutBuilder(
              builder: (context, box) {
                final tab = (box.maxWidth - _ends * 2) / items.length;
                // The side in front is faster than the one behind.
                return _follow(context, 280, Curves.easeOutCubic, (front) {
                  return _follow(context, 460, const Cubic(0.45, 0, 0.15, 1.12), (behind) {
                    final from = math.min(front, behind), to = math.max(front, behind);
                    final long = tab * (to - from), thin = math.min(8.0, long * 0.12);
                    return SizedBox(
                      height: Island.barHeight,
                      child: Stack(
                        children: [
                          Positioned(
                            left: _ends + tab * (from + 0.5) - _circle / 2,
                            top: _circleTop + thin / 2,
                            width: long + _circle,
                            height: _circle - thin,
                            child: const DecoratedBox(
                              key: ValueKey('circle'),
                              decoration: ShapeDecoration(
                                color: Brand.beam,
                                shape: StadiumBorder(),
                                shadows: [BoxShadow(color: Color(0x5900C8F5), blurRadius: 12)],
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: _ends),
                            child: Row(
                              children: [
                                for (final (i, item) in items.indexed)
                                  Expanded(
                                    child: _tab(i, item, 1 - (math.max(from - i, i - to) / 0.45).clamp(0.0, 1.0)),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  });
                });
              },
            ),
          ),
        ),
      );

  /// Moves to the open tab, also from halfway to another one.
  Widget _follow(BuildContext context, int ms, Curve curve, Widget Function(double at) build) =>
      TweenAnimationBuilder<double>(
        tween: Tween(end: index.toDouble()),
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: ms),
        curve: curve,
        builder: (_, at, _) => build(at),
      );

  /// One tab. [lit] is 1 while the circle is behind its icon.
  Widget _tab(int i, NavItem item, double lit) {
    const resting = Color(0xFFB4C4DC);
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
        child: Column(
          children: [
            const SizedBox(height: _circleTop),
            SizedBox(
              height: _circle,
              child: Transform.scale(
                scale: 0.94 + 0.1 * lit,
                child: Icon(
                  lit > 0.5 ? item.selectedIcon : item.icon,
                  size: 24,
                  color: Color.lerp(resting, Brand.navy, lit),
                ),
              ),
            ),
            Expanded(
              // Staff have five tabs. On a small phone the longest name is a bit smaller,
              // and never touches the one beside it.
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      item.label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.1,
                        fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                        color: Color.lerp(resting, Colors.white, lit),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}
