import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

import '../models.dart';

/// Files live under the app's private documents folder.
class Storage {
  Storage._(this.root);

  final Directory root;

  static Future<Storage> open() async => Storage._(await getApplicationDocumentsDirectory());

  File resolve(String relativePath) => File('${root.path}/$relativePath');

  File get _index => resolve('documents.json');

  Future<List<ScanDocument>> loadDocuments() async {
    if (!await _index.exists()) return [];
    final data = jsonDecode(await _index.readAsString()) as List;
    return data.map((d) => ScanDocument.fromJson(d as Map<String, dynamic>)).toList();
  }

  /// Writes to a temp file first so a crash mid-write can't corrupt the list.
  Future<void> saveDocuments(List<ScanDocument> docs) async {
    final tmp = resolve('documents.json.tmp');
    await tmp.writeAsString(jsonEncode(docs.map((d) => d.toJson()).toList()), flush: true);
    await tmp.rename(_index.path);
  }

  /// Copies an image into permanent storage and reads its pixel size.
  Future<ScanPage> storePageImage(String sourcePath) async {
    final bytes = await File(sourcePath).readAsBytes();
    return storePageBytes(bytes, sourcePath.toLowerCase().endsWith('.png') ? 'png' : 'jpg');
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

  Future<void> deleteFile(String relativePath) async {
    final f = resolve(relativePath);
    if (await f.exists()) await f.delete();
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

final _random = Random();

String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_random.nextInt(1 << 30).toRadixString(36)}';

String safeFileName(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return '${cleaned.isEmpty ? 'Scan' : cleaned}.pdf';
}
