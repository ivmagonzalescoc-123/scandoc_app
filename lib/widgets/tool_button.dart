import 'package:flutter/material.dart';

import '../theme.dart';
import 'common.dart';

/// A tool with its name below it, in a row of them on a dark bar. It is off
/// without [onTap].
class ToolButton extends StatelessWidget {
  const ToolButton(
    this.icon,
    this.label,
    this.onTap, {
    super.key,
    this.active = false,
    this.locked = false,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active, locked, danger;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? Colors.white38
        : active
            ? Brand.beam
            : danger
                ? Theme.of(context).colorScheme.error
                : Colors.white;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, color: color),
                  if (locked) const Positioned(top: -5, right: -8, child: PremiumLock()),
                ],
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: TextStyle(fontSize: 11, color: color)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
