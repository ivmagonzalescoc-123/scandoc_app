import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/layout.dart';
import '../services/pdf_builder.dart';
import '../state/documents_store.dart';

/// Draws a page on its paper exactly as it will be exported: same paper size,
/// rotation and (for free users) watermark.
class PaperPreview extends StatelessWidget {
  const PaperPreview({
    super.key,
    required this.page,
    required this.pageSize,
    this.orientation = PaperOrientation.auto,
    required this.width,
    this.maxHeight,
    this.showWatermark = false,
  });

  final ScanPage page;
  final PageSizeKey pageSize;
  final PaperOrientation orientation;

  /// Rendered width of the paper; the paper shrinks to fit [maxHeight].
  final double width;
  final double? maxHeight;
  final bool showWatermark;

  @override
  Widget build(BuildContext context) {
    final storage = context.read<DocumentsStore>().storage;
    final l = layoutPage(page, pageSize, orientation);
    var scale = width / l.pageWidth;
    if (maxHeight != null && l.pageHeight * scale > maxHeight!) scale = maxHeight! / l.pageHeight;

    final sideways = page.rotation == 90 || page.rotation == 270;
    final boxW = l.width * scale;
    final boxH = l.height * scale;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final fontSize = watermarkSize * scale;

    return Container(
      width: l.pageWidth * scale,
      height: l.pageHeight * scale,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(2),
        boxShadow: const [BoxShadow(color: Color(0x2E0F172A), blurRadius: 6, offset: Offset(0, 2))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            left: l.x * scale,
            top: l.y * scale,
            width: boxW,
            height: boxH,
            child: RotatedBox(
              quarterTurns: page.rotation ~/ 90,
              child: Image.file(
                storage.resolve(page.file),
                fit: BoxFit.fill,
                // Decode at display size so long documents don't use lots of memory.
                cacheWidth: math.max(1, ((sideways ? boxH : boxW) * dpr).round()),
                gaplessPlayback: true,
              ),
            ),
          ),
          if (showWatermark && fontSize >= 3)
            Positioned(
              left: 0,
              right: 0,
              bottom: watermarkOffset * scale - fontSize * 0.2,
              child: Text(
                watermarkText,
                textAlign: TextAlign.center,
                maxLines: 1,
                style: TextStyle(fontSize: fontSize, color: const Color(0xD96B7280), height: 1),
              ),
            ),
        ],
      ),
    );
  }
}
