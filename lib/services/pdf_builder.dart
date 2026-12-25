import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../models.dart';
import 'layout.dart';
import 'page_text.dart';

const watermarkText = 'Scanned with ScanDoc - Free plan';
const watermarkSize = 7.0;
const watermarkOffset = 6.0;

/// Writes the PDF to a file, on a background isolate so large documents don't
/// freeze the UI. Only one page is in memory at a time: a book of hundreds of
/// pages would otherwise need more than the phone gives an app.
///
/// Free tier exports carry a small watermark at the bottom of every page.
/// With [textFont], recognized text is added invisibly over the scans so it can
/// be searched, selected and copied.
Future<void> writePdf(ScanDocument doc, String rootPath, String path, {required bool watermark, ByteData? textFont}) =>
    Isolate.run(() => writePdfHere(doc, rootPath, path, watermark: watermark, textFont: textFont));

/// Like [writePdf], on the isolate that calls it. Leaves no file if it fails.
Future<void> writePdfHere(
  ScanDocument doc,
  String rootPath,
  String path, {
  required bool watermark,
  ByteData? textFont,
}) async {
  final images = _ImageFile('$path.images');
  final output = File(path).openSync(mode: FileMode.write);
  var done = false;
  try {
    final stream = _FileStream(output);
    await _pdf(doc, rootPath, images, watermark: watermark, textFont: textFont).write(stream);
    stream.flush();
    done = true;
  } finally {
    output.closeSync();
    images.delete();
    if (!done) File(path).deleteSync();
  }
}

pw.Document _pdf(
  ScanDocument doc,
  String rootPath,
  _ImageFile images, {
  required bool watermark,
  ByteData? textFont,
}) {
  final pdf = pw.Document(title: doc.name, creator: 'ScanDoc', producer: 'ScanDoc');
  // Created on first use, so documents without text don't carry the font.
  PdfTtfFont? font;

  for (final page in doc.pages) {
    final image = _pageImage(File('$rootPath/${page.file}'), images);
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

  return pdf;
}

/// A page's picture. Its data is read from the disk when it is written.
pw.ImageProvider _pageImage(File file, _ImageFile images) {
  final bytes = file.readAsBytesSync();
  if (img.JpegDecoder().isValidFile(bytes)) {
    final info = PdfJpegInfo(bytes);
    // JPEGs go in the PDF as they are. The ones for printers have four colors,
    // and are converted below.
    if (!info.isCMYK) {
      return _LateImage(
        info.width!,
        info.height,
        length: bytes.length,
        orientation: info.orientation,
        write: (out) => out.putBytes(file.readAsBytesSync()),
        params: {if (!info.isRGB) '/ColorSpace': const PdfName('/DeviceGray')},
      );
    }
  }

  final image = img.decodeImage(bytes);
  if (image == null) throw const FormatException('This page image could not be read.');
  final rgba = image.convert(format: img.Format.uint8, numChannels: 4, noAnimation: true).toUint8List();
  // Without the see-through layer, on white like paper.
  final rgb = Uint8List(image.width * image.height * 3);
  for (var from = 0, to = 0; to < rgb.length; from += 4, to += 3) {
    final alpha = rgba[from + 3];
    for (var c = 0; c < 3; c++) {
      rgb[to + c] = alpha == 255 ? rgba[from + c] : (rgba[from + c] * alpha + 255 * (255 - alpha)) ~/ 255;
    }
  }
  final (at, length) = images.add(zlib.encode(rgb));
  return _LateImage(
    image.width,
    image.height,
    length: length,
    write: (out) => out.putBytes(images.read(at, length)),
    params: const {'/Filter': PdfName('/FlateDecode')},
  );
}

class _LateImage extends pw.ImageProvider {
  _LateImage(
    this._pixelWidth,
    this._pixelHeight, {
    required this.length,
    required this.write,
    required this.params,
    PdfImageOrientation orientation = PdfImageOrientation.topLeft,
  }) : super(_pixelWidth, _pixelHeight, orientation, null);

  final int _pixelWidth, _pixelHeight, length;
  final PdfImageStreamWriter write;

  /// How the data is stored, where it isn't a color JPEG.
  final Map<String, PdfName> params;

  @override
  PdfImage buildImage(pw.Context context, {int? width, int? height}) {
    final image = PdfImage.jpegStream(
      context.document,
      width: _pixelWidth,
      height: _pixelHeight,
      length: length,
      write: write,
      orientation: orientation,
    );
    params.forEach((name, value) => image.params[name] = value);
    return image;
  }
}

/// Keeps converted images on the disk until the PDF is written.
class _ImageFile {
  _ImageFile(String path) : _file = File(path);

  final File _file;
  RandomAccessFile? _open;

  (int at, int length) add(List<int> data) {
    final file = _open ??= _file.openSync(mode: FileMode.write);
    final at = file.lengthSync();
    file
      ..setPositionSync(at)
      ..writeFromSync(data);
    return (at, data.length);
  }

  Uint8List read(int at, int length) => (_open!..setPositionSync(at)).readSync(length);

  void delete() {
    if (_open == null) return;
    _open!.closeSync();
    _file.deleteSync();
  }
}

/// Writes to a file what the PDF package would keep in memory.
class _FileStream extends PdfStream {
  _FileStream(this._file);

  final RandomAccessFile _file;
  final _waiting = Uint8List(1 << 16);
  int _used = 0, _written = 0;

  void flush() {
    _file.writeFromSync(_waiting, 0, _used);
    _written += _used;
    _used = 0;
  }

  @override
  int get offset => _written + _used;

  @override
  void putByte(int s) {
    if (_used == _waiting.length) flush();
    _waiting[_used++] = s;
  }

  @override
  void putBytes(List<int> s) {
    if (_used + s.length > _waiting.length) flush();
    if (s.length > _waiting.length) {
      _file.writeFromSync(s);
      _written += s.length;
    } else {
      _waiting.setAll(_used, s);
      _used += s.length;
    }
  }

  @override
  void putStream(PdfStream s) => putBytes(s.output());

  // Only for digital signatures, which these PDFs don't have.
  @override
  void setBytes(int offset, Iterable<int> iterable) => throw UnsupportedError('Already written to the file');

  @override
  Uint8List output() => throw UnsupportedError('The PDF is in the file');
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
