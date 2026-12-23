import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../models.dart';
import 'layout.dart';
import 'page_text.dart';

const watermarkText = 'Scanned with ScanDoc - Free plan';
const watermarkSize = 7.0;
const watermarkOffset = 6.0;

/// Builds the PDF on a background isolate so large documents don't freeze the UI.
/// Free tier exports carry a small watermark at the bottom of every page.
/// With [textFont], recognized text is added invisibly over the scans so it can
/// be searched, selected and copied.
Future<Uint8List> buildPdf(ScanDocument doc, String rootPath, {required bool watermark, ByteData? textFont}) =>
    Isolate.run(() => buildPdfSync(doc, rootPath, watermark: watermark, textFont: textFont));

Future<Uint8List> buildPdfSync(
  ScanDocument doc,
  String rootPath, {
  required bool watermark,
  ByteData? textFont,
}) async {
  final pdf = pw.Document(title: doc.name, creator: 'ScanDoc', producer: 'ScanDoc');
  // Created on first use, so documents without text don't carry the font.
  PdfTtfFont? font;

  for (final page in doc.pages) {
    final image = pw.MemoryImage(File('$rootPath/${page.file}').readAsBytesSync());
    final l = layoutPage(page, doc.pageSize, doc.orientation);
    final text = textFont == null ? const <PageTextLine>[] : readPageText(rootPath, page) ?? const [];
    if (text.isNotEmpty) font ??= PdfTtfFont(pdf.document, textFont!);
    final sideways = page.rotation == 90 || page.rotation == 270;

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(l.pageWidth, l.pageHeight),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.SizedBox(
          width: l.pageWidth,
          height: l.pageHeight,
          child: pw.Stack(
            children: [
              pw.Positioned(
                left: l.x,
                top: l.y,
                child: pw.SizedBox(
                  width: l.width,
                  height: l.height,
                  // PDF angles turn counter-clockwise; our rotation is clockwise.
                  child: pw.Transform.rotateBox(
                    angle: -page.rotation * math.pi / 180,
                    // The text is drawn inside the rotated box, so it turns with the image.
                    child: pw.CustomPaint(
                      foregroundPainter: (canvas, size) {
                        for (final line in text) {
                          _drawHiddenLine(canvas, font!, line, size.x / page.width, size.y / page.height, size.y);
                        }
                      },
                      child: pw.Image(
                        image,
                        width: sideways ? l.height : l.width,
                        height: sideways ? l.width : l.height,
                        fit: pw.BoxFit.fill,
                      ),
                    ),
                  ),
                ),
              ),
              if (watermark)
                pw.Positioned(
                  left: 0,
                  right: 0,
                  bottom: watermarkOffset,
                  child: pw.Center(
                    child: pw.Text(
                      watermarkText,
                      style: pw.TextStyle(fontSize: watermarkSize, color: PdfColor.fromInt(0xD96B7280)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  return pdf.save();
}

/// Draws one line of invisible text, stretched to cover the same line in the scan.
void _drawHiddenLine(PdfGraphics canvas, PdfTtfFont font, PageTextLine line, double sx, double sy, double height) {
  // Characters the font lacks would make the export fail.
  final text = String.fromCharCodes(line.text.runes.map((r) => font.isRuneSupported(r) ? r : 0x20)).trim();
  if (text.isEmpty) return;

  // Image pixels count down from the top; PDF points count up from the bottom.
  math.Point<double> toPdf(math.Point<num> p) => math.Point(p.x * sx, height - p.y * sy);
  final start = toPdf(line.bottomLeft);
  final across = toPdf(line.topRight) - toPdf(line.topLeft);
  final size = start.distanceTo(toPdf(line.topLeft));
  final width = across.magnitude;
  final natural = font.stringMetrics(text).advanceWidth * size;
  if (size <= 0 || width <= 0 || natural <= 0) return;

  canvas
    ..saveContext()
    ..setTransform(
      Matrix4.identity()
        ..translateByDouble(start.x, start.y, 0, 1)
        ..rotateZ(math.atan2(across.y, across.x))
        ..scaleByDouble(width / natural, 1, 1, 1),
    )
    // Raised a little so letters like g and p stay inside the line.
    ..drawString(font, size, text, 0, size * 0.2, mode: PdfTextRenderingMode.invisible)
    ..restoreContext();
}
