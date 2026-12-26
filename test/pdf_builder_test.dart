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

  /// Writes the PDF, and checks that no other file is left.
  Future<Uint8List> build(ScanDocument doc, {required bool watermark, ByteData? textFont, bool isolate = false}) async {
    final folder = await root.createTemp('out');
    final path = '${folder.path}/test.pdf';
    await (isolate ? writePdf : writePdfHere)([(doc: doc, watermark: watermark)], root.path, path, textFont: textFont);
    expect([for (final f in folder.listSync()) f.uri.pathSegments.last], ['test.pdf']);
    return File(path).readAsBytes();
  }

  List<String> mediaBoxes(List<int> bytes) =>
      RegExp(r'/MediaBox\s*\[([^\]]+)\]').allMatches(latin1.decode(bytes)).map((m) => m[1]!.trim()).toList();

  test('builds one page per scan with paper orientation following rotation', () async {
    final bytes = await build(doc([0, 90, 180, 270], PageSizeKey.a4), watermark: true);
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
    final searchable = await build(d, watermark: false, textFont: font, isolate: true);
    expect(latin1.decode(searchable), contains('/ToUnicode'));
    final out = Platform.environment['SCANDOC_PDF_OUT'];
    if (out != null) await File(out).writeAsBytes(searchable);

    final plain = latin1.decode(await build(d, watermark: false));
    expect(plain.contains('/ToUnicode'), isFalse);
  });

  test('watermark adds a font; premium export has none', () async {
    final free = latin1.decode(await build(doc([0], PageSizeKey.auto), watermark: true));
    final premium = latin1.decode(await build(doc([0], PageSizeKey.auto), watermark: false));
    expect(free.contains('/Font'), isTrue);
    expect(premium.contains('/Font'), isFalse);
  });

  test('scans go in as they are, and other pictures on white', () async {
    final color = img.encodeJpg(img.fill(img.Image(width: 60, height: 80), color: img.ColorRgb8(200, 30, 30)));
    // With one color channel, which the image package can't write.
    final gray = base64Decode('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVlZF9VXVtqeJmBanGQc1tdhbWGk'
        'J6jq62rZ4C8ybqmx5moq6T/wAALCAAIAAgBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAABP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AI//Z');
    // Red, half see-through on the right.
    final clear = img.Image(width: 2, height: 1, numChannels: 4)
      ..setPixelRgba(0, 0, 255, 0, 0, 255)
      ..setPixelRgba(1, 0, 255, 0, 0, 51);
    final files = {'color.jpg': color, 'gray.jpg': gray, 'clear.png': img.encodePng(clear)};
    for (final MapEntry(:key, :value) in files.entries) {
      await File('${root.path}/pages/$key').writeAsBytes(value);
    }
    final mixed = doc([0], PageSizeKey.a4).withPages([
      for (final name in files.keys) ScanPage(id: name, file: 'pages/$name', width: 60, height: 80),
    ]);
    final bytes = await build(mixed, watermark: true);
    final out = Platform.environment['SCANDOC_PDF_OUT'];
    if (out != null) await File('$out.mixed.pdf').writeAsBytes(bytes);
    final text = latin1.decode(bytes);

    /// What is stored for the picture with this in its description.
    List<int> stream(String description) {
      final at = text.indexOf('stream\n', text.indexOf(description)) + 7;
      return bytes.sublist(at, text.indexOf('\nendstream', at));
    }

    expect(stream('/Filter/DCTDecode/ColorSpace/DeviceRGB'), color);
    expect(stream('/Filter/DCTDecode/ColorSpace/DeviceGray'), gray);
    expect(zlib.decode(stream('/Filter/FlateDecode/ColorSpace/DeviceRGB')), [255, 0, 0, 255, 204, 204]);

    // Readers find everything through this number, so it counts every byte.
    final table = int.parse(RegExp(r'startxref\n(\d+)\n%%EOF').firstMatch(text)![1]!);
    expect(text.substring(table), matches(RegExp(r'^\d+ 0 obj\n<<[^\n]*/Type/XRef')));
  });

  test('several documents go in one PDF, each on its own paper', () async {
    final folder = await root.createTemp('out');
    final parts = [
      (doc: doc([0], PageSizeKey.a4), watermark: true),
      (doc: doc([90, 0], PageSizeKey.letter), watermark: false),
    ];
    await writePdf(parts, root.path, '${folder.path}/x.pdf');
    final boxes = mediaBoxes(File('${folder.path}/x.pdf').readAsBytesSync());
    expect(boxes, hasLength(3));
    expect(boxes[0], startsWith('0 0 841.89'));
    expect(boxes[1], startsWith('0 0 612'));
    expect(boxes[2], startsWith('0 0 792'));
  });

  test('a page that can’t be read leaves no half PDF behind', () async {
    await File('${root.path}/pages/broken.png').writeAsString('not a picture');
    final folder = await root.createTemp('out');
    final broken = doc([0], PageSizeKey.a4).withPages([
      ScanPage(id: 'a', file: 'pages/a.png', width: 20, height: 10),
      ScanPage(id: 'b', file: 'pages/broken.png', width: 20, height: 10),
    ]);
    await expectLater(writePdf([(doc: broken, watermark: false)], root.path, '${folder.path}/x.pdf'), throwsA(anything));
    expect(folder.listSync(), isEmpty);
  });
}
