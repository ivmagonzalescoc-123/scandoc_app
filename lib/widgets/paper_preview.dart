import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/layout.dart';
import '../services/pdf_builder.dart';
import '../services/stamp_painter.dart';
import '../state/documents_store.dart';

/// Draws a page on its paper exactly as it will be exported: same paper size,
/// rotation, watermark and page number, and (for free users) our own mark.
class PaperPreview extends StatelessWidget {
  const PaperPreview({
    super.key,
    required this.page,
    required this.pageSize,
    this.orientation = PaperOrientation.auto,
    required this.width,
    this.maxHeight,
    this.showWatermark = false,
    this.stamps = const Stamps(),
    this.index = 0,
    this.count = 1,
  });

  /// Page [index] of a document, counted from 0.
  PaperPreview.of(
    ScanDocument doc,
    this.index, {
    super.key,
    required this.width,
    this.maxHeight,
    this.showWatermark = false,
    Stamps? stamps,
  })  : page = doc.pages[index],
        pageSize = doc.pageSize,
        orientation = doc.orientation,
        stamps = stamps ?? doc.stamps,
        count = doc.pages.length;

  final ScanPage page;
  final PageSizeKey pageSize;
  final PaperOrientation orientation;

  /// Rendered width of the paper; the paper shrinks to fit [maxHeight].
  final double width;
  final double? maxHeight;
  final bool showWatermark;
  final Stamps stamps;

  /// Which page this is, counted from 0, of how many. For the page number.
  final int index, count;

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
          if (!stamps.isNone)
            Positioned.fill(
              child: ExcludeSemantics(
                child: CustomPaint(
                  painter: _StampPainter(stamps, index, count, Size(l.pageWidth, l.pageHeight)),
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

class _StampPainter extends CustomPainter {
  _StampPainter(this.stamps, this.index, this.count, this.paper);

  final Stamps stamps;
  final int index, count;

  /// Size of the paper in points.
  final Size paper;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / paper.width, size.height / paper.height);
    paintStamps(canvas, paper, stamps, page: index, pages: count);
  }

  @override
  bool shouldRepaint(_StampPainter old) =>
      old.stamps != stamps || old.index != index || old.count != count || old.paper != paper;
}

/// The first page of a document, small. One with a password only shows a lock.
class DocumentPicture extends StatelessWidget {
  const DocumentPicture(this.doc, {super.key});

  final ScanDocument doc;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 46,
        height: 60,
        child: Center(
          child: doc.lock != null
              ? const _LockedPage()
              : doc.pages.isEmpty
                  ? const Icon(Icons.description_outlined)
                  : PaperPreview.of(doc, 0, width: 44, maxHeight: 58),
        ),
      );
}

/// Stands for the first page of a document with a password.
class _LockedPage extends StatelessWidget {
  const _LockedPage();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Container(
      width: 42,
      height: 56,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Icon(Icons.lock, size: 20, color: color, semanticLabel: 'Locked with a password'),
    );
  }
}
