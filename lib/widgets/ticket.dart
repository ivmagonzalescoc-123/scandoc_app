import 'package:flutter/material.dart';

import '../theme.dart';

/// The side of a piece where the ticket tears off.
enum TearSide { top, right, bottom, left }

/// One piece of a ticket: rounded outside, with a notch at both ends of the
/// side it tears along. Put two next to each other to make a ticket.
class TicketPiece extends StatelessWidget {
  const TicketPiece({super.key, required this.tear, this.gradient, this.perforated = false, this.radius = 20, required this.child});

  final TearSide tear;

  /// Replaces the glass fill.
  final Gradient? gradient;

  /// Draws the dashed line. Set it on one of the two pieces.
  final bool perforated;

  /// How round the outer corners are.
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final glass = GlassStyle.of(context);
    return CustomPaint(
      painter: _TicketPainter(
        tear.index,
        glass.fill,
        gradient,
        gradient == null ? glass.edge : null,
        perforated ? Theme.of(context).colorScheme.outline.withValues(alpha: 0.6) : null,
        radius,
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class _TicketPainter extends CustomPainter {
  _TicketPainter(this.side, this.fill, this.gradient, this.edge, this.dashes, this.radius);

  static const _notch = 9.0;
  static const _directions = [Offset(1, 0), Offset(0, 1), Offset(-1, 0), Offset(0, -1)];

  final int side;
  final Color fill;
  final Gradient? gradient;
  final Color? edge, dashes;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    final corners = [area.topLeft, area.topRight, area.bottomRight, area.bottomLeft];
    final next = (side + 1) % 4;

    // Clockwise from one end of the torn side round to the other, so the
    // outline stays open there.
    final path = Path();
    for (var i = 1; i <= 4; i++) {
      final c = (side + i) % 4;
      final notched = c == side || c == next;
      final r = notched ? _notch : radius;
      final start = corners[c] - _directions[(c + 3) % 4] * r;
      final end = corners[c] + _directions[c] * r;
      i == 1 ? path.moveTo(start.dx, start.dy) : path.lineTo(start.dx, start.dy);
      path.arcToPoint(end, radius: Radius.circular(r), clockwise: !notched);
    }

    canvas.drawPath(
      path,
      gradient == null ? (Paint()..color = fill) : (Paint()..shader = gradient!.createShader(area)),
    );
    if (edge != null) {
      canvas.drawPath(
        path,
        Paint()
          ..color = edge!
          ..style = PaintingStyle.stroke,
      );
    }
    if (dashes != null) {
      final paint = Paint()
        ..color = dashes!
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round;
      final length = (corners[next] - corners[side]).distance;
      for (var at = _notch + 6; at + 5 < length - _notch; at += 10) {
        canvas.drawLine(corners[side] + _directions[side] * at, corners[side] + _directions[side] * (at + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_TicketPainter old) =>
      old.side != side || old.fill != fill || old.gradient != gradient || old.edge != edge || old.dashes != dashes || old.radius != radius;
}
