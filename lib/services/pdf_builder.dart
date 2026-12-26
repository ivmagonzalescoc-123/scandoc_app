// The pdf package can't write a picture from the disk into a PDF with a
// password. [_FileImage] can, and needs these two parts from its inside.
// ignore_for_file: implementation_imports
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/src/pdf/format/num.dart';
import 'package:pdf/src/pdf/obj/xobject.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../models.dart';
import 'layout.dart';
import 'page_text.dart';
import 'pdf_password.dart';
import 'stamps.dart';

const watermarkText = 'Scanned with ScanDoc - Free plan';
const watermarkSize = 7.0;
const watermarkOffset = 6.0;

/// A document in a PDF. With [watermark], its pages get the mark of the Free plan.
typedef PdfPart = ({ScanDocument doc, bool watermark});

/// Writes the PDF to a file, on a background isolate so large documents don't
/// freeze the UI. Only one page is in memory at a time: a book of hundreds of
/// pages would otherwise need more than the phone gives an app.
///
/// Free tier exports carry a small watermark at the bottom of every page.
/// With [textFont], recognized text is added invisibly over the scans so it can
/// be searched, selected and copied. [stampFonts] has the fonts of the
/// documents' own watermarks and page numbers. With [password], nobody can open
/// the file without it. Several [parts] go after each other, each on its own
/// paper and with its own page numbers.
Future<void> writePdf(
  List<PdfPart> parts,
  String rootPath,
  String path, {
  ByteData? textFont,
  Map<StampFont, ByteData> stampFonts = const {},
  String? password,
}) =>
    Isolate.run(
      () => writePdfHere(
        parts,
        rootPath,
        path,
        textFont: textFont,
        stampFonts: stampFonts,
        password: password,
      ),
    );

/// Like [writePdf], on the isolate that calls it. Leaves no file if it fails.
Future<void> writePdfHere(
  List<PdfPart> parts,
  String rootPath,
  String path, {
  ByteData? textFont,
  Map<StampFont, ByteData> stampFonts = const {},
  String? password,
}) async {
  final images = _ImageFile('$path.images');
  final output = File(path).openSync(mode: FileMode.write);
  var done = false;
  try {
    final stream = _FileStream(output);
    final pdf = _pdf(parts, rootPath, images, textFont: textFont, stampFonts: stampFonts);
    if (password != null) pdf.document.encryption = PdfPassword(pdf.document, password);
    await pdf.write(stream);
    stream.flush();
    done = true;
  } finally {
    output.closeSync();
    images.delete();
    if (!done) File(path).deleteSync();
  }
}

pw.Document _pdf(
  List<PdfPart> parts,
  String rootPath,
  _ImageFile images, {
  required ByteData? textFont,
  required Map<StampFont, ByteData> stampFonts,
}) {
  final title = parts.map((part) => part.doc.name).join(', ');
  final pdf = pw.Document(title: title, creator: 'ScanDoc', producer: 'ScanDoc');
  // Created on first use, so documents without text don't carry the font.
  PdfTtfFont? font;
  final stampFont = <StampFont, PdfTtfFont>{};
  PdfTtfFont fontOf(StampFont f) => stampFont[f] ??= PdfTtfFont(pdf.document, stampFonts[f]!);

  final pages = [
    for (final (:doc, :watermark) in parts)
      for (final (i, page) in doc.pages.indexed) (doc, watermark, i, page),
  ];
  for (final (doc, watermark, i, page) in pages) {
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
              if (!doc.stamps.isNone)
                pw.CustomPaint(
                  size: PdfPoint(l.pageWidth, l.pageHeight),
                  painter: (canvas, size) => _drawStamps(canvas, size, doc, i, fontOf),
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
        read: file.readAsBytesSync,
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
    read: () => images.read(at, length),
    params: const {'/Filter': PdfName('/FlateDecode')},
  );
}

class _LateImage extends pw.ImageProvider {
  _LateImage(
    this._pixelWidth,
    this._pixelHeight, {
    required this.length,
    required this.read,
    required this.params,
    PdfImageOrientation orientation = PdfImageOrientation.topLeft,
  }) : super(_pixelWidth, _pixelHeight, orientation, null);

  final int _pixelWidth, _pixelHeight, length;
  final Uint8List Function() read;

  /// How the data is stored, where it isn't a color JPEG.
  final Map<String, PdfName> params;

  @override
  PdfImage buildImage(pw.Context context, {int? width, int? height}) {
    final image = _FileImage(context.document, _pixelWidth, _pixelHeight, orientation, length, read);
    params.forEach((name, value) => image.params[name] = value);
    return image;
  }
}

/// Like `PdfImage.jpegStream`, which refuses to work in a PDF with a password.
class _FileImage extends PdfXObject implements PdfImage {
  _FileImage(PdfDocument pdf, this._pixelWidth, this._pixelHeight, this.orientation, this._length, this._read)
      : super(pdf, '/Image', isBinary: true) {
    params
      ..['/Width'] = PdfNum(_pixelWidth)
      ..['/Height'] = PdfNum(_pixelHeight)
      ..['/BitsPerComponent'] = const PdfNum(8)
      ..['/Name'] = PdfName(name)
      ..['/Intent'] = const PdfName('/RelativeColorimetric')
      ..['/Filter'] = const PdfName('/DCTDecode')
      ..['/ColorSpace'] = const PdfName('/DeviceRGB');
  }

  final int _pixelWidth, _pixelHeight, _length;
  final Uint8List Function() _read;

  @override
  final PdfImageOrientation orientation;

  @override
  int get width => orientation.index >= 4 ? _pixelHeight : _pixelWidth;

  @override
  int get height => orientation.index < 4 ? _pixelHeight : _pixelWidth;

  @override
  String get name => '/I$objser';

  @override
  void writeContent(PdfStream s) {
    final lock = pdfDocument.encryption;
    final length = lock == null ? _length : PdfPassword.lengthOf(_length);
    params['/Length'] = PdfNum(length);
    params.output(this, s);
    s.putString('stream\n');
    final data = _read();
    final written = lock == null ? data : lock.encrypt(data, this);
    if (written.length != length) throw StateError('The page image changed while the PDF was made');
    s
      ..putBytes(written)
      ..putString('\nendstream\n');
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

/// Draws the document's own watermark and page number.
void _drawStamps(PdfGraphics canvas, PdfPoint size, ScanDocument doc, int page, PdfTtfFont Function(StampFont) fontOf) {
  // Characters the font lacks would make the export fail.
  String known(PdfTtfFont font, String text) =>
      String.fromCharCodes(text.runes.map((r) => font.isRuneSupported(r) ? r : 0x20));
  double measure(StampFont f, String text) {
    final font = fontOf(f);
    return font.stringMetrics(known(font, text)).advanceWidth;
  }

  final placed = placeStamps(
    doc.stamps,
    page: page,
    pages: doc.pages.length,
    width: size.x,
    height: size.y,
    measure: measure,
  );
  for (final stamp in placed) {
    final font = fontOf(stamp.look.font);
    canvas
      ..saveContext()
      ..setGraphicState(PdfGraphicState(opacity: stamp.look.opacity / 100))
      ..setFillColor(PdfColor.fromInt(0xFF000000 | stamp.look.color))
      ..setTransform(
        Matrix4.identity()
          // PDF points count up from the bottom, and angles turn the other way.
          ..translateByDouble(stamp.x, size.y - stamp.y, 0, 1)
          ..rotateZ(-stamp.angle),
      )
      ..drawString(
        font,
        stamp.size,
        known(font, stamp.text),
        -measure(stamp.look.font, stamp.text) * stamp.size / 2,
        -stamp.size * stampBaseline,
      )
      ..restoreContext();
  }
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
