import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import 'pdf_builder.dart';
import 'storage.dart';

/// Builds the PDF and opens the system share sheet.
Future<void> sharePdf(ScanDocument doc, Storage storage, {required bool watermark}) async {
  final bytes = await buildPdf(doc, storage.root.path, watermark: watermark);
  final dir = Directory('${(await getTemporaryDirectory()).path}/exports');
  await dir.create(recursive: true);
  final file = File('${dir.path}/${safeFileName(doc.name)}');
  await file.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(
    ShareParams(files: [XFile(file.path, mimeType: 'application/pdf')], title: doc.name),
  );
}

/// Builds the PDF and lets the user choose where to save it
/// (folder picker on Android, Files app on iOS).
/// Returns false if the user cancelled.
Future<bool> savePdf(ScanDocument doc, Storage storage, {required bool watermark}) async {
  final bytes = await buildPdf(doc, storage.root.path, watermark: watermark);
  final saved = await FilePicker.saveFile(
    fileName: safeFileName(doc.name),
    bytes: bytes,
    mimeType: 'application/pdf',
    dialogTitle: 'Save PDF',
  );
  return saved != null;
}
