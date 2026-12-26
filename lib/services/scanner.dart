import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:printing/printing.dart';

enum ScanMode { single, batch }

/// Most pages one batch scan may return, unless this was turned off in Settings.
/// It is our choice, not a scanner limit: a long scan is heavy for some phones,
/// and is lost if the app closes. More pages can be added to a document later.
const maxBatchPages = 50;

/// The scanner always wants a number.
const _noLimit = 1000;

/// Thrown when the user has refused camera access.
class CameraDeniedException implements Exception {}

/// Opens the native document scanner (VisionKit on iOS, ML Kit on Android).
/// Both detect the paper edges automatically, straighten the perspective and
/// let the user drag the corners to adjust the crop. The scanner asks for
/// camera permission itself the first time.
///
/// With [enhance], Android's scanner also brightens and cleans up the picture.
/// That suits paper, but spoils photos and colored cards.
///
/// Returns scanned image paths, or an empty list if the user cancelled.
Future<List<String>> scanDocuments(ScanMode mode, {bool enhance = true, bool limited = true}) async {
  try {
    final result = await CunningDocumentScanner.scanDocuments(
      noOfPages: switch (mode) {
        ScanMode.single => 1,
        ScanMode.batch => limited ? maxBatchPages : _noLimit,
      },
      androidScannerMode: enhance ? AndroidScannerMode.full : AndroidScannerMode.base,
    );
    final images = result?.images ?? const <String>[];
    // VisionKit on iOS always allows several pages, so enforce single mode here.
    return mode == ScanMode.single ? images.take(1).toList() : images;
  } on CunningDocumentScannerException catch (e) {
    if (e.code == 'permission_denied') throw CameraDeniedException();
    rethrow;
  }
}

/// Lets the user pick photos from the phone. Returns their paths, or an empty
/// list if the user cancelled.
Future<List<String>> pickPhotos() async {
  final picked = await FilePicker.pickFiles(type: FileType.image);
  return [for (final f in picked) ?f.path];
}

/// Lets the user pick one photo. Null if they cancelled.
Future<Uint8List?> pickPhoto() async => (await FilePicker.pickFile(type: FileType.image))?.readAsBytes();

/// Lets the user pick one photo for their profile. Returns a small square JPEG,
/// about 20 KB, or null if the user cancelled.
Future<Uint8List?> pickAvatar() async {
  final picked = await FilePicker.pickFile(type: FileType.image);
  return picked == null ? null : squarePhoto(await picked.readAsBytes());
}

/// Lets staff pick a promotion picture. Returns a JPEG the server accepts, or
/// null if they cancelled.
Future<Uint8List?> pickBanner() async {
  final picked = await FilePicker.pickFile(type: FileType.image);
  return picked == null ? null : bannerPicture(await picked.readAsBytes());
}

/// Makes a picture at most 1200 pixels wide and high, and small to download.
Future<Uint8List> bannerPicture(Uint8List picture) async {
  const longest = 1200, maxBytes = 500 * 1024;
  final codec = await ui.instantiateImageCodec(picture);
  final source = (await codec.getNextFrame()).image;
  final scale = math.min(1.0, longest / math.max(source.width, source.height));
  final width = math.max(1, (source.width * scale).round()), height = math.max(1, (source.height * scale).round());
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src)
    ..drawImageRect(
      source,
      ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
  final small = await recorder.endRecording().toImage(width, height);
  final pixels = (await small.toByteData())!;
  source.dispose();
  small.dispose();
  codec.dispose();
  final image = img.Image.fromBytes(width: width, height: height, bytes: pixels.buffer, numChannels: 4);
  for (final quality in const [88, 75, 60]) {
    final jpeg = img.encodeJpg(image, quality: quality);
    if (jpeg.length <= maxBytes) return jpeg;
  }
  return img.encodeJpg(image, quality: 40);
}

/// Cuts out the middle of a photo as a [size] pixel square.
Future<Uint8List> squarePhoto(Uint8List photo, {int size = 256}) async {
  // The phone's own decoder also reads HEIC and turns sideways photos upright.
  final codec = await ui.instantiateImageCodec(photo);
  final source = (await codec.getNextFrame()).image;
  final side = math.min(source.width, source.height).toDouble();
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src)
    ..drawImageRect(
      source,
      ui.Rect.fromLTWH((source.width - side) / 2, (source.height - side) / 2, side, side),
      ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
  final small = await recorder.endRecording().toImage(size, size);
  final pixels = (await small.toByteData())!;
  source.dispose();
  small.dispose();
  codec.dispose();
  return img.encodeJpg(
    img.Image.fromBytes(width: size, height: size, bytes: pixels.buffer, numChannels: 4),
    quality: 85,
  );
}

typedef PickedPdf = ({String name, Uint8List bytes});

/// Lets the user pick a PDF, or [several]. Returns an empty list if the user
/// cancelled.
Future<List<PickedPdf>> pickPdfs({bool several = false}) async {
  const extensions = ['pdf'];
  final picked = several
      ? await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: extensions)
      : [?await FilePicker.pickFile(type: FileType.custom, allowedExtensions: extensions)];
  return [for (final file in picked) (name: file.name, bytes: await file.readAsBytes())];
}

/// Turns the pages of a PDF, or only [pages] (counted from 0), into PNG images,
/// so they can be previewed, rotated and reordered like scans. 150 dpi keeps
/// text sharp when printed while keeping files reasonable.
Stream<Uint8List> renderPdf(Uint8List pdf, {List<int>? pages, double dpi = 150}) =>
    Printing.raster(pdf, pages: pages, dpi: dpi).asyncMap((page) => page.toPng());

/// Removes the scanner's temporary files after pages are copied into storage.
Future<void> cleanScannerCache() async {
  if (Platform.isAndroid || Platform.isIOS) await CunningDocumentScanner.cleanCache();
}
