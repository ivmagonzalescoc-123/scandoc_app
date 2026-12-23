import 'dart:io';
import 'dart:typed_data';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:file_picker/file_picker.dart';
import 'package:printing/printing.dart';

enum ScanMode { single, batch }

/// Most pages one batch scan may return. This is our choice, not a scanner
/// limit: every scanned image is copied and later put in a PDF in memory.
/// More pages can still be appended to a document afterwards.
const maxBatchPages = 50;

/// Thrown when the user has refused camera access.
class CameraDeniedException implements Exception {}

/// Opens the native document scanner (VisionKit on iOS, ML Kit on Android).
/// Both detect the paper edges automatically, straighten the perspective and
/// let the user drag the corners to adjust the crop. The scanner asks for
/// camera permission itself the first time.
///
/// Returns scanned image paths, or an empty list if the user cancelled.
Future<List<String>> scanDocuments(ScanMode mode) async {
  try {
    final result = await CunningDocumentScanner.scanDocuments(noOfPages: mode == ScanMode.single ? 1 : maxBatchPages);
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

/// Lets the user pick a PDF and renders each of its pages to a PNG image,
/// so imported pages can be previewed, rotated and reordered like scans.
/// Returns null if the user cancelled.
Future<List<Uint8List>?> pickAndRenderPdf() async {
  final picked = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf']);
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();

  // 150 dpi keeps text sharp when printed while keeping files reasonable.
  return [await for (final raster in Printing.raster(bytes, dpi: 150)) await raster.toPng()];
}

/// Removes the scanner's temporary files after pages are copied into storage.
Future<void> cleanScannerCache() async {
  if (Platform.isAndroid || Platform.isIOS) await CunningDocumentScanner.cleanCache();
}
