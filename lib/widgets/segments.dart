import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A few choices beside each other, of which one is on. The light part slides to
/// what someone taps, and can be dragged there.
class Segments<T extends Object> extends StatelessWidget {
  const Segments({super.key, required this.choices, required this.selected, required this.onChanged});

  final Map<T, String> choices;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme, dark = Theme.of(context).brightness == Brightness.dark;
    return CupertinoSlidingSegmentedControl<T>(
      groupValue: selected,
      padding: const EdgeInsets.all(3),
      backgroundColor: colors.onSurface.withValues(alpha: dark ? 0.12 : 0.08),
      thumbColor: dark ? const Color(0xFF3A5583) : Colors.white,
      onValueChanged: (value) {
        if (value == null || value == selected) return;
        HapticFeedback.selectionClick();
        onChanged(value);
      },
      children: {
        for (final MapEntry(key: value, value: name) in choices.entries)
          value: ConstrainedBox(
            // With the edge around it, 44 is enough for any finger.
            constraints: const BoxConstraints(minWidth: 96, minHeight: 38),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    name,
                    maxLines: 1,
                    style: TextStyle(
                      fontFamily: 'Figtree',
                      fontSize: 14,
                      letterSpacing: 0,
                      fontWeight: value == selected ? FontWeight.w700 : FontWeight.w500,
                      color: colors.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
      },
    );
  }
}
