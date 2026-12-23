import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models.dart';
import 'layout.dart';

const watermarkText = 'Scanned with ScanDoc - Free plan';
const watermarkSize = 7.0;
const watermarkOffset = 6.0;

/// Builds the PDF on a background isolate so large documents don't freeze the UI.
/// Free tier exports carry a small watermark at the bottom of every page.
Future<Uint8List> buildPdf(ScanDocument doc, String rootPath, {required bool watermark}) =>
    Isolate.run(() => buildPdfSync(doc, rootPath, watermark: watermark));

Future<Uint8List> buildPdfSync(ScanDocument doc, String rootPath, {required bool watermark}) async {
  final pdf = pw.Document(title: doc.name, creator: 'ScanDoc', producer: 'ScanDoc');

  for (final page in doc.pages) {
    final image = pw.MemoryImage(File('$rootPath/${page.file}').readAsBytesSync());
    final l = layoutPage(page, doc.pageSize, doc.margin);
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
                    child: pw.Image(
                      image,
                      width: sideways ? l.height : l.width,
                      height: sideways ? l.width : l.height,
                      fit: pw.BoxFit.fill,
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
