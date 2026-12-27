import 'package:flutter/material.dart';

import '../services/exporter.dart';

/// A sheet of paper with a letter in the color people know the program by. It
/// is our own drawing: Microsoft's icons may not be used without asking.
class OfficeIcon extends StatelessWidget {
  const OfficeIcon(this.format, {super.key, this.size = 24});

  final ExportFormat format;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (letter, color) = format == ExportFormat.word ? ('W', const Color(0xFF1B5EBE)) : ('P', const Color(0xFFC8441B));
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: _Sheet(color),
        child: SizedBox.square(
          dimension: size,
          child: Align(
            alignment: const Alignment(-1, 0.45),
            child: Container(
              width: size * 0.62,
              height: size * 0.56,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(size * 0.12)),
              child: Text(
                letter,
                textScaler: TextScaler.noScaling,
                style: TextStyle(fontSize: size * 0.44, height: 1, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Sheet extends CustomPainter {
  const _Sheet(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width, left = s * 0.2, right = s * 0.94, top = s * 0.04, bottom = s * 0.96, fold = s * 0.24;
    final sheet = Path()
      ..moveTo(left, top)
      ..lineTo(right - fold, top)
      ..lineTo(right, top + fold)
      ..lineTo(right, bottom)
      ..lineTo(left, bottom)
      ..close();
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.07
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(sheet, Paint()..color = Colors.white)
      ..drawPath(sheet, line)
      ..drawPath(
        Path()
          ..moveTo(right - fold, top)
          ..lineTo(right - fold, top + fold)
          ..lineTo(right, top + fold),
        line,
      );
  }

  @override
  bool shouldRepaint(_Sheet old) => old.color != color;
}
