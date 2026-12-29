import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/models.dart';
import 'package:scandoc/services/font_widths.dart';
import 'package:scandoc/services/office_builder.dart';
import 'package:scandoc/services/page_text.dart';
import 'package:scandoc/services/scan_layout.dart';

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

/// Every tag that is opened must be closed, or Word says the file is damaged.
void _expectWhole(String name, String xml) {
  final open = <String>[];
  for (final tag in RegExp(r'<(/?)([\w:]+)[^>]*?(/?)>').allMatches(xml)) {
    if (tag[1] == '/') {
      expect(open.isEmpty ? null : open.removeLast(), tag[2], reason: name);
    } else if (tag[3] != '/') {
      open.add(tag[2]!);
    }
  }
  expect(open, isEmpty, reason: name);
}

ScanParagraph _paragraph(String text, double at, {TextSide side = TextSide.left, List<TabStop> tabs = const [], int? color}) =>
    ScanParagraph(
      runs: [TextRun(text, size: 11, color: color)],
      side: side,
      left: 0,
      first: 0,
      right: 0,
      tabs: tabs,
      size: 11,
      baselines: [at],
    );

ScanLayout _layout(List<ScanPart> parts, {List<ScanPicture> pictures = const [], int? tint}) => ScanLayout(
      width: 595.28,
      height: 841.89,
      font: DocumentFont.times,
      left: 72,
      right: 523,
      top: 60,
      shift: 0,
      parts: parts,
      pictures: pictures,
      tint: tint,
    );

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
    for (final MapEntry(key: name, value: xml) in parts.entries.where((e) => e.value != 'jpg')) {
      _expectWhole(name, xml);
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
    // A section for every page.
    expect('<w:type w:val="nextPage"/>'.allMatches(xml), hasLength(3));
    expect(parts.keys.where((n) => n.endsWith('.jpg')), ['word/media/page1.jpg']);
    // A4 is 595 by 842 points, in twentieths.
    expect(xml, contains('w:w="11906" w:h="16838"'));
  });

  test('Word gets the layout of a page: tabs, a table, columns and pictures', () async {
    final jpeg = img.encodeJpg(img.Image(width: 20, height: 20));
    ScanPicture picture(double top, {bool faint = false}) =>
        (box: (left: 100, top: top, right: 200, bottom: top + 50), jpeg: jpeg, faint: faint, front: false);
    ScanCell cell(int row, int column, String text, {int columns = 1, int? shade}) => ScanCell(
          row, column, 1, columns, (left: 72, top: 100, right: 200, bottom: 120))
      ..parts = [_paragraph(text, 115)]
      ..shade = shade
      ..up = 0.5
      ..down = 0.5;
    final first = _layout([
      _paragraph('Name:\t', 80, tabs: [(at: 200, side: TextSide.left, line: true)]),
      ScanTable([72, 200, 523], [100, 120, 140], [
        cell(0, 0, 'Subject', shade: 0xD9E2F3),
        cell(0, 1, 'Room'),
        cell(1, 0, 'Total', columns: 2),
      ], 5),
      ScanColumns([
        (left: 72, right: 280, parts: [_paragraph('Left', 170)]),
        (left: 310, right: 523, parts: [_paragraph('Right <&>', 170, color: 0xC00000)]),
      ], top: 160, bottom: 180, line: true),
      _paragraph('Below', 200, side: TextSide.center),
    ], pictures: [picture(300, faint: true), picture(20)]);
    final parts = open(
      await written(
        (doc, rootPath, path) => writeWord(doc, rootPath, path, layouts: {'1': first, '3': _layout([_paragraph('Last', 80)])}),
        doc(),
      ),
      'layout.docx',
    );
    final xml = parts['word/document.xml']!;
    expect(xml, contains('<w:tab w:val="left" w:leader="underscore" w:pos="4000"/>'));
    expect(xml, contains('<w:gridSpan w:val="2"/>'));
    expect(xml, contains('w:fill="D9E2F3"'));
    expect(xml, contains('<w:cols w:num="2" w:equalWidth="0" w:sep="1"><w:col w:w="4160" w:space="600"/><w:col w:w="4260"/></w:cols>'));
    expect('<w:br w:type="column"/>'.allMatches(xml), hasLength(1));
    expect(xml, contains('Right &lt;&amp;&gt;'));
    expect(xml, contains('<w:color w:val="C00000"/>'));
    expect(xml, contains('<w:jc w:val="center"/>'));
    // The columns and what is below them stay on the page.
    expect('<w:type w:val="continuous"/>'.allMatches(xml), hasLength(2));
    expect('<w:type w:val="nextPage"/>'.allMatches(xml), hasLength(3));
    expect(parts['word/styles.xml'], contains('Times New Roman'));

    // The watermark is in the header, behind the text. The next page has none.
    expect('<w:drawing>'.allMatches(parts['word/header1.xml']!), hasLength(1));
    expect(parts['word/header2.xml'], isNot(contains('<w:drawing>')));
    // A picture on the first page, and the page without text.
    expect('<w:drawing>'.allMatches(xml), hasLength(2));
    expect(parts.keys.where((n) => n.endsWith('.jpg')), hasLength(3));
  });

  test('Word gets the color of lines, and handwriting in front of a colored cell', () async {
    final jpeg = img.encodeJpg(img.Image(width: 20, height: 20));
    ScanPicture picture(double top, bool front) =>
        (box: (left: 100, top: top, right: 200, bottom: top + 50), jpeg: jpeg, faint: false, front: front);
    final cell = ScanCell(0, 0, 1, 1, (left: 72, top: 100, right: 523, bottom: 150))
      ..shade = 0xFFF2C8
      ..up = 0.5
      ..down = 0.5;
    final page = _layout([
      _paragraph('Title', 80)..ruleBelow = (away: 4, thickness: 2, color: 0xC81E28),
      ScanTable([72, 523], [100, 150], [cell], 5)..color = 0x808080,
    ], pictures: [picture(100, true), picture(300, false)]);
    final parts = open(
      await written((doc, rootPath, path) => writeWord(doc, rootPath, path, layouts: {'1': page}), doc()),
      'colors.docx',
    );
    final xml = parts['word/document.xml']!;
    expect(RegExp(r'<w:bottom [^>]*w:color="C81E28"').hasMatch(xml), isTrue);
    expect(xml, contains('w:color="808080"'));
    expect('behindDoc="0"'.allMatches(xml), hasLength(1));
  });

  test('Word gets a page that was written by hand as a picture', () async {
    final parts = open(
      await written(
        (doc, rootPath, path) => writeWord(doc, rootPath, path, layouts: {'1': ScanLayout.picture(595.28, 841.89)}),
        doc(),
      ),
      'hand.docx',
    );
    // What was recognized on it is only a guess.
    expect(RegExp('Notice of Meeting').allMatches(parts['word/document.xml']!), hasLength(1), reason: 'only on page 3');
    // Beside the page without text.
    expect(parts.keys.where((n) => n.endsWith('.jpg')), hasLength(2));
  });

  test('how sure text recognition was is kept with the text', () {
    PageTextLine again(PageTextLine line) => PageTextLine.fromJson(jsonDecode(jsonEncode(line)) as List);
    const at = Point(0, 0);
    final line = again(const PageTextLine('Two words', at, at, at, [
      PageTextLine('Two', at, at, at, null, 0.91),
      PageTextLine('words', at, at, at),
    ]));
    expect([for (final w in line.words!) w.sure], [0.91, null]);
    expect(line.sure, isNull);
    expect(again(const PageTextLine('Old', at, at, at)).words, isNull);
  });

  test('Word gets the color of the paper, if all pages have the same', () async {
    Future<Map<String, String>> pages(int last) async => open(
          await written(
            (doc, rootPath, path) => writeWord(doc, rootPath, path, layouts: {
              for (final (i, page) in doc.pages.indexed)
                page.id: _layout([_paragraph('Page', 80)], tint: i == 2 ? last : 0xFFF2C8),
            }),
            doc(),
          ),
          'tint.docx',
        );
    final same = await pages(0xFFF0CC);
    expect(same['word/document.xml'], contains('<w:background w:color="FFF2C8"/>'));
    expect(same['word/settings.xml'], contains('<w:displayBackgroundShape/>'));
    expect(same.keys.where((n) => n.endsWith('.jpg')), isEmpty);
    // Else each page gets a picture of its own color.
    final other = await pages(0xC8E0FF);
    expect(other['word/document.xml'], isNot(contains('<w:background')));
    expect(other.keys.where((n) => n.endsWith('.jpg')), hasLength(3));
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
