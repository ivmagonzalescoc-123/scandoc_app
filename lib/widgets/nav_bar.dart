import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

typedef NavItem = ({IconData icon, IconData selectedIcon, String label});

/// A button in the tab bar that does something, and is never open like a tab.
/// It can't be tapped while [onTap] is null.
typedef NavAction = ({IconData icon, String label, VoidCallback? onTap});

/// The tab bar. The open tab has a filled icon in another color, with nothing
/// behind it. The [action] comes after the first tab.
class NavBar extends StatelessWidget {
  const NavBar({super.key, required this.items, required this.index, required this.onSelected, this.action});

  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onSelected;
  final NavAction? action;

  /// Without the phone's own buttons below it.
  static const height = 70.0;

  static const _iconSize = 24.0;

  static Color colorOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF172B5E) : Brand.navy;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final inset = MediaQuery.paddingOf(context).bottom;
    return RepaintBoundary(
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.5,
        child: Container(
          height: height + inset,
          padding: EdgeInsets.only(bottom: inset),
          decoration: BoxDecoration(
            color: colorOf(context),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: dark ? Border.all(color: const Color(0x33FFFFFF)) : null,
            boxShadow: const [BoxShadow(color: Color(0x260B1E4A), blurRadius: 8, offset: Offset(0, -2))],
          ),
          child: LayoutBuilder(
            builder: (context, box) => Center(
              child: SizedBox(
                // On a wide screen the tabs stay together in the middle.
                width: math.min(box.maxWidth - 32, 480),
                child: Material(
                  type: MaterialType.transparency,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, item) in items.indexed) ...[
                        Expanded(child: _tab(context, i, item)),
                        if (action case final action? when i == 0) Expanded(child: _button(action)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int i, NavItem item) {
    final open = i == index;
    return Semantics(
      button: true,
      selected: open,
      child: InkWell(
        onTap: () {
          if (!open) HapticFeedback.selectionClick();
          onSelected(i);
        },
        splashFactory: NoSplash.splashFactory,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: open ? Brand.beam : const Color(0xFFB4C4DC)),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180),
          builder: (_, color, _) => _content(
            Icon(open ? item.selectedIcon : item.icon, size: _iconSize, color: color),
            item.label,
            color!,
            open ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  /// The [action], which stands out because it is what the app is for.
  Widget _button(NavAction action) => Semantics(
        button: true,
        enabled: action.onTap != null,
        child: InkWell(
          onTap: action.onTap == null
              ? null
              : () {
                  HapticFeedback.lightImpact();
                  action.onTap!();
                },
          splashFactory: NoSplash.splashFactory,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: Opacity(
            opacity: action.onTap == null ? 0.5 : 1,
            child: _content(
              Container(
                width: 48,
                height: 34,
                decoration: BoxDecoration(color: Brand.beam, borderRadius: BorderRadius.circular(13)),
                child: Icon(action.icon, size: _iconSize, color: Brand.navy),
              ),
              action.label,
              Colors.white,
              FontWeight.w700,
            ),
          ),
        ),
      );

  /// An icon with its name below it. The icons are all centered on one line, and
  /// so are the names. A long name gets smaller when there is little room.
  static Widget _content(Widget icon, String label, Color color, FontWeight weight) => Stack(
        children: [
          Positioned(top: 7, left: 0, right: 0, height: 34, child: Center(child: icon)),
          Positioned(
            top: 42,
            bottom: 5,
            left: 2,
            right: 2,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, maxLines: 1, style: TextStyle(fontSize: 12, fontWeight: weight, color: color)),
              ),
            ),
          ),
        ],
      );
}
