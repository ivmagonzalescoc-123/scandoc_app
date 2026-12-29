import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../models.dart';

/// One line of recognized text and where it sits on the unrotated page image,
/// in pixels. Corners are named from the reader's point of view, so a sideways
/// line keeps its direction.
class PageTextLine {
  const PageTextLine(this.text, this.topLeft, this.topRight, this.bottomLeft, [this.words, this.sure]);

  final String text;
  final Point<num> topLeft, topRight, bottomLeft;

  /// Every word on its own. Null for a word itself, and for lines that were read
  /// by ScanDoc 0.6 or older.
  final List<PageTextLine>? words;

  /// How sure text recognition is of a word, up to 1. It is 0 when it doesn't
  /// tell, and null for lines, and for words read by ScanDoc 0.8 or older.
  final double? sure;

  List<dynamic> toJson() =>
      [text, topLeft.x, topLeft.y, topRight.x, topRight.y, bottomLeft.x, bottomLeft.y, ?words, ?sure];

  factory PageTextLine.fromJson(List<dynamic> j) => PageTextLine(
        j[0] as String,
        Point(j[1] as num, j[2] as num),
        Point(j[3] as num, j[4] as num),
        Point(j[5] as num, j[6] as num),
        switch (j.elementAtOrNull(7)) {
          final List<dynamic> words => [for (final word in words) PageTextLine.fromJson(word as List)],
          _ => null,
        },
        switch (j.elementAtOrNull(7)) { final num sure => sure.toDouble(), _ => null },
      );
}

/// Recognized text is cached next to the page image.
String textFileFor(String pageFile) => '$pageFile.text.json';

/// Reads the cached text of a page, or null if it was never recognized.
List<PageTextLine>? readPageText(String rootPath, ScanPage page) {
  try {
    final data = jsonDecode(File('$rootPath/${textFileFor(page.file)}').readAsStringSync()) as List;
    return [for (final line in data) PageTextLine.fromJson(line as List)];
  } catch (_) {
    return null; // Missing or damaged: recognize it again.
  }
}

/// Told how many pages are finished, of how many.
typedef OnPages = void Function(int done, int total);

/// Recognizes the text of pages that have not been read yet (Latin script, on
/// the device, works offline). Failures are skipped: the PDF is still exported,
/// that page just isn't searchable. A book takes minutes the first time, so
/// [onPages] can show how far it is. With [words], pages that were read by an
/// older version, without what a Word file needs, are read again.
Future<void> recognizeText(ScanDocument doc, String rootPath, {OnPages? onPages, bool words = false}) async {
  bool known(ScanPage page) {
    final lines = readPageText(rootPath, page);
    return lines != null &&
        !(words && lines.any((line) => line.words == null || line.words!.any((word) => word.sure == null)));
  }

  final pending = [for (final p in doc.pages) if (!known(p)) p];
  if (pending.isEmpty) return;

  final recognizer = TextRecognizer();
  try {
    for (final (i, page) in pending.indexed) {
      onPages?.call(i, pending.length);
      try {
        final result = await recognizer.processImage(InputImage.fromFilePath('$rootPath/${page.file}'));
        final lines = [
          for (final block in result.blocks)
            for (final line in block.lines)
              if (line.cornerPoints.length == 4)
                PageTextLine(line.text, line.cornerPoints[0], line.cornerPoints[1], line.cornerPoints[3], [
                  for (final word in line.elements)
                    if (word.cornerPoints.length == 4)
                      PageTextLine(
                        word.text,
                        word.cornerPoints[0],
                        word.cornerPoints[1],
                        word.cornerPoints[3],
                        null,
                        word.confidence ?? 0,
                      ),
                ]),
        ];
        await File('$rootPath/${textFileFor(page.file)}').writeAsString(jsonEncode(lines), flush: true);
      } catch (_) {}
    }
    onPages?.call(pending.length, pending.length);
  } finally {
    try {
      await recognizer.close();
    } catch (_) {}
  }
}
