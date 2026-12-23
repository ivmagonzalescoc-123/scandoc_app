import 'dart:convert';
import 'dart:io';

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

  test('watermark adds a font; premium export has none', () async {
    final free = latin1.decode(await buildPdfSync(doc([0], PageSizeKey.auto), root.path, watermark: true));
    final premium = latin1.decode(await buildPdfSync(doc([0], PageSizeKey.auto), root.path, watermark: false));
    expect(free.contains('/Font'), isTrue);
    expect(premium.contains('/Font'), isFalse);
  });
}
