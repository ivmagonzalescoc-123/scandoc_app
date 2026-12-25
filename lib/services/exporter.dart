import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import 'image_ops.dart';
import 'office_builder.dart';
import 'page_text.dart';
import 'pdf_builder.dart';
import 'storage.dart';

enum ExportFormat {
  pdf('PDF', 'pdf', 'application/pdf'),
  word('Word', 'docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
  powerPoint('PowerPoint', 'pptx', 'application/vnd.openxmlformats-officedocument.presentationml.presentation');

  const ExportFormat(this.label, this.extension, this.mimeType);

  final String label, extension, mimeType;

  String fileName(ScanDocument doc) => safeFileName(doc.name, extension);
}

/// Recognizes text on new pages and builds a searchable PDF.
Future<Uint8List> createPdf(ScanDocument doc, Storage storage, {required bool watermark}) async {
  await recognizeText(doc, storage.root.path);
  final font = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
  return buildPdf(doc, storage.root.path, watermark: watermark, textFont: font);
}

/// Null when there is no text to put in a Word file.
Future<Uint8List?> createOffice(ScanDocument doc, Storage storage, ExportFormat format) async {
  if (format == ExportFormat.powerPoint) return buildPowerPoint(doc, storage.root.path);
  return (await documentText(doc, storage)).isEmpty ? null : buildWord(doc, storage.root.path);
}

/// Opens the system share sheet.
Future<void> shareFile(ScanDocument doc, Uint8List bytes, ExportFormat format) =>
    shareBytes(format.fileName(doc), bytes, format.mimeType, title: doc.name);

/// Like [shareFile], for a file that isn't a document.
Future<void> shareBytes(String fileName, Uint8List bytes, String mimeType, {required String title}) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/exports');
  await dir.create(recursive: true);
  final file = File('${dir.path}/$fileName');
  await file.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: mimeType)], title: title));
}

/// Saves pages as JPEG pictures in the phone's photo gallery. Returns false if
/// the user refused access to it.
Future<bool> saveImages(ScanDocument doc, List<ScanPage> pages, Storage storage) async {
  if (!await Gal.requestPermission()) return false;
  final base = _baseName(doc);
  for (final page in pages) {
    await Gal.putImageBytes(
      await _jpeg(storage.resolve(page.file).path, page.rotation),
      name: '$base ${doc.pages.indexOf(page) + 1}',
    );
  }
  return true;
}

String _baseName(ScanDocument doc) => safeFileName(doc.name).replaceAll(RegExp(r'\.pdf$'), '');

/// Shares every page as a JPEG picture.
Future<void> shareImages(ScanDocument doc, Storage storage) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/exports');
  await dir.create(recursive: true);
  final base = _baseName(doc);
  final files = <XFile>[];
  for (final (i, page) in doc.pages.indexed) {
    final bytes = await _jpeg(storage.resolve(page.file).path, page.rotation);
    final file = File('${dir.path}/$base ${i + 1}.jpg');
    await file.writeAsBytes(bytes, flush: true);
    files.add(XFile(file.path, mimeType: 'image/jpeg'));
  }
  await SharePlus.instance.share(ShareParams(files: files, title: doc.name));
}

Future<Uint8List> _jpeg(String path, int rotation) => Isolate.run(() => pageAsJpeg(path, rotation));

/// All text recognized in the document, page by page.
Future<String> documentText(ScanDocument doc, Storage storage) async {
  await recognizeText(doc, storage.root.path);
  return [
    for (final page in doc.pages) (readPageText(storage.root.path, page) ?? const []).map((l) => l.text).join('\n'),
  ].where((t) => t.isNotEmpty).join('\n\n');
}

/// Lets the user choose where to save it
/// (folder picker on Android, Files app on iOS).
/// Returns false if the user cancelled.
Future<bool> saveFile(ScanDocument doc, Uint8List bytes, ExportFormat format) =>
    saveBytes(format.fileName(doc), bytes, format.mimeType, title: 'Save ${format.label}');

/// Like [saveFile], for a file that isn't a document.
Future<bool> saveBytes(String fileName, Uint8List bytes, String mimeType, {required String title}) async =>
    await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mimeType, dialogTitle: title) != null;
