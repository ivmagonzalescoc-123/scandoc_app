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
import 'stamp_painter.dart';
import 'stamps.dart';
import 'storage.dart';

enum ExportFormat {
  pdf('PDF', 'pdf', 'application/pdf'),
  word('Word', 'docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
  powerPoint('PowerPoint', 'pptx', 'application/vnd.openxmlformats-officedocument.presentationml.presentation');

  const ExportFormat(this.label, this.extension, this.mimeType);

  final String label, extension, mimeType;

  String fileName(ScanDocument doc) => safeFileName(doc.name, extension);
}

const _channel = MethodChannel('scandoc/files');

/// An empty folder for what is exported next. The last export is not needed
/// anymore: it was copied to where the user wanted it.
Future<Directory> _exportFolder() async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/exports');
  if (await dir.exists()) await dir.delete(recursive: true);
  return dir.create(recursive: true);
}

Future<File> _exportFile(String name) async => File('${(await _exportFolder()).path}/$name');

Future<void> _discard(File file) async {
  try {
    await file.delete();
  } on FileSystemException {
    // It goes with the next export.
  }
}

/// Recognizes text on new pages and makes a searchable PDF, to give to
/// [shareFile] or [saveFile]. [watermark] is the mark of the Free plan.
Future<File> createPdf(
  ScanDocument doc,
  Storage storage, {
  required bool watermark,
  String? password,
  OnPages? onPages,
}) async {
  await recognizeText(doc, storage.root.path, onPages: onPages);
  final font = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
  final file = await _exportFile(ExportFormat.pdf.fileName(doc));
  await writePdf(
    doc,
    storage.root.path,
    file.path,
    watermark: watermark,
    textFont: font,
    stampFonts: await stampFonts(doc.stamps),
    password: password,
  );
  return file;
}

/// The font files a document's watermark and page numbers need.
Future<Map<StampFont, ByteData>> stampFonts(Stamps stamps) async => {
      for (final font in {
        ?stamps.watermark?.look.font,
        if (stamps.numbers case final numbers?) numberLook(numbers, stamps.watermark).font,
      })
        font: await rootBundle.load(font.asset),
    };

/// Null when there is no text to put in a Word file.
Future<File?> createOffice(ScanDocument doc, Storage storage, ExportFormat format, {OnPages? onPages}) async {
  final word = format == ExportFormat.word;
  if (word && (await documentText(doc, storage, onPages: onPages)).isEmpty) return null;
  final file = await _exportFile(format.fileName(doc));
  // Only pages that go in as pictures can show the watermark and page number.
  final pictures = {
    if (!doc.stamps.isNone)
      for (final page in doc.pages)
        if (!word || (readPageText(storage.root.path, page) ?? const []).isEmpty)
          page.id: '${file.parent.path}/${page.id}.stamped.jpg',
  };
  try {
    for (final page in doc.pages) {
      if (pictures[page.id] case final path?) await File(path).writeAsBytes(await picture(doc, page, storage));
    }
    await (word ? writeWord : writePowerPoint)(doc, storage.root.path, file.path, pictures: pictures);
  } finally {
    for (final path in pictures.values) {
      await _discard(File(path));
    }
  }
  return file;
}

/// Opens the system share sheet, which makes its own copy of [file]. Deletes
/// [file] afterwards.
Future<void> shareFile(ScanDocument doc, File file, ExportFormat format) async {
  try {
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: format.mimeType)], title: doc.name));
  } finally {
    await _discard(file);
  }
}

/// Shares a small file that isn't a document.
Future<void> shareBytes(String fileName, Uint8List bytes, String mimeType, {required String title}) async {
  final file = await _exportFile(fileName);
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
      await picture(doc, page, storage),
      name: '$base ${doc.pages.indexOf(page) + 1}',
    );
  }
  return true;
}

String _baseName(ScanDocument doc) => safeFileName(doc.name).replaceAll(RegExp(r'\.pdf$'), '');

/// Shares every page as a JPEG picture.
Future<void> shareImages(ScanDocument doc, Storage storage) async {
  final dir = await _exportFolder();
  final base = _baseName(doc);
  final files = <XFile>[];
  for (final (i, page) in doc.pages.indexed) {
    final bytes = await picture(doc, page, storage);
    final file = File('${dir.path}/$base ${i + 1}.jpg');
    await file.writeAsBytes(bytes, flush: true);
    files.add(XFile(file.path, mimeType: 'image/jpeg'));
  }
  await SharePlus.instance.share(ShareParams(files: files, title: doc.name));
  await _exportFolder(); // The share sheet made its own copies.
}

/// A page as it is shared: upright, with the document's own watermark and number.
Future<Uint8List> picture(ScanDocument doc, ScanPage page, Storage storage) async {
  final file = storage.resolve(page.file);
  return doc.stamps.isNone ? _jpeg(file.path, page.rotation) : stampedPicture(doc, page, await file.readAsBytes());
}

Future<Uint8List> _jpeg(String path, int rotation) => Isolate.run(() => pageAsJpeg(path, rotation));

/// All text recognized in the document, page by page.
Future<String> documentText(ScanDocument doc, Storage storage, {OnPages? onPages}) async {
  await recognizeText(doc, storage.root.path, onPages: onPages);
  return [
    for (final page in doc.pages) (readPageText(storage.root.path, page) ?? const []).map((l) => l.text).join('\n'),
  ].where((t) => t.isNotEmpty).join('\n\n');
}

/// Lets the user choose where to save it (folder picker on Android, Files app on
/// iOS). Returns false if the user cancelled. Deletes [file] afterwards.
///
/// The file picker needs the whole file in memory, twice, and a long PDF is too
/// large for that. So on Android our own code copies it from file to file.
Future<bool> saveFile(ScanDocument doc, File file, ExportFormat format) async {
  final name = format.fileName(doc);
  try {
    if (!Platform.isAndroid) {
      return await saveBytes(name, await file.readAsBytes(), format.mimeType, title: 'Save ${format.label}');
    }
    final request = {'path': file.path, 'name': name, 'type': format.mimeType};
    return await _channel.invokeMethod<bool>('save', request) ?? false;
  } on PlatformException catch (e) {
    throw FileSystemException(e.message ?? 'The file could not be saved');
  } finally {
    await _discard(file);
  }
}

/// Like [saveFile], for a small file that isn't a document.
Future<bool> saveBytes(String fileName, Uint8List bytes, String mimeType, {required String title}) async =>
    await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mimeType, dialogTitle: title) != null;
