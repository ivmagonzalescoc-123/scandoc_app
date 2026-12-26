import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import 'layout.dart';
import 'storage.dart';

const _mm = 72 / 25.4;

/// A photo size, in points.
enum PhotoSize {
  oneInch('1 × 1 in', 72, 72),
  twoInch('2 × 2 in', 144, 144),
  passport('Passport', 35 * _mm, 45 * _mm),
  both('2 × 2 and 1 × 1', 144, 144);

  const PhotoSize(this.label, this.width, this.height);

  final String label;
  final double width, height;

  double get aspect => width / height;

  /// What one copy is made of.
  List<Size> get pieces => this == PhotoSize.both
      ? const [Size(144, 144), Size(144, 144), Size(72, 72), Size(72, 72), Size(72, 72), Size(72, 72)]
      : [Size(width, height)];
}

/// Papers people print ID photos on. Photo paper is printed to its edges, but
/// most printers can't do that on plain paper.
enum PhotoPaper {
  photo('4R (4 × 6 in)', PageSizeKey.photo4x6, margin: 0, gap: 0),
  a4('A4', PageSizeKey.a4, margin: 6 * _mm, gap: 2 * _mm),
  letter('Letter', PageSizeKey.letter, margin: 6 * _mm, gap: 2 * _mm);

  const PhotoPaper(this.label, this.size, {required this.margin, required this.gap});

  final String label;
  final PageSizeKey size;
  final double margin, gap;
}

typedef PhotoSheet = ({Size paper, List<Rect> photos});

/// Where [copies] go on the paper, or null if they don't fit. Turns the paper if
/// they only fit that way.
PhotoSheet? layoutPhotos(PhotoSize size, PhotoPaper paper, int copies) {
  final (short, long) = paperSizes[paper.size]!;
  // Larger photos first, so the small ones fill what is left.
  final pieces = [for (var i = 0; i < copies; i++) ...size.pieces]
    ..sort((a, b) => b.height.compareTo(a.height));
  for (final sheet in [Size(short, long), Size(long, short)]) {
    final photos = _rows(pieces, sheet, paper);
    if (photos != null) return (paper: sheet, photos: photos);
  }
  return null;
}

List<Rect>? _rows(List<Size> pieces, Size sheet, PhotoPaper paper) {
  const slack = 0.01;
  final right = sheet.width - paper.margin + slack, bottom = sheet.height - paper.margin + slack;
  final photos = <Rect>[];
  var x = paper.margin, y = paper.margin, row = 0.0;
  for (final piece in pieces) {
    if (x + piece.width > right) {
      x = paper.margin;
      y += row + paper.gap;
      row = 0;
    }
    if (x + piece.width > right || y + piece.height > bottom) return null;
    photos.add(Offset(x, y) & piece);
    x += piece.width + paper.gap;
    row = math.max(row, piece.height);
  }
  return photos;
}

/// How many copies fill the paper.
int mostCopies(PhotoSize size, PhotoPaper paper) {
  var n = 1;
  while (layoutPhotos(size, paper, n + 1) != null) {
    n++;
  }
  return n;
}

/// Takes a photo with the phone's own camera app, so ScanDoc needs no camera
/// permission. Null if cancelled.
Future<Uint8List?> takePhoto() async {
  final photo = await ImagePicker().pickImage(source: ImageSource.camera);
  if (photo == null) return null;
  final bytes = await photo.readAsBytes();
  try {
    await File(photo.path).delete();
  } on FileSystemException {
    // Android clears it with the app's cache.
  }
  return bytes;
}

/// Opens a photo upright, and not larger than prints need.
Future<ui.Image> openPhoto(Uint8List photo, {int longest = 2400}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(photo);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final scale = math.min(1.0, longest / math.max(width, height));
      return ui.TargetImageSize(width: math.max(1, (width * scale).round()), height: math.max(1, (height * scale).round()));
    },
  );
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  return image;
}

/// The person without what is behind them, or null if nobody was found. Uses
/// Google's tool on the phone.
Future<ui.Image?> cutOutPerson(ui.Image photo) async {
  // The tool looks at a small picture anyway.
  final scale = math.min(1.0, 640 / math.max(photo.width, photo.height));
  final small = await _draw(
    math.max(1, (photo.width * scale).round()),
    math.max(1, (photo.height * scale).round()),
    (canvas, size) => canvas.drawImageRect(photo, _whole(photo), Offset.zero & size, _smooth),
  );
  final png = (await small.toByteData(format: ui.ImageByteFormat.png))!;
  small.dispose();
  final file = File('${(await getTemporaryDirectory()).path}/id-photo-${newId()}.png');
  await file.writeAsBytes(png.buffer.asUint8List(), flush: true);

  final segmenter = SelfieSegmenter(mode: SegmenterMode.single);
  final SegmentationMask? mask;
  try {
    mask = await segmenter.processImage(InputImage.fromFilePath(file.path));
  } finally {
    await segmenter.close();
    await file.delete();
  }
  return mask == null ? null : cutOut(photo, mask.confidences, mask.width, mask.height);
}

/// Cuts out what the tool is sure of, from 0 to 1 for each pixel of a small
/// picture of the photo. Null if there is hardly a person in it.
Future<ui.Image?> cutOut(ui.Image photo, List<double> sure, int width, int height) async {
  final alpha = maskAlpha(sure);
  if (alpha == null) return null;
  final shape = await _fromPixels(alpha, width, height);
  final inside = await _fromPixels(maskAlpha(sure, from: 0.8, to: 0.95) ?? alpha, width, height);
  void keep(Canvas canvas, Size size, ui.Image mask) => canvas.drawImageRect(
        mask,
        _whole(mask),
        Offset.zero & size,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..filterQuality = FilterQuality.medium,
      );
  final core = await _draw(photo.width, photo.height, (canvas, size) {
    canvas.drawImage(photo, Offset.zero, Paint());
    keep(canvas, size, inside);
  });
  // The soft edge still has the old background in it, which would stay as a
  // thin line. So it gets the colors from just inside: the sure part, moved a
  // little to all sides, the nearest on top.
  final reach = math.max(photo.width, photo.height) * 0.01;
  final person = await _draw(photo.width, photo.height, (canvas, size) {
    canvas.drawImage(photo, Offset.zero, Paint());
    for (final far in const [1.0, 0.66, 0.33]) {
      for (var i = 0; i < 12; i++) {
        canvas.drawImage(core, Offset.fromDirection(i * math.pi / 6, reach * far), Paint());
      }
    }
    canvas.drawImage(core, Offset.zero, Paint());
    keep(canvas, size, shape);
  });
  for (final image in [shape, inside, core]) {
    image.dispose();
  }
  return person;
}

/// Turns how sure the tool is of each pixel into how visible it is, as white
/// RGBA pixels: not at all up to [from], completely after [to]. Null if hardly
/// anything is left.
Uint8List? maskAlpha(List<double> sure, {double from = 0.35, double to = 0.75}) {
  final pixels = Uint8List(sure.length * 4);
  var visible = 0;
  for (final (i, value) in sure.indexed) {
    // Soft edges, but nothing left of a background it is unsure about.
    final t = ((value - from) / (to - from)).clamp(0.0, 1.0);
    final a = (t * t * (3 - 2 * t) * 255).round();
    if (a > 127) visible++;
    pixels.fillRange(i * 4, i * 4 + 4, a);
  }
  return visible < sure.length * 0.03 ? null : pixels;
}

/// One photo as a JPEG, for forms on the internet: 600 pixels wide.
Future<Uint8List> singlePhoto(ui.Image photo, Rect crop, PhotoSize size, Color? background) async {
  const width = 600;
  final height = (width / size.aspect).round();
  final image = await _draw(width, height, (canvas, area) => _drawPhoto(canvas, Offset.zero & area, photo, crop, background));
  return _jpeg(image);
}

/// The whole sheet as a JPEG at 300 dots per inch. [crop] is the part of the
/// photo to use, from 0 to 1.
Future<Uint8List> photoSheet(ui.Image photo, Rect crop, PhotoSheet sheet, Color? background) async {
  const scale = 300 / 72;
  final image = await _draw(
    (sheet.paper.width * scale).round(),
    (sheet.paper.height * scale).round(),
    (canvas, size) {
      canvas
        ..drawColor(const Color(0xFFFFFFFF), BlendMode.src)
        ..scale(size.width / sheet.paper.width, size.height / sheet.paper.height);
      for (final place in sheet.photos) {
        _drawPhoto(canvas, place, photo, crop, background);
      }
      // Thin lines to cut along, also between photos on white.
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = const Color(0xFFB0B7C3);
      for (final place in sheet.photos) {
        canvas.drawRect(place, line);
      }
    },
  );
  return _jpeg(image);
}

void _drawPhoto(Canvas canvas, Rect place, ui.Image photo, Rect crop, Color? background) {
  final from = Rect.fromLTRB(
    crop.left * photo.width,
    crop.top * photo.height,
    crop.right * photo.width,
    crop.bottom * photo.height,
  );
  canvas
    ..drawRect(place, Paint()..color = background ?? const Color(0xFFFFFFFF))
    ..drawImageRect(photo, from, place, _smooth);
}

final _smooth = Paint()..filterQuality = FilterQuality.medium;

Rect _whole(ui.Image image) => Offset.zero & Size(image.width.toDouble(), image.height.toDouble());

Future<ui.Image> _draw(int width, int height, void Function(Canvas canvas, Size size) draw) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder), Size(width.toDouble(), height.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Future<ui.Image> _fromPixels(Uint8List rgba, int width, int height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final description =
      ui.ImageDescriptor.raw(buffer, width: width, height: height, pixelFormat: ui.PixelFormat.rgba8888);
  final codec = await description.instantiateCodec();
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  description.dispose();
  buffer.dispose();
  return image;
}

Future<Uint8List> _jpeg(ui.Image image) async {
  final pixels = (await image.toByteData())!;
  final (width, height) = (image.width, image.height);
  image.dispose();
  return Storage.encodeJpeg(pixels, width, height);
}
