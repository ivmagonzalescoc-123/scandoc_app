import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/services/page_text.dart';
import 'package:scandoc/services/scan_layout.dart';
import 'package:scandoc/services/scan_reader.dart';

final _black = img.ColorRgb8(20, 20, 20);

/// A drawn A4 page of 150 dots per inch, with what the recognizer would say.
class _Page {
  _Page([img.Color? paper]) {
    img.fill(image, color: paper ?? img.ColorRgb8(250, 250, 250));
  }

  final image = img.Image(width: 1240, height: 1754, numChannels: 4);
  final lines = <PageTextLine>[];

  static int wide(String text, img.BitmapFont font) =>
      text.codeUnits.fold(0, (sum, c) => sum + (font.characters[c]?.xAdvance ?? font.base ~/ 3));

  /// Writes a line that starts at [x], with [y] at the top of it.
  void text(int x, int y, String text, {img.BitmapFont? font, img.Color? color, bool bold = false}) {
    final f = font ?? img.arial24, words = <PageTextLine>[];
    PageTextLine at(String text, int x, int width) =>
        PageTextLine(text, Point(x, y), Point(x + width, y), Point(x, y + f.lineHeight));
    var left = x;
    for (final word in text.split(' ')) {
      for (var i = 0; i < (bold ? 3 : 1); i++) {
        img.drawString(image, word, font: f, x: left + i, y: y, color: color ?? _black);
      }
      words.add(at(word, left, wide(word, f)));
      left += wide('$word ', f);
    }
    lines.add(PageTextLine(text, words.first.topLeft, words.last.topRight, words.first.bottomLeft, words));
  }

  /// Writes like a pen: no letter is as high, as straight or in the same place as
  /// the one before it. [sure] is what the recognizer thinks of its guess.
  void hand(int x, int y, String text, {img.Color? color, double sure = 0}) {
    final words = <PageTextLine>[], ink = color ?? img.ColorRgb8(30, 50, 160);
    var left = x, i = 0;
    for (final word in text.split(' ')) {
      final start = left;
      var top = image.height, bottom = 0;
      for (final c in word.codeUnits) {
        final letter = img.arial48.characters[c]!;
        final one = img.Image(width: letter.xAdvance + 6, height: img.arial48.lineHeight, numChannels: 4);
        img.drawChar(one, String.fromCharCode(c), font: img.arial48, x: 3, y: 0, color: ink);
        final wide = one.width * const [0.62, 0.8, 0.55, 0.9, 0.7][i % 5];
        final high = one.height * const [0.7, 0.98, 0.6, 0.85, 1.08, 0.66, 0.92][i % 7];
        final turned = img.copyRotate(
          img.copyResize(one, width: wide.round(), height: high.round(), interpolation: img.Interpolation.average),
          angle: const [6, -9, 3, 11, -5][i % 5],
        );
        final from = y + const [0, 5, -4, 7, -2, 3][i % 6];
        img.compositeImage(image, turned, dstX: left, dstY: from);
        for (final dot in turned) {
          if (dot.a < 128) continue;
          (top, bottom) = (min(top, from + dot.y), max(bottom, from + dot.y));
        }
        left += (wide * 0.92).round();
        i++;
      }
      words.add(PageTextLine(word, Point(start, top), Point(left, top), Point(start, bottom), null, sure));
      left += 16;
    }
    lines.add(PageTextLine(text, words.first.topLeft, words.last.topRight, words.first.bottomLeft, words));
  }

  void center(int y, String s, {img.BitmapFont? font}) =>
      text((image.width - wide(s, font ?? img.arial24)) ~/ 2, y, s, font: font);

  /// Lines of text below each other.
  void paragraph(int x, int y, List<String> all) {
    for (final (i, s) in all.indexed) {
      text(x, y + i * 32, s);
    }
  }

  void box(int x1, int y1, int x2, int y2, [img.Color? color]) =>
      img.fillRect(image, x1: x1, y1: y1, x2: x2, y2: y2, color: color ?? _black);

  /// How a phone sees it when the paper isn't flat: the middle of every line is
  /// [high] dots lower than its ends, and more so further down.
  ScanLayout? readCurved(double high) {
    double down(num x, num y) => high * sin(x / image.width * pi) * (0.6 + 0.8 * y / image.height);
    final photo = img.Image(width: image.width, height: image.height, numChannels: 4);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        final from = (y - down(x, y)).clamp(0.0, image.height - 1.001), above = from.floor(), part = from - above;
        final a = image.getPixel(x, above), b = image.getPixel(x, above + 1);
        photo.setPixelRgb(x, y, a.r + (b.r - a.r) * part, a.g + (b.g - a.g) * part, a.b + (b.b - a.b) * part);
      }
    }
    Point<num> at(Point<num> p) => Point(p.x, p.y + down(p.x, p.y));
    PageTextLine bend(PageTextLine l) => PageTextLine(
          l.text, at(l.topLeft), at(l.topRight), at(l.bottomLeft), l.words == null ? null : [for (final w in l.words!) bend(w)], l.sure);
    return read(lines: [for (final l in lines) bend(l)], turned: photo);
  }

  ScanLayout? read({List<PageTextLine>? lines, img.Image? turned}) {
    final picture = turned ?? image;
    return readScan(
      (rgba: ByteData.sublistView(picture.toUint8List()), width: picture.width, height: picture.height),
      lines ?? this.lines,
      width: picture.width,
      height: picture.height,
    );
  }
}

String _text(ScanPart part) => (part as ScanParagraph).runs.map((r) => r.text).join();
List<String> _texts(Iterable<ScanPart> parts) => [for (final p in parts) _text(p)];

/// All text of a page, also in its tables and columns.
String _all(Iterable<ScanPart> parts) => [
      for (final part in parts)
        switch (part) {
          ScanParagraph() => _text(part),
          ScanTable() => [for (final c in part.cells) _all(c.parts)].join(' '),
          ScanColumns() => [for (final c in part.columns) _all(c.parts)].join(' '),
        },
    ].join(' ');

/// The picture that has this place of the page, in dots of 150 per inch.
ScanPicture? _pictureAt(ScanLayout layout, int x, int y) {
  final left = x / 150 * 72, top = y / 150 * 72;
  return layout.pictures
      .where((p) => p.box.left <= left && p.box.right >= left && p.box.top <= top && p.box.bottom >= top)
      .firstOrNull;
}

const _first = [
  'All members of the club are asked to come to the meeting that will be held in the',
  'school library on Friday. Please bring your own pen and paper, because we will vote',
  'about the new rules.',
];
const _second = [
  'Those who can not come may send a letter to the secretary before the day of the',
  'meeting. It will be read to everyone who is there.',
];

_Page _notice() => _Page()
  ..center(150, 'Notice of Meeting', font: img.arial48)
  ..paragraph(150, 260, _first)
  ..paragraph(150, 400, _second);

void _expectNotice(ScanLayout layout) {
  expect(_texts(layout.parts), ['Notice of Meeting', _first.join(' '), _second.join(' ')]);
  final [title, first, second] = layout.parts.cast<ScanParagraph>();
  expect(title.side, TextSide.center);
  expect(title.size, greaterThan(first.size * 1.6));
  expect(first.size, second.size);
  expect(first.baselines, hasLength(3));
  // 32 dots at 150 per inch.
  expect(first.baselines[1] - first.baselines[0], closeTo(32 / 150 * 72, 0.6));
  expect(layout.left, closeTo(72, 2));
  expect(layout.pictures, isEmpty);
}

const _cells = [
  ['Subject', 'Room', 'Units'],
  ['Mathematics', 'Library', '3'],
];

/// Some text with a table below it.
_Page _table() {
  final page = _Page()..paragraph(150, 150, _first);
  page.box(150, 300, 1090, 345, img.ColorRgb8(200, 215, 240));
  // The last row has no line between its first two cells.
  for (final y in [300, 345, 390, 435]) {
    page.box(150, y, 1091, y + 1);
  }
  for (final (x, bottom) in [(150, 436), (500, 390), (800, 436), (1090, 436)]) {
    page.box(x, 300, x + 1, bottom);
  }
  for (final (r, row) in _cells.indexed) {
    for (final (c, s) in row.indexed) {
      page.text([170, 520, 820][c], 308 + r * 45, s, bold: r == 0);
    }
  }
  page
    ..text(170, 398, 'Total')
    ..text(820, 398, '9');
  return page;
}

void main() {
  test('lines become paragraphs again, with their size and place', () {
    final layout = _notice().read()!;
    expect((layout.width, layout.height), (595.28, 841.89));
    expect(layout.tint, isNull);
    _expectNotice(layout);
  });

  test('a page that lies on its side gives the same', () {
    final page = _notice();
    final height = page.image.height;
    PageTextLine turn(PageTextLine l) {
      Point<num> at(Point<num> p) => Point(height - p.y, p.x);
      return PageTextLine(
        l.text, at(l.topLeft), at(l.topRight), at(l.bottomLeft), l.words == null ? null : [for (final w in l.words!) turn(w)]);
    }

    final layout = page.read(lines: [for (final l in page.lines) turn(l)], turned: img.copyRotate(page.image, angle: 90))!;
    expect((layout.width, layout.height), (595.28, 841.89));
    _expectNotice(layout);
  });

  test('a photo of curved paper is typed too, and not kept as a picture', () {
    for (final high in [8.0, 25.0, -40.0]) {
      final layout = _notice().readCurved(high)!;
      expect(_texts(layout.parts), ['Notice of Meeting', _first.join(' '), _second.join(' ')], reason: 'curved by $high');
      expect(layout.pictures, isEmpty, reason: 'curved by $high');
    }
  });

  test('text that was read without its words still works', () {
    final page = _notice();
    final layout = page.read(
      lines: [for (final l in page.lines) PageTextLine(l.text, l.topLeft, l.topRight, l.bottomLeft)],
    )!;
    expect(_texts(layout.parts), ['Notice of Meeting', _first.join(' '), _second.join(' ')]);
  });

  test('a page without text gives nothing', () {
    expect(_Page().read(), isNull);
  });

  test('centered lines are one paragraph in the middle', () {
    final page = _Page()
      ..center(150, 'Certificate', font: img.arial48)
      ..center(300, 'for winning first place in the science fair that was held at the')
      ..center(332, 'San Isidro National High School on December 12, 2026.');
    final [title, text] = page.read()!.parts.cast<ScanParagraph>();
    expect((title.side, text.side), (TextSide.center, TextSide.center));
    expect(text.baselines, hasLength(2));
    // Room on one side only would move it.
    expect(text.left, closeTo(text.right, 0.1));
  });

  test('lines to write on stay lines to write on', () {
    final page = _Page()
      ..paragraph(150, 150, _first)
      ..text(150, 300, 'Name:')
      ..box(230, 322, 640, 323)
      ..text(700, 300, 'Date:')
      ..box(770, 322, 1080, 323);
    final form = page.read()!.parts.last as ScanParagraph;
    expect(_text(form).replaceAll(RegExp(r'\t+'), '\t').trim(), 'Name:\tDate:');
    final drawn = [for (final t in form.tabs) if (t.line) t.at];
    expect(drawn, hasLength(2));
    expect(drawn.first, closeTo((640 - 150) / 150 * 72, 2));
  });

  group('What was written by hand', () {
    test('stays a picture, and what is printed is typed', () {
      final page = _Page()..paragraph(150, 150, _first);
      for (final (i, (label, filled)) in [
        ('Name:', 'Maria Clara Reyes'),
        ('Address:', 'Quezon City'),
        ('School:', 'San Roque National'),
      ].indexed) {
        final y = 330 + i * 80;
        page
          ..text(150, y, label)
          ..box(270, y + 24, 1000, y + 25)
          ..hand(300, y - 24, filled);
      }
      final layout = page.read()!, text = _all(layout.parts);
      expect(text, contains(_first.join(' ')));
      for (final label in ['Name:', 'Address:', 'School:']) {
        expect(text, contains(label));
      }
      for (final word in 'Maria Clara Reyes Quezon City San Roque National'.split(' ')) {
        expect(text, isNot(contains(word)));
      }
      for (final y in [330, 410, 490]) {
        final written = _pictureAt(layout, 340, y)!;
        expect(written.front, isFalse);
        // It keeps the color of the pen.
        final picture = img.decodeJpg(written.jpeg)!;
        expect(picture.any((dot) => dot.b > dot.r + 60), isTrue);
      }
    });

    test('is told apart by how sure text recognition is, but not on a bad scan', () {
      ScanLayout read(double Function(int line) sure) {
        final page = _notice();
        return page.read(lines: [
          for (final (i, l) in page.lines.indexed)
            PageTextLine(l.text, l.topLeft, l.topRight, l.bottomLeft, [
              for (final w in l.words!) PageTextLine(w.text, w.topLeft, w.topRight, w.bottomLeft, null, sure(i)),
            ]),
        ])!;
      }

      _expectNotice(read((_) => 0.95));
      _expectNotice(read((_) => 0.45));
      _expectNotice(read((line) => line == 2 ? 0.7 : 0.95));
    });

    test('is one picture when the whole page is written', () {
      final page = _Page();
      for (final (i, s) in ['Dear Maria Clara', 'thank you for the books', 'we read them every day', 'with all our friends'].indexed) {
        page.hand(150, 200 + i * 90, s);
      }
      final layout = page.read()!;
      expect(layout.isPicture, isTrue);
      expect((layout.width, layout.height), (595.28, 841.89));
      expect(_notice().read()!.isPicture, isFalse);
    });

    test('is in front of the color of its cell', () {
      final page = _Page()
        ..paragraph(150, 150, _first)
        ..box(500, 300, 1090, 460, img.ColorRgb8(255, 242, 200));
      for (final y in [300, 380, 460]) {
        page.box(150, y, 1091, y + 1);
      }
      for (final x in [150, 500, 1090]) {
        page.box(x, 300, x + 1, 461);
      }
      page
        ..text(170, 325, 'Name of parent')
        ..text(170, 405, 'Relationship')
        ..hand(530, 312, 'Jose Reyes')
        ..hand(530, 392, 'Father');
      final layout = page.read()!, table = layout.parts.whereType<ScanTable>().single;
      expect([for (final c in table.cells) _all(c.parts)], ['Name of parent', '', 'Relationship', '']);
      expect(table.cells[1].shade! & 255, closeTo(200, 14));
      expect(_pictureAt(layout, 560, 335)!.front, isTrue);
      expect(_pictureAt(layout, 560, 415)!.front, isTrue);
    });

    test('does not include what a computer filled in', () {
      final page = _Page()
        ..paragraph(150, 150, _first)
        ..text(150, 300, 'Name:')
        ..text(300, 300, 'Maria Clara Reyes')
        ..box(230, 326, 800, 327);
      final layout = page.read()!;
      expect(_all(layout.parts), contains('Maria Clara Reyes'));
      expect(layout.pictures, isEmpty);
    });
  });

  test('lines keep their color', () {
    final page = _Page()
      ..center(150, 'San Isidro High School', font: img.arial48)
      ..box(150, 230, 1090, 234, img.ColorRgb8(200, 30, 40))
      ..paragraph(150, 300, [..._first, ..._second]);
    final layout = page.read()!;
    final colors = [
      for (final l in layout.lines) l.color,
      for (final p in layout.parts.whereType<ScanParagraph>()) ...[p.ruleAbove?.color, p.ruleBelow?.color],
    ].nonNulls;
    expect(colors, hasLength(1));
    expect(colors.single >> 16, closeTo(200, 25));
    expect(colors.single & 255, lessThan(90));
  });

  test('a table keeps its cells, colors and lines', () {
    const cells = _cells;
    final layout = _table().read()!, table = layout.parts.whereType<ScanTable>().single;
    expect((table.xs.length, table.ys.length), (4, 4));
    expect(table.xs[1] - table.xs[0], closeTo(350 / 150 * 72, 1));
    ScanCell cell(int row, int column) => table.cells.singleWhere((c) => c.row == row && c.column == column);
    for (final (r, row) in cells.indexed) {
      for (final (c, s) in row.indexed) {
        expect(_texts(cell(r, c).parts), [s]);
      }
    }
    expect(_texts(cell(2, 0).parts), ['Total']);
    expect(cell(2, 0).columns, 2);
    expect(cell(1, 0).shade, isNull);
    expect(cell(0, 1).shade! >> 16, closeTo(200, 12));
    expect((cell(0, 1).parts.single as ScanParagraph).runs.every((r) => r.bold), isTrue);
    expect((cell(1, 0).parts.single as ScanParagraph).runs.any((r) => r.bold), isFalse);
    expect(cell(1, 1).left, greaterThan(0));
    // The colored row belongs to the table, and is no picture.
    expect(layout.pictures, isEmpty);
  });

  test('a table on curved paper keeps its cells', () {
    final layout = _table().readCurved(25)!, table = layout.parts.whereType<ScanTable>().single;
    expect((table.xs.length, table.ys.length), (4, 4));
    expect([for (final c in table.cells) ..._texts(c.parts)], unorderedEquals([..._cells.first, ..._cells.last, 'Total', '9']));
    expect(layout.pictures, isEmpty);
  });

  test('two columns are read one after the other', () {
    const left = [
      'The river rose after ten', 'days of rain, and people', 'moved to the school on',
      'the hill. They stayed for', 'a week, until the water', 'was gone and the road', 'was clean again.',
    ];
    const right = [
      'Many brought food and', 'blankets for them. The', 'town now builds a wall',
      'along the river, which', 'should be ready before', 'the next rains come in', 'the month of June.',
    ];
    final page = _Page()
      ..center(150, 'After the Rain', font: img.arial48)
      ..paragraph(150, 280, left)
      ..paragraph(680, 280, right);
    final layout = page.read()!, columns = layout.parts.whereType<ScanColumns>().single;
    expect([for (final c in columns.columns) _texts(c.parts).join(' ')], [left.join(' '), right.join(' ')]);
    expect(columns.columns.last.left + layout.shift, closeTo(680 / 150 * 72, 2));
  });

  group('A letterhead', () {
    late ScanLayout layout;
    setUpAll(() {
      final page = _Page()..box(0, 0, 1239, 190, img.ColorRgb8(20, 70, 130));
      img.fillCircle(page.image, x: 150, y: 95, radius: 55, color: img.ColorRgb8(250, 200, 30));
      // A watermark behind the text.
      final pale = img.ColorRgb8(222, 230, 246);
      page
        ..box(400, 380, 470, 900, pale)
        ..box(700, 380, 770, 900, pale)
        ..box(400, 600, 770, 670, pale)
        ..text(260, 70, 'San Roque Health Center', font: img.arial48, color: img.ColorRgb8(255, 255, 255))
        ..paragraph(150, 300, [..._first, ..._second]);
      layout = page.read()!;
    });

    test('keeps the text on its colored bar', () {
      final title = layout.parts.first as ScanParagraph;
      expect(_text(title), 'San Roque Health Center');
      expect(title.runs.single.color, 0xFFFFFF);
      final bar = layout.pictures.firstWhere((p) => !p.faint);
      expect(bar.box.right - bar.box.left, closeTo(595, 3));
      expect(bar.box.bottom, closeTo(191 / 150 * 72, 2));
      // The letters are text now, so they are gone from the picture.
      final picture = img.decodeJpg(bar.jpeg)!, scale = picture.width / 1240;
      for (var x = 262; x < 700; x += 3) {
        final dot = picture.getPixel((x * scale).round(), (95 * scale).round());
        expect(dot.r, lessThan(90), reason: 'at $x');
      }
      // The logo is still in it.
      expect(picture.getPixel((150 * scale).round(), (95 * scale).round()).r, greaterThan(200));
    });

    test('keeps its watermark, also between the letters over it', () {
      final mark = layout.pictures.singleWhere((p) => p.faint);
      expect(mark.box.left, closeTo(400 / 150 * 72, 4));
      expect(mark.box.right, closeTo(771 / 150 * 72, 4));
      expect(mark.box.bottom, closeTo(901 / 150 * 72, 4));
      final picture = img.decodeJpg(mark.jpeg)!;
      for (final dot in picture) {
        expect(dot.r, greaterThan(190));
      }
      expect(_texts(layout.parts.skip(1)).join(' '), [..._first, ..._second].join(' '));
    });
  });

  test('colored paper is told apart from a shadow', () {
    final yellow = _Page(img.ColorRgb8(250, 235, 180))..paragraph(150, 150, _first);
    final tint = yellow.read()!.tint!;
    expect(tint & 255, lessThan(200));
    expect(tint >> 16, greaterThan(245));

    final dark = _notice();
    for (final dot in dark.image) {
      final light = 1 - 0.35 * (dot.x + dot.y) / 2992;
      dot.setRgb(dot.r * light, dot.g * light, dot.b * light);
    }
    final layout = dark.read()!;
    expect(layout.tint, isNull);
    _expectNotice(layout);
  });
}
