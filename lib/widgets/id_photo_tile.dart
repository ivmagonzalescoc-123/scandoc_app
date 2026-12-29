import 'package:flutter/material.dart';

import '../services/pixels.dart';
import '../state/id_photo_store.dart';

/// A finished ID photo like a print: straight corners and a thin edge. It is on
/// gray and white squares if it has no background.
class IdPhotoPrint extends StatelessWidget {
  const IdPhotoPrint(this.photo, {super.key, this.width});

  final KeptIdPhoto photo;

  /// How wide it is opened, for a small picture. Null opens it as it is.
  final int? width;

  @override
  Widget build(BuildContext context) => AspectRatio(
        // Known before the picture is open, so nothing moves when it is.
        aspectRatio: photo.aspect,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: Colors.white,
            boxShadow: [BoxShadow(color: Color(0x240B1E4A), blurRadius: 10, offset: Offset(0, 3))],
          ),
          position: DecorationPosition.background,
          child: CustomPaint(
            painter: photo.isSeeThrough ? const _Squares() : null,
            foregroundPainter: const _Edge(),
            child: Image.file(
              photo.file,
              fit: BoxFit.cover,
              cacheWidth: width,
              // The old one stays until the new one is open.
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const Icon(
                Icons.broken_image_outlined,
                color: Color(0xFF47597A),
                semanticLabel: 'This photo could not be opened',
              ),
            ),
          ),
        ),
      );
}

class _Squares extends CustomPainter {
  const _Squares();

  @override
  void paint(Canvas canvas, Size size) => paintCheckered(canvas, Offset.zero & size, side: size.width < 160 ? 7 : 12);

  @override
  bool shouldRepaint(_Squares old) => false;
}

class _Edge extends CustomPainter {
  const _Edge();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5
          ..color = const Color(0x4D0B1E4A),
      );

  @override
  bool shouldRepaint(_Edge old) => false;
}

/// One photo in the list, with its size on paper below it.
class IdPhotoTile extends StatelessWidget {
  const IdPhotoTile(this.photo, {super.key, required this.onTap});

  final KeptIdPhoto photo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final size = photo.plan?.size.label ?? 'Finished';
    final day = MaterialLocalizations.of(context).formatFullDate(photo.madeAt);
    return Semantics(
      button: true,
      label: 'ID photo, $size, $day',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IdPhotoPrint(photo, width: 360),
            const SizedBox(height: 8),
            // There is little room. It is written large on the photo's own page.
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Text(
                size,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  letterSpacing: 0,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
