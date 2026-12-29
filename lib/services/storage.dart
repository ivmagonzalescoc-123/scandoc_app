import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import 'document_lock.dart';
import 'image_ops.dart';
import 'page_text.dart';

/// Files live under the app's private documents folder.
class Storage {
  Storage(this.root);

  final Directory root;

  /// True when the document list was damaged and had to be restored at launch.
  bool recovered = false;

  Future<void> _lastSave = Future.value();

  /// How each document is written in the list. A document never changes itself:
  /// every change makes a new one, so a save only has to write those.
  final _written = Expando<String>();

  static Future<Storage> open() async => Storage(await getApplicationDocumentsDirectory());

  File resolve(String relativePath) => File('${root.path}/$relativePath');

  File get _index => resolve('documents.json');

  File get _tmp => resolve('documents.json.tmp');
  File get _backup => resolve('documents.json.bak');

  /// Loads the document list. A damaged list never stops the app from opening:
  /// it is set aside, and the previous copy (or the page images themselves) is
  /// used instead.
  Future<List<ScanDocument>> loadDocuments() async {
    final hasIndex = await _index.exists();
    if (hasIndex) {
      final docs = await _tryRead(_index);
      if (docs != null) return docs;
      // Keep the damaged file, and keep the next save from replacing the good backup with it.
      await _index.rename(resolve('documents.damaged-${DateTime.now().millisecondsSinceEpoch}.json').path);
    } else {
      // The app was killed between the two renames of a save: the temp file is complete and newest.
      final docs = await _tryRead(_tmp);
      if (docs != null) return docs;
    }

    final hasBackup = await _backup.exists();
    if (!hasIndex && !hasBackup) return [];

    recovered = true;
    final backup = await _tryRead(_backup);
    if (backup == null) return _rebuildFromPages();
    // The backup is one save behind, so it may list pages deleted since.
    return [
      for (final d in backup)
        d.withPages([
          for (final p in d.pages) ?await existing(p),
        ]),
    ];
  }

  /// The page, its untouched original if only the edited image is gone, or null.
  Future<ScanPage?> existing(ScanPage p) async {
    if (await resolve(p.file).exists()) return p;
    if (p.original == p.file || !await resolve(p.original).exists()) return null;
    final (width, height) = await imageSize(p.original);
    return p.withImage(p.original, width, height, const PageEdits());
  }

  Future<(int, int)> imageSize(String relativePath) async => _imageSize(await resolve(relativePath).readAsBytes());

  Future<List<ScanDocument>?> _tryRead(File file) async {
    try {
      return await _read(file.path);
    } catch (_) {
      return null;
    }
  }

  /// In the background, so that a long list doesn't hold up the animation that
  /// opens the app.
  static Future<List<ScanDocument>> _read(String path) => Isolate.run(() {
        final data = jsonDecode(utf8.decode(File(path).readAsBytesSync())) as List;
        return [for (final d in data) ScanDocument.fromJson(d as Map<String, dynamic>)];
      });

  /// Last resort: puts every page image still on the device into one document.
  Future<List<ScanDocument>> _rebuildFromPages() async {
    final folder = Directory('${root.path}/pages');
    if (!await folder.exists()) return [];
    final names = [
      await for (final f in folder.list())
        if (f is File && RegExp(r'\.(jpg|png)$').hasMatch(f.path)) f.uri.pathSegments.last,
    ]..sort(); // Ids start with the time, so this is scan order.

    final pages = <ScanPage>[];
    for (final name in names) {
      try {
        final (width, height) = await _imageSize(await resolve('pages/$name').readAsBytes());
        pages.add(ScanPage(id: name.split('.').first, file: 'pages/$name', width: width, height: height));
      } catch (_) {
        // Not a readable image; leave the file alone.
      }
    }
    if (pages.isEmpty) return [];
    final now = DateTime.now();
    return [ScanDocument(id: newId(), name: 'Recovered scans', createdAt: now, updatedAt: now, pages: pages)];
  }

  /// Saves run one at a time, in the order they were asked for, because they
  /// share the same temp file. The previous list is kept as a backup.
  Future<void> saveDocuments(List<ScanDocument> docs) {
    final json = '[${docs.map((d) => _written[d] ??= jsonEncode(d.toJson())).join(',')}]';
    final save = _lastSave.then((_) async {
      await _tmp.writeAsString(json, flush: true);
      if (await _index.exists()) await _index.rename(_backup.path);
      await _tmp.rename(_index.path);
    });
    // A failed save is reported to its caller but must not block later ones.
    _lastSave = save.catchError((_) {});
    return save;
  }

  /// Copies an image into permanent storage and reads its pixel size.
  Future<ScanPage> storePageImage(String sourcePath) async {
    final bytes = await File(sourcePath).readAsBytes();
    if (bytes.length > 3 && bytes[0] == 0x89 && bytes[1] == 0x50) return storePageBytes(bytes, 'png');
    if (bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && await _isUpright(bytes)) {
      return storePageBytes(bytes, 'jpg');
    }
    // Sideways, HEIC, WebP and so on: let the phone open it, then keep a JPEG.
    // Every later step then agrees on which way is up.
    final photo = await openPixels(bytes);
    return storePageBytes(await encodeJpeg(photo.rgba, photo.width, photo.height), 'jpg');
  }

  // Static, so the isolates don't try to copy the whole Storage object.
  static Future<bool> _isUpright(Uint8List jpeg) => Isolate.run(() => isUpright(jpeg));

  static Future<Uint8List> encodeJpeg(ByteData rgba, int width, int height, {int quality = 95}) => Isolate.run(
        () => img.encodeJpg(
          img.Image.fromBytes(width: width, height: height, bytes: rgba.buffer, numChannels: 4),
          quality: quality,
        ),
      );

  /// Signatures the user saved to use again. They never leave the phone.
  Future<List<Signature>> loadSignatures() async {
    try {
      final data = jsonDecode(await resolve('signatures.json').readAsString()) as List;
      return [for (final s in data) Signature.fromJson(s)];
    } catch (_) {
      return [];
    }
  }

  Future<void> saveSignatures(List<Signature> signatures) =>
      resolve('signatures.json').writeAsString(jsonEncode(signatures), flush: true);

  /// Saves an edited page. Kept apart from the originals in `pages/`, which are
  /// what documents are rebuilt from if the list is lost.
  Future<String> storeEdited(Uint8List jpeg) async {
    final relative = 'edited/${newId()}.jpg';
    final file = resolve(relative);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(jpeg, flush: true);
    return relative;
  }

  Future<ScanPage> storePageBytes(Uint8List bytes, String extension) async {
    final id = newId();
    final relative = 'pages/$id.$extension';
    final file = resolve(relative);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    final (width, height) = await _imageSize(bytes);
    return ScanPage(id: id, file: relative, width: width, height: height);
  }

  /// Deletes a page image and its recognized text. With [lock], those that are
  /// sealed with it, not the readable ones.
  Future<void> deletePageFile(String relativePath, {DocumentLock? lock}) async {
    for (final name in [relativePath, textFileFor(relativePath)]) {
      final file = resolve(lock?.sealedFile(name) ?? name);
      if (await file.exists()) await file.delete();
    }
  }

  /// Reads image dimensions from the header without decoding all pixels.
  static Future<(int, int)> _imageSize(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final size = (descriptor.width, descriptor.height);
    descriptor.dispose();
    buffer.dispose();
    return size;
  }
}

/// The largest photos take more memory than some phones have. This is 400 dpi on
/// A4, and more than a photo of 12 megapixels.
const _mostPixels = 16000000;

/// Opens a picture upright, with the phone itself. It is made smaller on the way
/// if it has sides over [longest], or is too large for the phone.
Future<ui.Image> openImage(Uint8List picture, {int? longest}) async {
  var side = 0;
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(picture),
    getTargetSize: (width, height) {
      var scale = min(1.0, sqrt(_mostPixels / width / height));
      if (longest != null) scale = min(scale, longest / max(width, height));
      final (w, h) = (max(1, (width * scale).round()), max(1, (height * scale).round()));
      side = max(w, h);
      return ui.TargetImageSize(width: w, height: h);
    },
  );
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  // Flutter squeezes a side that is longer than the phone's graphics allow.
  final held = max(image.width, image.height);
  if (held >= side) return image;
  image.dispose();
  return openImage(picture, longest: held);
}

/// The same, for work on an isolate, which can't open pictures this way.
Future<Pixels> openPixels(Uint8List picture, {int? longest}) async {
  final image = await openImage(picture, longest: longest);
  final (width, height) = (image.width, image.height);
  final rgba = (await image.toByteData())!;
  image.dispose();
  return (rgba: rgba, width: width, height: height);
}

final _random = Random();

String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_random.nextInt(1 << 30).toRadixString(36)}';

String safeFileName(String name, [String extension = 'pdf']) {
  final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return '${cleaned.isEmpty ? 'Scan' : cleaned}.$extension';
}
