import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import 'page_text.dart';
import 'pdf_builder.dart';
import 'storage.dart';

/// Recognizes text on new pages and builds a searchable PDF.
Future<Uint8List> createPdf(ScanDocument doc, Storage storage, {required bool watermark}) async {
  await recognizeText(doc, storage.root.path);
  final font = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
  return buildPdf(doc, storage.root.path, watermark: watermark, textFont: font);
}

/// Opens the system share sheet.
Future<void> sharePdf(ScanDocument doc, Uint8List bytes) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/exports');
  await dir.create(recursive: true);
  final file = File('${dir.path}/${safeFileName(doc.name)}');
  await file.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(
    ShareParams(files: [XFile(file.path, mimeType: 'application/pdf')], title: doc.name),
  );
}

/// Lets the user choose where to save it
/// (folder picker on Android, Files app on iOS).
/// Returns false if the user cancelled.
Future<bool> savePdf(ScanDocument doc, Uint8List bytes) async {
  final saved = await FilePicker.saveFile(
    fileName: safeFileName(doc.name),
    bytes: bytes,
    mimeType: 'application/pdf',
    dialogTitle: 'Save PDF',
  );
  return saved != null;
}
