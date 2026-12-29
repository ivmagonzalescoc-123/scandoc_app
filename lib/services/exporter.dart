import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart' show ZipFileEncoder;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import 'image_ops.dart' show Pixels;
import 'layout.dart';
import 'office_builder.dart';
import 'page_text.dart';
import 'pdf_builder.dart';
import 'scan_layout.dart';
import 'scan_reader.dart';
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

const zipMimeType = 'application/zip';

const _channel = MethodChannel('scandoc/files');

Future<Directory> _exports() async => Directory('${(await getTemporaryDirectory()).path}/exports');

/// An empty folder for what is exported next. The last export is not needed
/// anymore: it was copied to where the user wanted it.
Future<Directory> _exportFolder() async {
  final dir = await _exports();
  if (await dir.exists()) await dir.delete(recursive: true);
  return dir.create(recursive: true);
}

/// Where to write the next export. With [another], those made before it stay, to
/// share or pack them together.
Future<File> _exportFile(String name, {bool another = false}) async =>
    another ? _nextTo(await _exports(), name) : File('${(await _exportFolder()).path}/$name');

/// A file for the same export as those in [dir]. Documents can have the same
/// name, but files that are shared together can't.
File _nextTo(Directory dir, String name) {
  final dot = name.lastIndexOf('.');
  var file = File('${dir.path}/$name');
  for (var i = 2; file.existsSync(); i++) {
    file = File('${dir.path}/${name.substring(0, dot)} ($i)${name.substring(dot)}');
  }
  return file;
}

Future<void> _discard(File file) async {
  try {
    await file.delete();
  } on FileSystemException {
    // It goes with the next export.
  }
}

/// Recognizes text on new pages and makes a searchable PDF, to give to
/// [shareFiles], [saveFile] or [downloadFile]. [watermark] is the mark of the
/// Free plan.
Future<File> createPdf(
  ScanDocument doc,
  Storage storage, {
  required bool watermark,
  String? password,
  bool another = false,
  OnPages? onPages,
}) async {
  await recognizeText(doc, storage.root.path, onPages: onPages);
  final font = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
  final file = await _exportFile(ExportFormat.pdf.fileName(doc), another: another);
  await writePdf(
    [(doc: doc, watermark: watermark)],
    storage.root.path,
    file.path,
    textFont: font,
    stampFonts: await stampFonts([doc.stamps]),
    password: password,
  );
  return file;
}

/// The font files the watermarks and page numbers of documents need.
Future<Map<StampFont, ByteData>> stampFonts(Iterable<Stamps> all) async => {
      for (final font in {
        for (final stamps in all) ...{
          ?stamps.watermark?.look.font,
          if (stamps.numbers case final numbers?) numberLook(numbers, stamps.watermark).font,
        },
      })
        font: await rootBundle.load(font.asset),
    };

/// How the pages of [doc] that have text look, by their ID, to make them again
/// in Word. A page that can't be measured is left out.
Future<Map<String, ScanLayout>> _readLayouts(ScanDocument doc, Storage storage, OnPages? onPages) async {
  final paper = switch (doc.pageSize) {
    // These have no paper of their own, or too little room to type.
    PageSizeKey.auto || PageSizeKey.a6 || PageSizeKey.idCard || PageSizeKey.photo4x6 => null,
    final size => paperSizes[size],
  };
  final result = <String, ScanLayout>{};
  for (final (i, page) in doc.pages.indexed) {
    onPages?.call(i, doc.pages.length);
    final lines = readPageText(storage.root.path, page) ?? const <PageTextLine>[];
    if (lines.isEmpty) continue;
    try {
      final pixels = await openPixels(await storage.resolve(page.file).readAsBytes(), longest: 2200);
      final layout = await _readLayout(pixels, lines, page.width, page.height, paper);
      if (layout != null) result[page.id] = layout;
    } catch (_) {
      // Its text goes in without the layout.
    }
  }
  onPages?.call(doc.pages.length, doc.pages.length);
  return result;
}

// On its own, so that nothing else is copied to the isolate.
Future<ScanLayout?> _readLayout(
  Pixels pixels,
  List<PageTextLine> lines,
  int width,
  int height,
  (double, double)? paper,
) =>
    Isolate.run(() => readScan(pixels, lines, width: width, height: height, paper: paper));

/// Null when there is no text to put in a Word file. [onLayouts] is told which
/// page of a Word file is being made.
Future<File?> createOffice(
  ScanDocument doc,
  Storage storage,
  ExportFormat format, {
  bool another = false,
  OnPages? onPages,
  OnPages? onLayouts,
}) async {
  final word = format == ExportFormat.word;
  if (word && (await documentText(doc, storage, onPages: onPages, words: true)).isEmpty) return null;
  final file = await _exportFile(format.fileName(doc), another: another);
  final layouts = word ? await _readLayouts(doc, storage, onLayouts) : const <String, ScanLayout>{};
  // Only pages that go in as pictures can show the watermark and page number.
  final pictures = {
    if (!doc.stamps.isNone)
      for (final page in doc.pages)
        if (!word || (layouts[page.id]?.isPicture ?? (readPageText(storage.root.path, page) ?? const []).isEmpty))
          page.id: '${file.parent.path}/${page.id}.stamped.jpg',
  };
  try {
    for (final page in doc.pages) {
      if (pictures[page.id] case final path?) await File(path).writeAsBytes(await picture(doc, page, storage));
    }
    if (word) {
      await writeWord(doc, storage.root.path, file.path, pictures: pictures, layouts: layouts);
    } else {
      await writePowerPoint(doc, storage.root.path, file.path, pictures: pictures);
    }
  } finally {
    for (final path in pictures.values) {
      await _discard(File(path));
    }
  }
  return file;
}

/// Packs [files] in one ZIP file, and deletes them. They aren't made smaller:
/// PDFs already are.
Future<File> createZip(List<File> files, String name) async {
  final zip = await _exportFile(safeFileName(name, 'zip'), another: true);
  await _pack(zip.path, [for (final file in files) file.path]);
  for (final file in files) {
    await _discard(file);
  }
  return zip;
}

Future<void> _pack(String zip, List<String> paths) => Isolate.run(() {
      final encoder = ZipFileEncoder()..create(zip, level: ZipFileEncoder.store);
      try {
        for (final path in paths) {
          encoder.addFileSync(File(path), null, ZipFileEncoder.store);
        }
      } finally {
        encoder.closeSync();
      }
    });

/// Opens the phone's own print window with all pages of these documents. Paper
/// can't be locked or searched, so this PDF has no password and no text.
Future<void> printDocuments(List<PdfPart> parts, Storage storage) async {
  // Not with the exports: it is needed until the window is closed.
  final folder = Directory('${(await getTemporaryDirectory()).path}/prints');
  if (await folder.exists()) await folder.delete(recursive: true);
  await folder.create(recursive: true);
  final file = File('${folder.path}/print.pdf');
  await writePdf(
    parts,
    storage.root.path,
    file.path,
    stampFonts: await stampFonts([for (final part in parts) part.doc.stamps]),
  );
  final name = parts.length == 1 ? parts.single.doc.name : 'ScanDoc, ${parts.length} documents';
  if (!canDownload) {
    await Printing.layoutPdf(onLayout: (_) => file.readAsBytes(), name: name);
    return _discard(file);
  }
  try {
    await _channel.invokeMethod<void>('print', {
      'path': file.path,
      'name': name,
      'pages': parts.fold(0, (sum, part) => sum + part.doc.pages.length),
    });
  } on PlatformException catch (e) {
    await _discard(file);
    throw FileSystemException(e.message ?? 'The print window can’t be opened');
  }
}

/// Opens the system share sheet, which makes its own copies. Deletes [files]
/// afterwards. Returns false if the user closed it again.
Future<bool> shareFiles(List<File> files, String mimeType, {required String title}) async {
  try {
    final result = await SharePlus.instance.share(
      ShareParams(files: [for (final file in files) XFile(file.path, mimeType: mimeType)], title: title),
    );
    return result.status != ShareResultStatus.dismissed;
  } finally {
    for (final file in files) {
      await _discard(file);
    }
  }
}

/// Shares a small file that isn't a document.
Future<void> shareBytes(String fileName, Uint8List bytes, String mimeType, {required String title}) async {
  final file = await _exportFile(fileName);
  await file.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: mimeType)], title: title));
}

/// Whether pictures and downloads may be saved. Only Android 9 and older asks
/// the user, once.
Future<bool> maySave() => Gal.requestPermission();

/// Saves pages as JPEG pictures in the phone's photo gallery, if [maySave].
/// [onPages] gets the number of saved pages.
Future<void> saveImages(ScanDocument doc, List<ScanPage> pages, Storage storage, {OnPages? onPages}) async {
  final base = _baseName(doc);
  for (final (i, page) in pages.indexed) {
    onPages?.call(i, pages.length);
    await Gal.putImageBytes(
      await picture(doc, page, storage),
      name: '$base ${doc.pages.indexOf(page) + 1}',
    );
  }
}

String _baseName(ScanDocument doc) => safeFileName(doc.name).replaceAll(RegExp(r'\.pdf$'), '');

/// Every page of these documents as a JPEG picture, to give to [shareFiles].
Future<List<File>> createImages(List<ScanDocument> docs, Storage storage, {OnPages? onPages}) async {
  final dir = await _exportFolder();
  final total = docs.fold(0, (sum, doc) => sum + doc.pages.length);
  final files = <File>[];
  try {
    for (final doc in docs) {
      for (final (i, page) in doc.pages.indexed) {
        onPages?.call(files.length, total);
        final file = _nextTo(dir, '${_baseName(doc)} ${i + 1}.jpg');
        files.add(await file.writeAsBytes(await picture(doc, page, storage), flush: true));
      }
    }
  } catch (_) {
    // They can be from a locked document.
    await _exportFolder();
    rethrow;
  }
  return files;
}

/// A page as it is shared: upright, with the document's own watermark and number.
Future<Uint8List> picture(ScanDocument doc, ScanPage page, Storage storage) async {
  final bytes = await storage.resolve(page.file).readAsBytes();
  final ready = doc.stamps.isNone && page.rotation == 0 && page.file.endsWith('.jpg');
  return ready ? bytes : stampedPicture(doc, page, bytes);
}

/// All text recognized in the document, page by page.
Future<String> documentText(ScanDocument doc, Storage storage, {OnPages? onPages, bool words = false}) async {
  await recognizeText(doc, storage.root.path, onPages: onPages, words: words);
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

/// Only Android has a folder for downloads that every app may save in.
bool get canDownload => defaultTargetPlatform == TargetPlatform.android;

/// Where [downloadFile] saves, as people see it.
const downloadsFolder = 'Downloads > ScanDoc';

/// Saves a file in [downloadsFolder] without asking where, if [maySave]. For
/// several files, which would need as many windows otherwise. Deletes [file]
/// afterwards.
Future<void> downloadFile(File file, String name, String mimeType) async {
  final request = {'path': file.path, 'name': name, 'type': mimeType};
  try {
    await _channel.invokeMethod<void>('download', request);
  } on PlatformException catch (e) {
    throw FileSystemException(e.message ?? 'The file could not be saved');
  } finally {
    await _discard(file);
  }
}

/// Opens [downloadsFolder] in the phone's own file manager. Returns false if
/// that isn't possible.
Future<bool> showDownloads() async {
  try {
    return await _channel.invokeMethod<bool>('showDownloads') ?? false;
  } on PlatformException {
    return false;
  }
}

/// Like [saveFile], for a small file that isn't a document.
Future<bool> saveBytes(String fileName, Uint8List bytes, String mimeType, {required String title}) async =>
    await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mimeType, dialogTitle: title) != null;
