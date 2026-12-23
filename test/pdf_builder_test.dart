import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/models.dart';
import 'package:scandoc/services/pdf_builder.dart';

// A small landscape image (wider than tall), like a sideways scan.
final _png = img.encodePng(img.Image(width: 20, height: 10));

void main() {
  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('scandoc_test');
    await Directory('${root.path}/pages').create();
    await File('${root.path}/pages/a.png').writeAsBytes(_png);
  });

  tearDownAll(() => root.delete(recursive: true));

  ScanDocument doc(List<int> rotations, PageSizeKey size) => ScanDocument(
        id: 'd',
        name: 'Test',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pageSize: size,
        pages: [
          for (final (i, r) in rotations.indexed)
            ScanPage(id: 'p$i', file: 'pages/a.png', width: 2000, height: 1000, rotation: r),
        ],
      );

  List<String> mediaBoxes(List<int> bytes) =>
      RegExp(r'/MediaBox\s*\[([^\]]+)\]').allMatches(latin1.decode(bytes)).map((m) => m[1]!.trim()).toList();

  test('builds one page per scan with paper orientation following rotation', () async {
    final bytes = await buildPdfSync(doc([0, 90, 180, 270], PageSizeKey.a4), root.path, watermark: true);
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
    final boxes = mediaBoxes(bytes);
    expect(boxes, hasLength(4));
    // Landscape scan: 0/180 give landscape A4, 90/270 give portrait A4.
    expect(boxes[0], startsWith('0 0 841.89'));
    expect(boxes[1], startsWith('0 0 595.28'));
    expect(boxes[2], startsWith('0 0 841.89'));
    expect(boxes[3], startsWith('0 0 595.28'));
  });

  test('recognized text is added invisibly, in every rotation', () async {
    final textFile = File('${root.path}/pages/a.png.text.json');
    // Second line has a character Roboto lacks; it must not break the export.
    await textFile.writeAsString(jsonEncode([
      ['Invoice “№ 42” – Año', 200, 100, 1000, 100, 200, 160],
      ['日本 total', 200, 300, 600, 300, 200, 360],
      ['', 0, 0, 0, 0, 0, 0],
    ]));
    addTearDown(textFile.delete);
    final font = ByteData.sublistView(await File('assets/fonts/Roboto-Regular.ttf').readAsBytes());

    final d = doc([0, 90, 180, 270], PageSizeKey.a4);
    final searchable = await buildPdf(d, root.path, watermark: false, textFont: font);
    expect(latin1.decode(searchable), contains('/ToUnicode'));
    final out = Platform.environment['SCANDOC_PDF_OUT'];
    if (out != null) await File(out).writeAsBytes(searchable);

    final plain = latin1.decode(await buildPdfSync(d, root.path, watermark: false));
    expect(plain.contains('/ToUnicode'), isFalse);
  });

  test('watermark adds a font; premium export has none', () async {
    final free = latin1.decode(await buildPdfSync(doc([0], PageSizeKey.auto), root.path, watermark: true));
    final premium = latin1.decode(await buildPdfSync(doc([0], PageSizeKey.auto), root.path, watermark: false));
    expect(free.contains('/Font'), isTrue);
    expect(premium.contains('/Font'), isFalse);
  });
}
