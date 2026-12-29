import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;

import '../models.dart';
import 'attire.dart';
import 'cut_out.dart';
import 'face.dart';
import 'layout.dart';
import 'marks.dart';
import 'matte.dart';
import 'pixels.dart';
import 'storage.dart';

const _mm = 72 / 25.4;

/// A photo size, in points.
enum PhotoSize {
  oneInch('1 × 1 in', 72, 72),
  twoInch('2 × 2 in', 144, 144),
  passport('Passport', 35 * _mm, 45 * _mm, note: '3.5 × 4.5 cm, also for the Civil Service'),
  oneHalf('1.5 × 1.5 in', 108, 108),
  long('3.3 × 4.8 cm', 33 * _mm, 48 * _mm),
  large('5 × 7 cm', 50 * _mm, 70 * _mm),
  wallet('Wallet', 180, 252, note: '2.5 × 3.5 in'),
  both('2 × 2 and 1 × 1', 144, 144, note: 'Each set has two 2 × 2 and four 1 × 1 photos.'),
  all('Passport, 2 × 2 and 1 × 1', 144, 144, note: 'Each set has two passport, two 2 × 2 and four 1 × 1 photos.');

  const PhotoSize(this.label, this.width, this.height, {this.note});

  final String label;
  final double width, height;
  final String? note;

  double get aspect => width / height;

  /// How much of the height the head gets at first, with its hair, so that the neck
  /// and the shoulders are on the photo too. Official photos show more of the face.
  double get head => aspect < 0.85 && this != wallet ? 0.6 : 0.56;

  bool get isSet => this == both || this == all;

  /// The photo that is saved alone. Of a set, that is the large one.
  PhotoSize get single => isSet ? twoInch : this;

  /// What one copy is made of.
  List<Size> get pieces => [
        if (this == all) ...[for (var i = 0; i < 2; i++) Size(passport.width, passport.height)],
        if (isSet) ...const [Size(144, 144), Size(144, 144), Size(72, 72), Size(72, 72), Size(72, 72), Size(72, 72)]
        else Size(width, height),
      ];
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

/// Takes a photo with the phone's own camera app, for phones where `FaceCamera`
/// doesn't work. Null if cancelled. Not every camera app listens to [selfie].
Future<Uint8List?> takePhoto({bool selfie = false}) async {
  final photo = await ImagePicker().pickImage(
    source: ImageSource.camera,
    preferredCameraDevice: selfie ? CameraDevice.front : CameraDevice.rear,
  );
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
Future<ui.Image> openPhoto(Uint8List photo, {int longest = 1800}) => openImage(photo, longest: longest);

/// What was cut out of a photo, all as large as it. The automatic ones are there
/// when someone corrected them by hand.
typedef PortraitPictures = ({
  ui.Image? person,
  ui.Image? bare,
  ui.Image? automaticPerson,
  ui.Image? automaticBare,
});

/// What was measured in a photo.
typedef PortraitFacts = ({HeadPlace head, double top, BodyShape? body});

/// A photo of a person, and all that was found in it. It is studied once, however
/// often the clothes and the background are changed.
class Portrait {
  Portrait(
    this.photo, {
    this.face,
    this._findPerson = findPerson,
    this._findParts = findParts,
  }) : _place = null;

  /// One that was kept, with everything that was found in it then. [facts] are
  /// null if ScanDoc was stopped before they were kept.
  Portrait.again(this.photo, PortraitFacts? facts, PortraitPictures pictures)
      : face = null,
        _place = facts?.head,
        _findPerson = findPerson,
        _findParts = findParts {
    _person = pictures.person;
    _bare = pictures.bare;
    _automaticPerson = pictures.automaticPerson;
    _automaticBare = pictures.automaticBare;
    _body = facts?.body;
    _top = facts?.top ?? _top;
    if (_person != null) _cutting = Future.value(true);
    if (_bare != null) _taking = Future.value(true);
  }

  /// Belongs to this portrait, which disposes of it.
  final ui.Image photo;
  final FaceShape? face;
  final HeadPlace? _place;
  final Future<PersonMask?> Function(ui.Image photo) _findPerson;
  final Future<PartsMask> Function(ui.Image photo, HeadPlace head) _findParts;

  bool get isClosed => _closed;
  bool _closed = false;

  PortraitFacts get facts => (head: head, top: _top, body: _body);

  /// These can be replaced and disposed of at any time.
  PortraitPictures get pictures => (
        person: _person,
        bare: _bare,
        automaticPerson: _automaticPerson,
        automaticBare: _automaticBare,
      );

  Size get size => Size(photo.width.toDouble(), photo.height.toDouble());

  /// Without a face this is only a guess, which people can correct.
  HeadPlace get head =>
      _place ??
      face?.place ??
      (chinX: photo.width / 2, chinY: photo.height * 0.56, size: math.min(photo.width * 0.6, photo.height * 0.42), lean: 0);

  /// The person without what is behind them, after [cutOut]. As large as the photo.
  ui.Image? get person => _person;
  ui.Image? _person;

  /// Only the head and the neck, for other clothes, after [takeHead].
  ui.Image? get bare => _bare;
  ui.Image? _bare;

  /// How ScanDoc cut them out, when they were corrected by hand after that.
  ui.Image? _automaticPerson, _automaticBare;

  /// How wide the neck and the shoulders are, after [takeHead].
  BodyShape? get body => _body;
  BodyShape? _body;

  /// Where the hair ends, in heads from the chin, so below 0.
  double get top => _top;
  double _top = -1.1;

  /// Cuts the person out. False if nobody was found.
  Future<bool> cutOut() => _cutting ??= _again(_cutPerson(), () => _cutting = null);
  Future<bool>? _cutting;

  /// Takes the clothes away too. False if nobody was found.
  Future<bool> takeHead() => _taking ??= _again(_cutHead(), () => _taking = null);
  Future<bool>? _taking;

  /// After an error, such as too little memory, it can be tried again.
  static Future<bool> _again(Future<bool> work, VoidCallback forget) =>
      work..then((_) {}, onError: (_) => forget());

  Future<bool> _cutPerson() async {
    final mask = await _findPerson(photo);
    if (mask == null || _closed) return false;
    final pixels = (await photo.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    if (_closed) return false;
    final cut = await _personOf(pixels, photo.width, photo.height, mask, head);
    if (cut == null || _closed) return false;
    final image = await pictureOf(cut.rgba, photo.width, photo.height);
    if (_closed) {
      image.dispose();
      return false;
    }
    _person = image;
    _top = cut.top;
    return true;
  }

  Future<bool> _cutHead() async {
    if (!await cutOut() || _closed) return false;
    final parts = await _findParts(photo, head);
    if (_closed) return false;
    final pixels = (await _person!.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    if (_closed) return false;
    final (rgba, body) = await _headOf(pixels, photo.width, photo.height, parts, head);
    final image = await pictureOf(rgba, photo.width, photo.height);
    if (_closed) {
      image.dispose();
      return false;
    }
    _bare = image;
    _body = body;
    return true;
  }

  // Static, so the isolates only get what they need.
  static Future<({Uint8List rgba, double top})?> _personOf(
    ByteData pixels,
    int width,
    int height,
    PersonMask mask,
    HeadPlace head,
  ) =>
      Isolate.run(() {
        final person = cutPerson(pixels.buffer.asUint8List(), width, height, mask.sure, mask.width, mask.height);
        if (person == null) return null;
        final top = topOf(person, head.chinX, head.size * 0.25);
        return (
          rgba: premultiplied(person.rgba),
          top: top == null ? -1.08 : ((top - head.chinY) / head.size).clamp(-1.45, -0.95),
        );
      });

  static Future<(Uint8List, BodyShape)> _headOf(
    ByteData pixels,
    int width,
    int height,
    PartsMask parts,
    HeadPlace head,
  ) =>
      Isolate.run(() {
        final (cut, body) = keepHead((rgba: pixels.buffer.asUint8List(), width: width, height: height), head, parts);
        return (premultiplied(cut.rgba), body);
      });

  /// Uses what someone corrected by hand: the head for other clothes if [bare], or
  /// else the whole person. [image] belongs to this portrait then.
  void correct(ui.Image image, {required bool bare}) {
    if (bare) {
      if (_automaticBare != null) _bare?.dispose();
      _automaticBare ??= _bare;
      _bare = image;
      return;
    }
    if (_automaticPerson != null) _person?.dispose();
    _automaticPerson ??= _person;
    _person = image;
    // The head is cut out of the person, so it is made again from the new one.
    if (_automaticBare != null) return;
    _bare?.dispose();
    _bare = _taking = null;
  }

  /// How ScanDoc itself cut them out, to start again from.
  ui.Image? automatic({required bool bare}) => bare ? _automaticBare ?? _bare : _automaticPerson ?? _person;

  void dispose() {
    _closed = true;
    photo.dispose();
    for (final image in [_person, _bare, _automaticPerson, _automaticBare]) {
      image?.dispose();
    }
    _person = _bare = _automaticPerson = _automaticBare = null;
  }
}

/// A smaller copy in a file, which is what Google's tools want. They look at a
/// small picture anyway.
Future<T> _asFile<T>(ui.Image photo, int longest, Future<T> Function(String path) use) async {
  final scale = math.min(1.0, longest / math.max(photo.width, photo.height));
  final small = await drawPicture(
    math.max(1, (photo.width * scale).round()),
    math.max(1, (photo.height * scale).round()),
    (canvas, size) => canvas.drawImageRect(photo, wholeOf(photo), Offset.zero & size, smoothly),
  );
  final png = (await small.toByteData(format: ui.ImageByteFormat.png))!;
  small.dispose();
  final file = File('${(await getTemporaryDirectory()).path}/id-photo-${newId()}.png');
  await file.writeAsBytes(png.buffer.asUint8List(), flush: true);
  try {
    return await use(file.path);
  } finally {
    await file.delete();
  }
}

/// The faces in a photo and how the light falls on the largest.
Future<(List<FaceShape>, FaceLight?)> studyFace(ui.Image photo) async {
  const longest = 1000;
  final by = math.max(1.0, math.max(photo.width, photo.height) / longest);
  final faces = [for (final f in await _asFile(photo, longest, findFaces)) f.scaled(by)];
  if (faces.isEmpty) return (faces, null);
  final pixels = (await photo.toByteData())!;
  return (faces, readLight(pixels.buffer.asUint8List(), photo.width, photo.height, faces.first.box));
}

/// The white card below the face, with a signature over a printed name.
class NameTag {
  const NameTag({this.name = '', this.signature});

  final String name;

  /// Null leaves room to sign the print by hand.
  final Signature? signature;

  /// Its part of the height of the photo.
  static const share = 0.2;
}

/// How clothes are put on: their size, how much further apart the shoulders are than
/// on the picture, and how far they were moved, in heads.
typedef ClothesFit = ({double size, double wide, double x, double y});

/// Clothes in the size of the person: the collar goes around the neck, and the
/// shoulders are as wide as their own. What wasn't seen counts as average.
ClothesFit fitFor(BodyShape? body) {
  final neck = body?.neck ?? 0, shoulders = body?.shoulders ?? 0;
  final size = neck == 0 ? 0.82 : (neck * 1.9).clamp(0.76, 0.92);
  final wide = shoulders < 1.35 ? 0.95 : (shoulders * 0.453 / size).clamp(0.86, 1.2);
  final collar = ((body?.neckline ?? 0) + 0.1).clamp(0.24, 0.44);
  return (size: size, wide: wide, x: 0, y: (collar - 0.45 * size).clamp(-0.12, 0.0));
}

/// Keeps clothes on the photo while someone drags them.
ClothesFit limitFit(ClothesFit fit) => (
      size: fit.size.clamp(0.5, 1.5),
      wide: fit.wide.clamp(0.7, 1.4),
      x: fit.x.clamp(-0.5, 0.5),
      y: fit.y.clamp(-0.4, 0.5),
    );

/// A background that isn't there.
const seeThrough = Color(0x00000000);

/// Everything about an ID photo that can be chosen.
class PhotoLook {
  const PhotoLook({
    this.background,
    this.attire,
    this.pictures,
    this.fit = const (size: 1, wide: 1, x: 0, y: 0),
    this.tag,
  });

  /// Null keeps what is behind the person, and [seeThrough] leaves nothing there.
  final Color? background;
  final Attire? attire;
  final AttirePictures? pictures;
  final ClothesFit fit;
  final NameTag? tag;

  bool get isAsTaken => background == null && attire == null;
  bool get isSeeThrough => background == seeThrough;

  /// The part of a photo that is left above the name tag.
  Size room(Size photo) => Size(photo.width, photo.height * (tag == null ? 1 : 1 - NameTag.share));
}

/// Which part of a portrait is shown: the middle and the height, in heads from
/// the chin. Its width follows from the shape of the photo.
typedef PhotoView = ({double x, double y, double high});

/// Shows the whole head, with some room above the hair, down to the shoulders.
PhotoView startView(PhotoSize size, PhotoLook look, Portrait portrait) {
  final top = portrait.top, high = -top / size.head;
  return limitView((x: 0, y: top - high * 0.09 + high / 2, high: high), size, look, portrait);
}

/// Keeps a view on the photo, or on the clothes.
PhotoView limitView(PhotoView view, PhotoSize size, PhotoLook look, Portrait portrait) {
  final room = look.room(Size(size.width, size.height)), shape = room.width / room.height;
  if (look.attire != null) {
    final low = (Attire.bottom - 0.04) * look.fit.size + look.fit.y;
    final high = view.high.clamp(1.0, math.min(3 / shape, low + 1.6)).toDouble();
    return (x: view.x.clamp(-0.5, 0.5), y: view.y.clamp(-1.2, low - high / 2), high: high);
  }
  final head = portrait.head, photo = portrait.size;
  final area = Rect.fromLTRB(
    -head.chinX / head.size,
    -head.chinY / head.size,
    (photo.width - head.chinX) / head.size,
    (photo.height - head.chinY) / head.size,
  );
  // A new background can go on above the photo.
  final above = look.background == null ? 0.0 : 0.5;
  final most = math.min(area.width / shape, area.height + above);
  final high = view.high.clamp(math.min(0.6, most), most).toDouble(), wide = high * shape;
  return (
    x: view.x.clamp(area.left + wide / 2, math.max(area.left + wide / 2, area.right - wide / 2)),
    y: view.y.clamp(area.top - above + high / 2, math.max(area.top - above + high / 2, area.bottom - high / 2)),
    high: high,
  );
}

/// Draws one ID photo at [place]. The screen and the prints both use it, so they
/// are the same.
void paintIdPhoto(Canvas canvas, Rect place, Portrait portrait, PhotoLook look, PhotoView view) {
  final room = place.topLeft & look.room(place.size);
  final head = portrait.head, scale = room.height / view.high;
  canvas
    ..save()
    ..clipRect(place)
    ..drawRect(place, Paint()..color = look.background ?? const Color(0xFFFFFFFF))
    ..save()
    ..clipRect(room)
    // From here on everything is in heads, from the chin.
    ..translate(room.center.dx, room.center.dy)
    ..scale(scale)
    ..translate(-view.x, -view.y);
  void photo(ui.Image image, double lean) => canvas
    ..save()
    ..scale(1 / head.size)
    ..rotate(-lean)
    ..translate(-head.chinX, -head.chinY)
    ..drawImage(image, Offset.zero, smoothly)
    ..restore();

  final person = portrait.person, bare = portrait.bare, pictures = look.pictures;
  if (person == null || look.isAsTaken) {
    photo(portrait.photo, 0);
  } else if (look.attire == null || pictures == null || bare == null) {
    photo(person, 0);
  } else {
    dress(canvas, pictures, look.fit, () => photo(bare, head.lean));
  }
  canvas.restore();
  if (look.tag case final tag?) _drawTag(canvas, Rect.fromLTRB(place.left, room.bottom, place.right, place.bottom), tag);
  canvas.restore();
}

/// Puts clothes on a [head]. Everything is measured in heads, from the chin.
void dress(Canvas canvas, AttirePictures pictures, ClothesFit fit, VoidCallback head) {
  if (pictures.behind case final behind?) _drawClothes(canvas, behind, fit);
  head();
  _drawClothes(canvas, pictures.front, fit);
  // The chin is in front of a high collar.
  const face = Rect.fromLTRB(-0.45, -1, 0.45, 0.1);
  canvas
    ..save()
    ..clipRect(face)
    ..saveLayer(face, Paint());
  head();
  canvas
    ..saveLayer(face, Paint()..blendMode = BlendMode.dstIn)
    ..drawOval(
      const Rect.fromLTRB(-0.34, -0.905, 0.34, 0.005),
      Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.01),
    )
    ..restore()
    ..restore()
    ..restore();
}

/// The shoulders can be wider or narrower while the collar stays as it is.
void _drawClothes(Canvas canvas, ui.Image image, ClothesFit fit) {
  const half = Attire.width / 2, collar = 0.42;
  final places = <Offset>[], spots = <Offset>[];
  for (final x in const [-half, -collar, collar, half]) {
    final out = x.abs() <= collar ? x : x.sign * (collar + (x.abs() - collar) * fit.wide);
    for (final y in const [0.0, 1.0]) {
      places.add(Offset(fit.x + out * fit.size, fit.y + (y * Attire.height - Attire.above) * fit.size));
      spots.add(Offset((x + half) / Attire.width * image.width, y * image.height));
    }
  }
  final shape = ui.Vertices(
    ui.VertexMode.triangles,
    places,
    textureCoordinates: spots,
    indices: [for (final a in const [0, 2, 4]) ...[a, a + 1, a + 2, a + 1, a + 3, a + 2]],
  );
  final shader = ui.ImageShader(
    image,
    TileMode.clamp,
    TileMode.clamp,
    Float64List.fromList(const [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
    filterQuality: FilterQuality.medium,
  );
  canvas.drawVertices(shape, BlendMode.srcOver, Paint()..shader = shader);
  shape.dispose();
  shader.dispose();
}

void _drawTag(Canvas canvas, Rect place, NameTag tag) {
  const black = Color(0xFF111827);
  final (width, height) = (place.width, place.height);
  canvas
    ..drawRect(place, Paint()..color = const Color(0xFFFFFFFF))
    ..drawRect(Rect.fromLTWH(place.left, place.top, width, height * 0.025), Paint()..color = black);
  final line = place.top + height * 0.64;
  canvas.drawRect(Rect.fromLTWH(place.left + width * 0.1, line, width * 0.8, height * 0.018), Paint()..color = black);
  if (tag.signature case final signature?) {
    final aspect = signatureAspect(signature.strokes);
    final wide = math.min(width * 0.62, height * 0.62 / aspect);
    canvas
      ..save()
      // A signature goes a little over the line.
      ..translate(place.center.dx - wide / 2, line + height * 0.05 - wide * aspect);
    drawSignature(canvas, signature, wide);
    canvas.restore();
  }
  if (tag.name.isEmpty) return;
  TextPainter write(double size) => TextPainter(
        text: TextSpan(
          text: tag.name.toUpperCase(),
          style: TextStyle(fontFamily: 'Figtree', fontWeight: FontWeight.w700, fontSize: size, height: 1, color: black),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
  var name = write(height * 0.22);
  if (name.width > width * 0.92) {
    final smaller = height * 0.22 * width * 0.92 / name.width;
    name.dispose();
    name = write(smaller);
  }
  name
    ..paint(canvas, Offset(place.center.dx - name.width / 2, line + (place.bottom - line - name.height) / 2))
    ..dispose();
}

/// The files one ID photo can be saved as.
enum PhotoFormat {
  jpg('JPG', 'jpg', 'image/jpeg', 'For most forms. JPG and JPEG are the same.'),
  png('PNG', 'png', 'image/png', 'The sharpest picture, but a larger file.', isSeeThrough: true),
  pdf('PDF', 'pdf', 'application/pdf', 'One page as large as the photo, so it prints in its real size.');

  const PhotoFormat(this.label, this.extension, this.mimeType, this.note, {this.isSeeThrough = false});

  final String label, extension, mimeType, note;

  /// Whether a photo without a background stays like that. In the others it gets a
  /// white one.
  final bool isSeeThrough;

  bool get isPicture => this != pdf;
}

/// One photo as a file, 600 pixels wide, for forms on the internet. The file
/// knows how large the photo is on paper, for programs that listen to that.
Future<Uint8List> singlePhoto(
  PhotoSize size,
  void Function(Canvas canvas, Rect place) paint, {
  PhotoFormat format = PhotoFormat.jpg,
}) async {
  const width = 600;
  final height = (width / size.aspect).round(), dpi = (width * 72 / size.width).round();
  final image = await drawPicture(width, height, (canvas, area) {
    if (!format.isSeeThrough) canvas.drawRect(Offset.zero & area, Paint()..color = const Color(0xFFFFFFFF));
    paint(canvas, Offset.zero & area);
  });
  final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
  image.dispose();
  if (format == PhotoFormat.png) return _png(pixels, width, height, dpi);
  final jpeg = _withDpi(await Storage.encodeJpeg(pixels, width, height), dpi);
  if (format == PhotoFormat.jpg) return jpeg;
  final file = pw.Document(title: 'ID photo', creator: 'ScanDoc')
    ..addPage(pw.Page(
      pageFormat: PdfPageFormat(size.width, size.height),
      build: (_) => pw.Image(pw.MemoryImage(jpeg), fit: pw.BoxFit.fill, width: size.width, height: size.height),
    ));
  return file.save();
}

// On its own, so that nothing else is copied to the isolate. Without the fourth
// channel if nothing is see-through, because some websites refuse such pictures.
Future<Uint8List> _png(ByteData rgba, int width, int height, int dpi) => Isolate.run(() {
      final image = img.Image.fromBytes(width: width, height: height, bytes: rgba.buffer, numChannels: 4);
      var solid = true;
      for (var p = 3; p < width * height * 4 && solid; p += 4) {
        solid = rgba.getUint8(p) > 250;
      }
      return img.PngEncoder(pixelDimensions: img.PngPhysicalPixelDimensions.dpi(dpi))
          .encode(solid ? image.convert(numChannels: 3) : image);
    });

/// Writes the dots per inch in the start of a JPEG, where our encoder leaves
/// them open.
Uint8List _withDpi(Uint8List jpeg, int dpi) {
  if (jpeg.length > 18 && jpeg[3] == 0xE0 && jpeg[6] == 0x4A && jpeg[7] == 0x46) {
    jpeg.setAll(13, [1, dpi >> 8, dpi & 0xFF, dpi >> 8, dpi & 0xFF]);
  }
  return jpeg;
}

/// Draws a whole sheet, with thin lines to cut along.
void paintSheet(Canvas canvas, Size size, PhotoSheet sheet, void Function(Canvas canvas, Rect place) paint) {
  canvas
    ..drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF))
    ..save()
    ..scale(size.width / sheet.paper.width, size.height / sheet.paper.height);
  for (final place in sheet.photos) {
    paint(canvas, place);
  }
  final line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.5
    ..color = const Color(0xFFB0B7C3);
  for (final place in sheet.photos) {
    canvas.drawRect(place, line);
  }
  canvas.restore();
}

/// The whole sheet as a JPEG at 300 dots per inch.
Future<Uint8List> photoSheet(PhotoSheet sheet, void Function(Canvas canvas, Rect place) paint) async {
  const scale = 300 / 72;
  final image = await drawPicture(
    (sheet.paper.width * scale).round(),
    (sheet.paper.height * scale).round(),
    (canvas, size) => paintSheet(canvas, size, sheet, paint),
  );
  return _jpeg(image);
}

Future<Uint8List> _jpeg(ui.Image image) async {
  final pixels = (await image.toByteData())!;
  final (width, height) = (image.width, image.height);
  image.dispose();
  return Storage.encodeJpeg(pixels, width, height);
}
