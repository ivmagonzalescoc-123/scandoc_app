import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/models.dart';
import 'package:scandoc/services/office_builder.dart';
import 'package:scandoc/services/page_text.dart';

PageTextLine _line(String text, num x, num y, num width, [num height = 40]) =>
    PageTextLine(text, Point(x, y), Point(x + width, y), Point(x, y + height));

/// The same line on a page image that lies on its side.
PageTextLine _sideways(PageTextLine l) {
  Point<num> turn(Point<num> p) => Point(3000 - p.y, p.x);
  return PageTextLine(l.text, turn(l.topLeft), turn(l.topRight), turn(l.bottomLeft));
}

final _letter = [
  _line('Notice of Meeting', 200, 100, 700, 80),
  _line('All members are asked to come to the meet-', 250, 300, 1550),
  _line('ing on Friday. Tom & Ana <will> bring the', 200, 350, 1600),
  _line('papers.', 200, 400, 250),
  _line('A new paragraph starts here.', 200, 520, 900),
  _line('1. Bring an ID that is still valid this year', 200, 600, 1600),
  _line('2. Bring a pen', 200, 650, 500),
];

const _paragraphs = [
  'Notice of Meeting',
  'All members are asked to come to the meeting on Friday. Tom & Ana <will> bring the papers.',
  'A new paragraph starts here.',
  '1. Bring an ID that is still valid this year',
  '2. Bring a pen',
];

void main() {
  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('scandoc_test');
    await Directory('${root.path}/pages').create();
    // A page with a dark band at its top, to see which way up it is.
    final page = img.fill(img.Image(width: 200, height: 300), color: img.ColorRgb8(255, 255, 255));
    img.fillRect(page, x1: 0, y1: 0, x2: 199, y2: 40, color: img.ColorRgb8(7, 95, 135));
    await File('${root.path}/pages/a.png').writeAsBytes(img.encodePng(page));
    await File('${root.path}/pages/b.jpg').writeAsBytes(img.encodeJpg(page));
    await File('${root.path}/pages/a.png.text.json').writeAsString(jsonEncode(_letter));
    await File('${root.path}/pages/b.jpg.text.json').writeAsString('[]');
  });

  tearDownAll(() => root.delete(recursive: true));

  ScanDocument doc({PageSizeKey size = PageSizeKey.a4}) => ScanDocument(
        id: 'd',
        name: 'Test',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pageSize: size,
        pages: [
          ScanPage(id: '1', file: 'pages/a.png', width: 2000, height: 3000),
          ScanPage(id: '2', file: 'pages/b.jpg', width: 2000, height: 3000, rotation: 90),
          ScanPage(id: '3', file: 'pages/a.png', width: 2000, height: 3000, rotation: 180),
        ],
      );

  Future<Uint8List> written(
    Future<void> Function(ScanDocument doc, String rootPath, String path) write,
    ScanDocument doc,
  ) async {
    final file = File('${root.path}/out.zip');
    await write(doc, root.path, file.path);
    return file.readAsBytes();
  }

  /// Opens the file, and checks that every part it points to is there.
  Map<String, String> open(Uint8List bytes, String extension) {
    final files = ZipDecoder().decodeBytes(bytes);
    final parts = {
      for (final f in files) f.name: f.name.endsWith('.jpg') ? 'jpg' : utf8.decode(f.readBytes()!),
    };
    for (final MapEntry(key: name, value: xml) in parts.entries.where((e) => e.key.endsWith('.rels'))) {
      final folder = name.replaceFirst(RegExp(r'_rels/[^/]+$'), '');
      for (final target in RegExp(r'Target="([^"]+)"').allMatches(xml)) {
        expect(parts, contains(Uri.parse(folder).resolve(target[1]!).path), reason: name);
      }
    }
    final out = Platform.environment['SCANDOC_OFFICE_OUT'];
    if (out != null) File('$out.$extension').writeAsBytesSync(bytes);
    return parts;
  }

  test('lines are joined into paragraphs, also when the page lies sideways', () {
    expect(joinLines(_letter).map((p) => p.text), _paragraphs);
    expect(joinLines([for (final l in _letter) _sideways(l)]).map((p) => p.text), _paragraphs);
    expect(joinLines([_line(' ', 0, 0, 0, 0), _line('a', 0, 0, 0, 0), _line('b', 0, 0, 0, 0)]).map((p) => p.text), ['a', 'b']);
  });

  test('Word gets the text, and a picture of a page without text', () async {
    final parts = open(await written(writeWord, doc()), 'docx');
    final xml = parts['word/document.xml']!;
    final text = [for (final m in RegExp(r'<w:t [^>]*>([^<]*)</w:t>').allMatches(xml)) m[1]!];
    expect(text.take(5), [for (final p in _paragraphs) const HtmlEscape(HtmlEscapeMode.element).convert(p)]);
    expect(text, hasLength(10));
    expect('<w:pageBreakBefore/>'.allMatches(xml), hasLength(2));
    // The title is larger than the usual text.
    expect('<w:sz '.allMatches(xml), hasLength(2));
    expect(parts.keys.where((n) => n.endsWith('.jpg')), ['word/media/page2.jpg']);
    // A4 is 595 by 842 points, in twentieths.
    expect(xml, contains('w:w="11906" w:h="16838"'));
  });

  test('PowerPoint gets a slide per page, shaped like the first one', () async {
    final parts = open(await written(writePowerPoint, doc()), 'pptx');
    expect(parts.keys.where((n) => n.startsWith('ppt/slides/slide')), hasLength(3));
    expect(parts.keys.where((n) => n.endsWith('.jpg')), hasLength(3));
    final size = RegExp(r'sldSz cx="(\d+)" cy="(\d+)"').firstMatch(parts['ppt/presentation.xml']!)!;
    final width = int.parse(size[1]!), height = int.parse(size[2]!);
    expect(height, 9144000);
    expect(width / height, closeTo(595.28 / 841.89, 0.001));
    // The page that lies sideways fits the width.
    expect(parts['ppt/slides/slide2.xml'], contains('<a:ext cx="$width" '));
  });

  test('a very long receipt still makes a slide PowerPoint accepts', () async {
    final receipt = ScanDocument(
      id: 'd', name: 'R', createdAt: DateTime(2026), updatedAt: DateTime(2026),
      pages: [ScanPage(id: '1', file: 'pages/b.jpg', width: 100, height: 3000)],
    );
    final parts = open(await written(writePowerPoint, receipt), 'receipt.pptx');
    expect(parts['ppt/presentation.xml'], contains('sldSz cx="914400" cy="9144000"'));
  });
}
