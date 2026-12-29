import 'dart:math';

import 'font_widths.dart';
import 'handwriting.dart';
import 'image_ops.dart';
import 'page_bend.dart';
import 'page_ink.dart';
import 'page_text.dart';
import 'scan_layout.dart';
import 'scan_paragraphs.dart';
import 'scan_words.dart';

/// Works out how a scanned page was made, so that it can be made again: its
/// paragraphs, tables, columns and pictures. It only measures, on the phone
/// itself. What was written by hand stays a picture. [lines] is the recognized text, with places on a picture of [width]
/// by [height], and [pixels] the same picture in any size. [paper] is the size
/// it should get; without one it follows from the shape of the page. Returns
/// null if there is no text.
ScanLayout? readScan(
  Pixels pixels,
  List<PageTextLine> lines, {
  required int width,
  required int height,
  (double, double)? paper,
}) {
  final (turn, tilt) = _direction(lines);
  final sideways = turn == 90 || turn == 270;
  final shape = sideways ? width / height : height / width;
  var (across, down) = paper ?? _paperFor(shape);
  if (paper != null && (across > down) != (shape < 1)) (across, down) = (down, across);
  PageInk look([PageBend? bend, PageBend? lean]) =>
      PageInk(pixels, width: min(across, down / shape), rotation: turn, tilt: tilt, bend: bend, lean: lean);
  var ink = look(), words = placeWords(lines, ink, width, height);
  // First roughly, by where the words were recognized, and then by their letters.
  // Drawn lines were straight too.
  for (final ground in [_middles, _grounds]) {
    final bend = PageBend.find([...ground(words, ink), ...ink.curves(across: true)], before: ink.bend);
    final lean = PageBend.find(ink.curves(across: false), before: ink.lean);
    if (bend == null && lean == null) continue;
    ink = look(bend ?? ink.bend, lean ?? ink.lean);
    words = placeWords(lines, ink, width, height);
  }
  final reader = _Reader(ink, words);
  if (reader.lines.isEmpty) return null;
  return reader.read(across, down);
}

/// The middles of the words on each line.
List<List<Point<double>>> _middles(List<List<ScanWord>> lines, PageInk ink) => [
      for (final line in lines)
        [for (final w in line) Point((w.box.left + w.box.right) / 2, (w.box.top + w.box.bottom) / 2)],
    ];

/// The places the words on each line stand on.
List<List<Point<double>>> _grounds(List<List<ScanWord>> lines, PageInk ink) => [
      for (final line in lines)
        [
          for (final w in line)
            if (lettersOf(w.text) > 1)
              if (ink.baseline([w.box]) case final y?) Point((w.box.left + w.box.right) / 2, y),
        ],
    ];

/// How far to turn the picture so that its text is upright, in degrees, and how
/// far it is from straight after that, in radians.
(int, double) _direction(List<PageTextLine> lines) {
  final turns = <int, double>{}, angles = <int, List<(double, double)>>{};
  for (final line in lines) {
    final way = line.topRight - line.topLeft, length = way.magnitude;
    if (length < line.topLeft.distanceTo(line.bottomLeft) * 1.5) continue;
    final angle = atan2(way.y, way.x), quarter = (angle / (pi / 2)).round();
    final turn = (360 - 90 * quarter) % 360;
    turns[turn] = (turns[turn] ?? 0) + length;
    (angles[turn] ??= []).add((angle - quarter * pi / 2, length));
  }
  if (turns.isEmpty) return (0, 0);
  final turn = turns.keys.reduce((a, b) => turns[b]! > turns[a]! ? b : a);
  final sorted = angles[turn]!..sort((a, b) => a.$1.compareTo(b.$1));
  var left = turns[turn]! / 2;
  for (final (angle, length) in sorted) {
    if ((left -= length) <= 0) return (turn, angle);
  }
  return (turn, 0);
}

/// Short bond, A4, long bond and legal, in points.
const _papers = [(612.0, 792.0), (595.28, 841.89), (612.0, 936.0), (612.0, 1008.0)];

(double, double) _paperFor(double shape) {
  final long = shape < 1 ? 1 / shape : shape;
  final (short, tall) = _papers.reduce((a, b) => (b.$2 / b.$1 - long).abs() < (a.$2 / a.$1 - long).abs() ? b : a);
  if ((tall / short / long - 1).abs() < 0.035) return shape < 1 ? (tall, short) : (short, tall);
  // Another shape, such as a receipt or half a page. Word stops at 22 inches.
  final wide = min(long > 2.3 ? 227.0 : 595.28, 1500 / shape);
  return (wide, wide * shape);
}

class _Reader {
  _Reader(this.ink, this.lines);

  final PageInk ink;
  final List<List<ScanWord>> lines;
  late DocumentFont font;
  late double body;

  final List<ScanTable> tables = [];
  final List<ScanWord> outside = [];
  final List<Rule> blanks = [];
  final List<Rule> _wide = [];
  final List<Rule> _between = [];

  /// Lines close below names, where no line of text fits.
  final List<Rule> _drawn = [];

  /// The colors of lines that are not black.
  final Map<Rule, int> _colors = {};

  /// Where something was written by hand, for words that stand together.
  final List<Box> _written = [];

  /// Lines of a decorated border, which stay a picture.
  final Set<Rule> _border = {};
  double? _frame;

  ScanLayout read(double paperWidth, double paperHeight) {
    final marks = _inLetters();
    final across = ink.whole([for (final r in ink.across) if (!marks.contains(r)) r], across: true);
    final down = ink.whole([for (final r in ink.down) if (!marks.contains(r)) r], across: false);
    final used = _findTables(across, down);
    ink.erase(used.where(across.contains), across: true);
    ink.erase(used.where(down.contains), across: false);
    final free = [for (final r in across) if (!used.contains(r) && !_border.contains(r) && !_inPicture(r)) r];
    _colors.addAll({for (final r in free) r: ?_colorOf([r], const [])});
    ink.erase(free, across: true);

    measureWords(lines, ink);
    if (_takeWritten(free)) return ScanLayout.picture(paperWidth, paperHeight);
    // Strokes of handwriting can look like a line.
    for (final box in _written) {
      free.removeWhere((r) {
        final own = r.at > box.top &&
            r.at < box.bottom &&
            r.start > box.left &&
            r.end < box.right &&
            r.length < (box.right - box.left) * 0.8;
        if (own) ink.mend(r, r.start - 1, r.end + 1, all: true);
        return own;
      });
    }
    // Handwriting crosses the line it is on. Printed text doesn't.
    for (final r in free) {
      final on = [
        for (final line in lines)
          for (final w in line)
            if (w.box.bottom > r.at - 4 && w.box.top < r.at + 4 && w.box.right > r.start && w.box.left < r.end) w.box,
      ]..sort((a, b) => a.left.compareTo(b.left));
      var from = r.start;
      for (final box in on) {
        if (box.left - 2 > from) ink.mend(r, from, box.left - 2);
        from = max(from, box.right + 2);
      }
      if (r.end > from) ink.mend(r, from, r.end);
    }
    font = findFont(lines);
    body = findLooks(lines, ink, font);
    // Cells of a table show their color themselves.
    for (final cell in tables.expand((t) => t.cells)) {
      cell.shade = ink.shadeOf(cell.box);
      if (cell.shade == null) continue;
      final b = cell.box;
      ink.clear(b);
      ink.fade((left: b.left + 2.5, top: b.top + 2.5, right: b.right - 2.5, bottom: b.bottom - 2.5));
    }
    final pictures = _findPictures();
    final words = [for (final line in lines) ...line];
    _underline(words, free);

    // Every word belongs to a cell of a table, or to the page.
    final inside = <ScanCell, List<ScanWord>>{};
    for (final word in words) {
      final x = (word.box.left + word.box.right) / 2, y = word.baseline - word.size * 0.3;
      final cell = tables.expand((t) => t.cells).where((c) => _holds(c.box, x, y)).firstOrNull;
      cell == null ? outside.add(word) : (inside[cell] ??= []).add(word);
    }
    for (final table in tables) {
      for (final cell in table.cells) {
        _fillCell(table, cell, inside[cell] ?? const []);
      }
    }

    final edges = _edges(ink.width);
    final parts = _partsOf(edges.$1, edges.$2);
    final top = parts.isEmpty ? 36.0 : _startOf(parts.first);
    placeParts(parts, top, font);
    // A picture smaller than its paper is in the middle of it.
    final x = (paperWidth - ink.width) / 2, y = max(0.0, (paperHeight - ink.height) / 2);
    return ScanLayout(
      width: paperWidth,
      height: paperHeight,
      font: font,
      left: edges.$1 + x,
      right: edges.$2 + x,
      top: top + y,
      shift: x,
      parts: parts,
      frame: _frame,
      lines: [
        for (final r in _drawn)
          (
            box: (left: r.start + x, top: r.at - r.thickness / 2 + y, right: r.end + x, bottom: r.at + r.thickness / 2 + y),
            color: _colors[r],
          ),
      ],
      tint: ink.tint,
      pictures: [
        for (final p in pictures)
          if (!_between.any((r) => r.at > p.box.left && r.at < p.box.right && p.box.right - p.box.left < 6))
          (
            box: (left: p.box.left + x, top: p.box.top + y, right: p.box.right + x, bottom: p.box.bottom + y),
            jpeg: p.jpeg,
            faint: p.faint,
            front: p.front,
          ),
      ],
    );
  }

  double _startOf(ScanPart part) => switch (part) {
        ScanParagraph() => max(
            0,
            part.baselines.first -
                font.above * part.size -
                (part.ruleAbove == null ? 0 : part.ruleAbove!.away + part.ruleAbove!.thickness),
          ),
        ScanTable() => part.top,
        ScanColumns() => part.columns.map((c) => c.parts.isEmpty ? part.top : _startOf(c.parts.first)).reduce(min),
      };

  static bool _holds(Box box, double x, double y) => x > box.left && x < box.right && y > box.top && y < box.bottom;

  /// Straight strokes of large letters are not lines.
  Set<Rule> _inLetters() => {
        for (final word in [for (final line in lines) ...line])
          if (word.box case final b) ...{
            for (final r in ink.across)
              if (r.start > b.left - 3 &&
                  r.end < b.right + 3 &&
                  r.at > b.top - 1 &&
                  r.at < b.bottom - (b.bottom - b.top) * 0.16)
                r,
            for (final r in ink.down)
              // Also when letters below each other touch.
              if (r.at > b.left - 1 &&
                  r.at < b.right + 1 &&
                  min(r.end, b.bottom) > max(r.start, b.top) &&
                  r.length < (b.bottom - b.top) * 2.6)
                r,
          },
      };

  /// Whether a line is a stroke of a signature or a logo: there is more ink
  /// right beside it.
  bool _inPicture(Rule rule) {
    // The top of something round goes on down at both ends.
    bool bends(double left, double right) => [(rule.at - 7, rule.at - 2.5), (rule.at + 2.5, rule.at + 7)].any((side) {
          final box = (left: left, top: side.$1, right: right, bottom: side.$2);
          return !lines.any((l) => l.any((w) => overlap(w.box, box) > 0)) && ink.inkIn(box) != null;
        });
    if (rule.length < 200 && bends(rule.start - 9, rule.start + 1) && bends(rule.end - 1, rule.end + 9)) return true;
    var beside = 0.0;
    for (var x = rule.start; x < rule.end; x += 6) {
      final end = min(x + 6, rule.end);
      for (final (top, bottom) in [(rule.at - 9, rule.at - 2.5), (rule.at + 2.5, rule.at + 9)]) {
        final box = (left: x, top: top, right: end, bottom: bottom);
        if (lines.any((l) => l.any((w) => overlap(w.box, box) > 0))) continue;
        if (ink.inkIn(box) != null) beside += end - x;
      }
    }
    return beside > rule.length * 0.5;
  }

  /// Takes the words away that were written by hand, and keeps where they are.
  /// Returns whether that is about the whole page.
  bool _takeWritten(List<Rule> free) {
    final hand = findHandwriting(lines, ink, free);
    if (hand.isEmpty) return false;
    var written = 0, printed = 0;
    for (final line in lines) {
      var together = false;
      for (final word in line) {
        if (!hand.contains(word)) {
          printed += lettersOf(word.text);
          together = false;
          continue;
        }
        written += lettersOf(word.text);
        final b = word.box, room = (b.bottom - b.top) * 0.2;
        final around = (left: b.left - room, top: b.top - room, right: b.right + room, bottom: b.bottom + room);
        final last = together ? _written.last : null;
        if (last != null && b.left - last.right < room * 12) {
          _written.last = (
            left: min(last.left, around.left),
            top: min(last.top, around.top),
            right: max(last.right, around.right),
            bottom: max(last.bottom, around.bottom),
          );
        } else {
          _written.add(around);
        }
        together = true;
      }
      line.removeWhere(hand.contains);
    }
    lines.removeWhere((l) => l.isEmpty);
    return printed == 0 || written > 40 && printed * 15 < written;
  }

  // ------------------------------------------------------------------ Tables

  static List<double> _cluster(Iterable<double> values, [double near = 4]) {
    final sorted = [...values]..sort();
    final groups = <List<double>>[];
    for (final v in sorted) {
      groups.isNotEmpty && v - groups.last.last < near ? groups.last.add(v) : groups.add([v]);
    }
    return [for (final g in groups) g.reduce((a, b) => a + b) / g.length];
  }

  /// Lines that touch each other are a table. Returns the ones that were used.
  Set<Rule> _findTables(List<Rule> across, List<Rule> down) {
    const near = 3.5;
    final left = {...across}, used = <Rule>{};
    while (left.isNotEmpty) {
      final flat = {left.first}, upright = <Rule>{};
      left.remove(flat.first);
      for (var grew = true; grew;) {
        grew = false;
        for (final d in down) {
          if (upright.contains(d)) continue;
          if (flat.any((a) => _touch(a, d, near))) grew = upright.add(d);
        }
        for (final a in [...left]) {
          if (upright.any((d) => _touch(a, d, near))) {
            flat.add(a);
            left.remove(a);
            grew = true;
          }
        }
      }
      if (flat.length < 2 || upright.isEmpty) continue;
      final xs = _cluster([
        for (final d in upright) d.at,
        flat.map((a) => a.start).reduce(min),
        flat.map((a) => a.end).reduce(max),
      ]);
      final ys = _cluster([
        for (final a in flat) a.at,
        upright.map((d) => d.start).reduce(min),
        upright.map((d) => d.end).reduce(max),
      ]);
      // Smaller ones are strokes of a signature or of large letters.
      if (xs.length < 2 || ys.length < 2 || xs.last - xs.first < 60 || ys.last - ys.first < 14) continue;
      if (_strokes(flat, upright)) continue;
      final alone = xs.length == 2 && ys.length == 2;
      if (alone && xs.last - xs.first > ink.width * 0.8 && ys.last - ys.first > ink.height * 0.8) {
        // A decorated border is a picture. Word can draw a plain one.
        final black = [...flat, ...upright].every((r) => !_colored(r, flat.contains(r)));
        if (black && flat.length < 3 && upright.length < 3) {
          _frame = middleOf([for (final a in flat) a.thickness]);
          used
            ..addAll(flat)
            ..addAll(upright);
        } else {
          _border.addAll(flat);
        }
        continue;
      }
      used
        ..addAll(flat)
        ..addAll(upright);
      _addTable(xs, ys, flat, upright);
    }
    tables.sort((a, b) => a.top.compareTo(b.top));
    return used;
  }

  (double, double, double)? _inkOf(Rule r, bool flat) {
    final thick = r.thickness / 2 + 0.4;
    return ink.colorIn(
      flat
          ? (left: r.start, top: r.at - thick, right: r.end, bottom: r.at + thick)
          : (left: r.at - thick, top: r.start, right: r.at + thick, bottom: r.end),
    );
  }

  static double _strength((double, double, double) color) =>
      max(color.$1, max(color.$2, color.$3)) - min(color.$1, min(color.$2, color.$3));

  /// Whether these lines are only what is straight in a few words.
  bool _strokes(Set<Rule> flat, Set<Rule> upright) {
    final high = middleOf([for (final line in lines) for (final w in line) w.box.bottom - w.box.top], 12);
    return upright.every((r) => r.length < high * 1.6) && flat.every((r) => r.length < high * 8);
  }

  bool _colored(Rule r, bool flat) => switch (_inkOf(r, flat)) { final color? => _strength(color) > 0.18, _ => false };

  /// The color most of these lines have, or null if that is black. A thin black
  /// line is gray in a scan, but never this light.
  int? _colorOf(Iterable<Rule> flat, Iterable<Rule> upright) {
    final colors = [for (final r in flat) ?_inkOf(r, true), for (final r in upright) ?_inkOf(r, false)];
    if (colors.isEmpty) return null;
    final color = (
      middleOf([for (final c in colors) c.$1]),
      middleOf([for (final c in colors) c.$2]),
      middleOf([for (final c in colors) c.$3]),
    );
    return _strength(color) > 0.18 || min(color.$1, min(color.$2, color.$3)) > 0.5 ? ink.onPaper(color) : null;
  }

  static bool _touch(Rule across, Rule down, double near) =>
      down.at > across.start - near &&
      down.at < across.end + near &&
      across.at > down.start - near &&
      across.at < down.end + near;

  void _addTable(List<double> xs, List<double> ys, Set<Rule> flat, Set<Rule> upright) {
    final rows = ys.length - 1, columns = xs.length - 1;
    // How thick the line is between two crossings, or 0 without one.
    double wall(Iterable<Rule> rules, double at, double from, double to) {
      var covered = 0.0, thick = 0.0;
      for (final r in rules) {
        if ((r.at - at).abs() > 4) continue;
        final part = min(r.end, to) - max(r.start, from);
        if (part <= 0) continue;
        covered += part;
        thick = max(thick, r.thickness);
      }
      return covered > (to - from) * 0.8 ? thick : 0;
    }

    double beside(int r, int x) => wall(upright, xs[x], ys[r], ys[r + 1]);
    double above(int y, int c) => wall(flat, ys[y], xs[c], xs[c + 1]);

    // Cells without a line between them are one, as long as it is a rectangle.
    final spans = [for (var r = 0; r < rows; r++) for (var c = 0; c < columns; c++) (r, c, r, c)];
    int find(int r, int c) => spans.indexWhere((s) => r >= s.$1 && r <= s.$3 && c >= s.$2 && c <= s.$4);
    void join(int a, int b) {
      if (a == b) return;
      final p = spans[a], q = spans[b];
      var box = (min(p.$1, q.$1), min(p.$2, q.$2), max(p.$3, q.$3), max(p.$4, q.$4));
      for (var grew = true; grew;) {
        grew = false;
        for (final s in [...spans]) {
          if (s.$1 > box.$3 || s.$3 < box.$1 || s.$2 > box.$4 || s.$4 < box.$2) continue;
          spans.remove(s);
          final next = (min(box.$1, s.$1), min(box.$2, s.$2), max(box.$3, s.$3), max(box.$4, s.$4));
          if (next != box) grew = true;
          box = next;
        }
      }
      spans.add(box);
    }

    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < columns; c++) {
        if (c < columns - 1 && beside(r, c + 1) == 0) join(find(r, c), find(r, c + 1));
        if (r < rows - 1 && above(r + 1, c) == 0) join(find(r, c), find(r + 1, c));
      }
    }
    spans.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    final cells = [
      for (final (r, c, r2, c2) in spans)
        ScanCell(r, c, r2 - r + 1, c2 - c + 1, (left: xs[c], top: ys[r], right: xs[c2 + 1], bottom: ys[r2 + 1]))
          ..left = beside(r, c)
          ..right = beside(r, c2 + 1)
          ..up = above(r, c)
          ..down = above(r2 + 1, c),
    ];
    // Text starts at the same distance from the line in most cells.
    final rooms = <double>[];
    for (final cell in cells) {
      for (final word in [for (final line in lines) ...line]) {
        final b = word.box;
        if (_holds(cell.box, (b.left + b.right) / 2, (b.top + b.bottom) / 2)) {
          rooms.add(min(b.left - cell.box.left, cell.box.right - b.right) - 0.5);
        }
      }
    }
    rooms.sort();
    final margin = rooms.isEmpty ? 5.4 : rooms[rooms.length ~/ 20].clamp(1.0, 5.4);
    tables.add(ScanTable(xs, ys, cells, margin)..color = _colorOf(flat, upright));
  }

  void _fillCell(ScanTable table, ScanCell cell, List<ScanWord> words) {
    final box = cell.box;
    final rows = findRows(words, [for (final b in blanks) if (_holds(box, (b.start + b.end) / 2, b.at)) b], body);
    blanks.removeWhere((b) => _holds(box, (b.start + b.end) / 2, b.at));
    final parts = findParagraphs(rows, box.left + table.margin, box.right - table.margin, font, cell: true);
    cell.parts = parts;
    if (parts.isEmpty) return;
    final line = table.cells.map((c) => c.up).reduce(max);
    final first = parts.first, last = parts.last;
    final above = first.baselines.first - font.above * first.size - box.top;
    final below = box.bottom - last.baselines.last - (font.height - font.above) * last.size;
    cell.middle = above > 1.5 && (above - below).abs() < max(3, body * 0.4);
    final end = placeParts(parts, cell.middle ? box.top + above : box.top + line, font);
    // Small mistakes must not make the row higher than it was.
    final over = end - box.bottom + (cell.middle ? 0 : line) + 0.2;
    if (over > 0) first.before = max(0, first.before - over);
  }

  // ---------------------------------------------------------------- Pictures

  /// Finds what is not text or a line, and takes the words away that are part of
  /// it, such as the letters around a seal.
  List<ScanPicture> _findPictures() {
    Box around(ScanWord w) => (
          left: w.box.left - w.size * 0.12,
          top: min(w.box.top, w.baseline - w.size * 0.8) - w.size * 0.08,
          right: w.box.right + w.size * 0.12,
          bottom: max(w.box.bottom, w.baseline + w.size * 0.24) + w.size * 0.05,
        );
    for (final line in lines) {
      // Large text that is hardly visible is a watermark.
      line.removeWhere((w) =>
          w.size > body * 1.6 &&
          (ink.inkIn(w.box) == null ||
              // Or other text is printed over it.
              lines
                      .expand((l) => l)
                      .where((o) => o.size < w.size * 0.6 && _holds(w.box, (o.box.left + o.box.right) / 2, o.baseline - 2))
                      .length >
                  1));
      for (final word in line) {
        ink.take(around(word));
      }
    }
    lines.removeWhere((l) => l.isEmpty);
    final size = ink.width * ink.height;
    final colored = [for (final t in tables) for (final c in t.cells) if (c.shade != null) c];
    final large = <InkPart>[], front = <(InkPart, ScanCell)>[];
    var parts = <InkPart>[];
    for (final part in ink.leftovers()) {
      final b = part.box, w = b.right - b.left, h = b.bottom - b.top;
      // The dark edge of a scan.
      final edge = b.left < 2 || b.top < 2 || b.right > ink.width - 2 || b.bottom > ink.height - 2;
      if (edge && min(w, h) < 14) {
        ink.drop(part, paper: false);
        continue;
      }
      final written = _written.any((w) => overlap(w, b) > 0);
      final cell = colored.where((c) => _holds(c.box, (b.left + b.right) / 2, (b.top + b.bottom) / 2)).firstOrNull;
      if (cell != null) {
        // The edges of printed letters and of the cell are left there too.
        final clear = max(w, h) > 12 && part.ink > 12 && !lines.any((l) => l.any((o) => overlap(around(o), b) > 0));
        written || clear ? front.add((part, cell)) : ink.drop(part, paper: false);
        continue;
      }
      // Also the dots and commas of handwriting.
      if (written && areaOf(b) < size * 0.3) {
        parts.add(part);
        continue;
      }
      if (_bulletOf(part) case final bullet?) {
        lines.firstWhere((l) => l.first.baseline == bullet.baseline && l.first.box.left > b.right).insert(0, bullet);
        continue;
      }
      if (max(w, h) < 7 || part.ink < 8) {
        ink.drop(part, paper: true);
        continue;
      }
      // A border around the page has other things in it.
      (areaOf(b) > size * 0.3 && part.fill < 0.3 ? large : parts).add(part);
    }
    // Words written next to each other are one picture, so that they move
    // together.
    for (final box in _written) {
      final own = [for (final p in parts) if (overlap(p.box, box) > 0) p];
      if (own.length < 2) continue;
      parts = [for (final p in parts) if (!own.contains(p)) p, own.reduce((a, b) => a + b)];
    }
    // Pieces that cover each other are one picture. Word gets slow with too many.
    for (var near = 3.0; near < 100; near *= 2) {
      parts = _joined(parts, near);
      if (parts.length <= 60) break;
    }
    for (final part in parts) {
      // Text in the middle of a dark picture is part of it, but not on a plain
      // ground, such as the bar of a letterhead.
      if (part.fill < 0.25 || _written.any((w) => overlap(w, part.box) > 0)) continue;
      for (final line in lines) {
        line.removeWhere((w) {
          if (w.lifted || overlap(w.box, part.box) <= areaOf(w.box) * 0.6) return false;
          ink.give(around(w), part);
          return true;
        });
      }
    }
    lines.removeWhere((l) => l.isEmpty);

    // Colored boxes on their own, and the letters of a watermark together.
    final boxes = <InkPart>[], marks = <InkPart>[], bits = <InkPart>[];
    for (final part in ink.faint()) {
      final b = part.box, w = b.right - b.left, h = b.bottom - b.top;
      if (part.ink < 60 || min(w, h) < 6) {
        if (part.ink > 5) bits.add(part);
      } else {
        (part.fill > 0.85 && w > 30 ? boxes : marks).add(part);
      }
    }
    final groups = [
      for (final part in _joined(marks, 30))
        if (areaOf(part.box) > size * 0.006)
          // Text over a letter leaves only bits of it.
          bits.where((b) => _near(b.box, part.box, 24)).fold(part, (sum, b) => sum + b),
    ];
    ScanPicture picture(InkPart part, {bool faint = false}) =>
        (box: part.box, jpeg: ink.cut(part), faint: faint, front: false);
    // What comes first is behind the rest.
    return [
      for (final part in groups) picture(part, faint: true),
      for (final part in [...large, ...boxes]) picture(part),
      for (final part in parts..sort((a, b) => areaOf(b.box).compareTo(areaOf(a.box)))) picture(part),
      for (final cell in {for (final (_, cell) in front) cell})
        if ([for (final (part, c) in front) if (c == cell) part].reduce((a, b) => a + b) case final part)
          (box: part.box, jpeg: ink.cut(part, ground: ink.groundIn(cell.box)), faint: false, front: true),
    ];
  }

  static bool _near(Box a, Box b, double by) =>
      overlap((left: a.left - by, top: a.top - by, right: a.right + by, bottom: a.bottom + by), b) > 0;

  static List<InkPart> _joined(List<InkPart> parts, double near) {
    var all = parts;
    for (var joined = true; joined;) {
      joined = false;
      search:
      for (final (i, a) in all.indexed) {
        for (final other in all.skip(i + 1)) {
          if (!_near(a.box, other.box, near)) continue;
          all = [for (final p in all) if (p != a && p != other) p, a + other];
          joined = true;
          break search;
        }
      }
    }
    return all;
  }

  /// A dot in front of a line of text, which text recognition often misses.
  ScanWord? _bulletOf(InkPart spot) {
    final b = spot.box, w = b.right - b.left, h = b.bottom - b.top;
    if (w > 9 || h > 9 || (w - h).abs() > 3.5 || spot.ink < 3) return null;
    final y = (b.top + b.bottom) / 2;
    for (final line in lines) {
      final first = line.first, away = first.box.left - b.right, up = first.baseline - y;
      if (away < 2 || away > first.size * 3.5 || up < 0 || up > first.size * 0.7) continue;
      if (lines.any((l) => l != line && l.any((o) => (o.baseline - first.baseline).abs() < 3 && o.box.right > b.left - first.size && o.box.right < b.left + 2))) {
        continue;
      }
      return ScanWord('•', b)
        ..baseline = first.baseline
        ..size = first.size;
    }
    return null;
  }

  // ------------------------------------------------------------------- Lines

  /// Sorts drawn lines into underlined words, lines to write on, and lines
  /// between parts of the page.
  void _underline(List<ScanWord> words, List<Rule> free) {
    for (final rule in free) {
      // The feet of letters, not a line.
      if (words.any((w) =>
          rule.at > w.box.top &&
          rule.at < w.baseline + w.size * 0.05 &&
          min(rule.end, w.box.right) - max(rule.start, w.box.left) > rule.length * 0.5)) {
        continue;
      }
      final on = [
        for (final w in words)
          if (rule.at > w.baseline &&
              rule.at < w.baseline + w.size * 0.26 &&
              min(rule.end, w.box.right) - max(rule.start, w.box.left) > w.width * 0.6)
            w,
      ]..sort((a, b) => a.box.left.compareTo(b.box.left));
      final wide = rule.length > (ink.width - 100) * 0.6;
      if (on.isEmpty) {
        // Beside text it is a place to write, also when it is long.
        final row = [
          for (final w in words)
            if (rule.at > w.baseline - w.size * 0.3 && rule.at < w.baseline + w.size * 0.45) w,
        ];
        bool under(ScanWord w) => w.box.left < rule.end - 6 && w.box.right > rule.start + 6;
        if (!wide && words.any((w) => rule.at > w.baseline && rule.at < w.baseline + w.size * 0.8 && under(w))) {
          _drawn.add(rule);
          continue;
        }
        (wide && (row.isEmpty || row.any(under)) ? _wide : blanks).add(rule);
        continue;
      }
      final from = on.first.box.left, to = on.map((w) => w.box.right).reduce(max);
      if (wide && rule.length > (to - from) * 1.25) {
        _wide.add(rule);
        continue;
      }
      for (final w in on) {
        w.underline = true;
      }
      if (from - rule.start > 14) blanks.add(Rule(rule.start, from - 2, rule.at, rule.thickness));
      if (rule.end - to > 14) blanks.add(Rule(to + 2, rule.end, rule.at, rule.thickness));
    }
  }

  // ------------------------------------------------------------------- Parts

  /// Where the text of the page starts and ends from side to side.
  (double, double) _edges(double width) {
    final lefts = <double>[], rights = <double>[];
    for (final row in findRows(outside, blanks, body)) {
      lefts.add(row.left);
      rights.add(row.right);
    }
    for (final t in tables) {
      lefts.add(t.xs.first + t.margin);
      rights.add(t.xs.last - t.margin);
    }
    if (lefts.isEmpty) return (width * 0.1, width * 0.9);
    // The edge most lines start at, unless something is further out.
    double most(List<double> places, double Function(double, double) outer) {
      final out = places.reduce(outer);
      final near = [for (final p in places) if ((p - out).abs() < 4) p];
      return near.length > 1 ? middleOf(near) : out;
    }

    final left = most(lefts, min), right = most(rights, max);
    // Text that isn't justified doesn't show the edge, but paper mostly has the
    // same room on both sides.
    final clear = rights.where((r) => (r - right).abs() < body * 0.3).length > 2;
    return (left, clear ? right : max(right, width - left));
  }

  List<ScanPart> _partsOf(double left, double right) {
    final split = _columns(outside, left, right);
    if (split == null) return _stack(outside, left, right, tables, _wide);
    final (top, bottom, sides) = split;
    bool upper(double y) => y < top;
    bool lower(double y) => y > bottom;
    final parts = [
      ..._stack(
        [for (final w in outside) if (upper(w.baseline)) w],
        left,
        right,
        [for (final t in tables) if (upper((t.top + t.bottom) / 2)) t],
        [for (final r in _wide) if (upper(r.at)) r],
      ),
    ];
    final under = _stack(
      [for (final w in outside) if (lower(w.baseline)) w],
      left,
      right,
      [for (final t in tables) if (lower((t.top + t.bottom) / 2)) t],
      [for (final r in _wide) if (lower(r.at)) r],
    );
    bool within(double y) => !upper(y) && !lower(y);
    parts.add(ScanColumns(
      [
        for (final (l, r) in sides)
          (
            left: l,
            right: r,
            parts: _stack(
              [
                for (final w in outside)
                  if (within(w.baseline) && _nearest(sides, (w.box.left + w.box.right) / 2) == (l, r)) w,
              ],
              l,
              r,
              [
                for (final t in tables)
                  if (within((t.top + t.bottom) / 2) && _nearest(sides, (t.xs.first + t.xs.last) / 2) == (l, r)) t,
              ],
              [
                for (final rule in _wide)
                  if (within(rule.at) && _nearest(sides, (rule.start + rule.end) / 2) == (l, r)) rule,
              ],
            ),
          ),
      ],
      top: top,
      bottom: bottom,
      line: _between.isNotEmpty,
    ));
    return parts..addAll(under);
  }

  static (double, double) _nearest(List<(double, double)> sides, double x) =>
      sides.reduce((a, b) => (x - (b.$1 + b.$2) / 2).abs() < (x - (a.$1 + a.$2) / 2).abs() ? b : a);

  /// Text, tables and lines below each other.
  List<ScanPart> _stack(
    List<ScanWord> words,
    double left,
    double right,
    List<ScanTable> tables,
    List<Rule> wide,
  ) {
    final mine = [for (final b in blanks) if (b.start > left - 8 && b.end < right + 8 && _among(b, words, tables)) b];
    blanks.removeWhere(mine.contains);
    final rows = findRows(words, mine, body);
    final cuts = [for (final t in tables) t.top, for (final r in wide) r.at]..sort();
    final parts = <ScanPart>[for (final t in tables) t..indent = t.xs.first - left];
    var at = 0;
    for (final cut in [...cuts, double.infinity]) {
      final group = <ScanRow>[];
      while (at < rows.length && rows[at].baseline < cut + 1.5) {
        group.add(rows[at++]);
      }
      parts.addAll(findParagraphs(group, left, right, font));
    }
    parts.sort((a, b) => a.top.compareTo(b.top));
    for (final rule in [...wide]..sort((a, b) => a.at.compareTo(b.at))) {
      final texts = parts.whereType<ScanParagraph>();
      final above = texts.where((p) => p.baselines.last < rule.at + 1).lastOrNull;
      final below = texts.where((p) => p.baselines.first > rule.at).firstOrNull;
      if (above != null && above.ruleBelow == null && rule.at - above.baselines.last < 32) {
        above.ruleBelow = (away: rule.at - above.baselines.last, thickness: rule.thickness, color: _colors[rule]);
      } else if (below != null && below.baselines.first - rule.at < 40) {
        final away = below.baselines.first - font.above * below.size - rule.at;
        below.ruleAbove = (away: away.clamp(0, 30), thickness: rule.thickness, color: _colors[rule]);
      } else {
        parts
          ..addAll(findParagraphs([ScanRow(rule.at - 1.5, body, [ScanPiece.line(rule.start, rule.end)])], left, right, font))
          ..sort((a, b) => a.top.compareTo(b.top));
      }
    }
    return parts;
  }

  bool _among(Rule rule, List<ScanWord> words, List<ScanTable> tables) {
    final ys = [for (final w in words) w.baseline, for (final t in tables) (t.top + t.bottom) / 2];
    return ys.isNotEmpty && rule.at > ys.reduce(min) - 60 && rule.at < ys.reduce(max) + 90;
  }

  /// Finds text in columns: where it starts and ends, and the sides of each
  /// column. Only real text counts, not a list with words on both sides.
  (double, double, List<(double, double)>)? _columns(List<ScanWord> words, double left, double right) {
    final rows = findRows(words, const [], body);
    final pieces = [for (final row in rows) for (final p in row.pieces) (row.baseline, p.left, p.right)];
    (int, double, double, double)? best;
    for (var x = left + (right - left) * 0.25; x < left + (right - left) * 0.75; x += 2) {
      var from = 0;
      for (var i = 0; i <= pieces.length; i++) {
        final cut = i == pieces.length || pieces[i].$2 < x - 3 && pieces[i].$3 > x + 3;
        if (!cut) continue;
        final part = pieces.sublist(from, i);
        // The same row can stand on both sides of what crosses it.
        final a = [for (final p in part) if (p.$3 <= x + 3) p], b = [for (final p in part) if (p.$3 > x + 3) p];
        from = i + 1;
        if (min(a.length, b.length) < 5 || min(a.length, b.length) <= (best?.$1 ?? 0)) continue;
        bool full(List<(double, double, double)> side) {
          final wide = side.map((p) => p.$3).reduce(max) - side.map((p) => p.$2).reduce(min);
          return middleOf([for (final p in side) p.$3 - p.$2]) > wide * 0.7 && wide > body * 9;
        }

        if (full(a) && full(b)) best = (min(a.length, b.length), x, part.first.$1 - 1, part.last.$1 + 1);
      }
    }
    if (best == null) return null;
    final (_, x, top, bottom) = best;
    final inside = [for (final p in pieces) if (p.$1 >= top && p.$1 <= bottom) p];
    (double, double) edges(Iterable<(double, double, double)> side) =>
        (middleOf(_outer([for (final p in side) p.$2], min)), middleOf(_outer([for (final p in side) p.$3], max)));
    final sides = [edges(inside.where((p) => p.$3 <= x + 3)), edges(inside.where((p) => p.$3 > x + 3))];
    _between.addAll(ink.down.where((r) => r.at > sides[0].$2 && r.at < sides[1].$1 && r.length > (bottom - top) * 0.6));
    ink.erase(_between, across: false);
    // Three columns: one of the two is split again.
    for (final (i, (l, r)) in sides.indexed) {
      final own = [for (final w in words) if (w.baseline >= top && w.baseline <= bottom && _nearest(sides, (w.box.left + w.box.right) / 2) == (l, r)) w];
      if (r - l < (right - left) * 0.5) continue;
      final again = _columns(own, l, r);
      if (again != null && again.$2 - again.$1 > (bottom - top) * 0.85) {
        return (top, bottom, [...sides.take(i), ...again.$3, ...sides.skip(i + 1)]);
      }
    }
    return (top, bottom, sides);
  }

  static List<double> _outer(List<double> places, double Function(double, double) outer) {
    final out = places.reduce(outer);
    return [for (final p in places) if ((p - out).abs() < 3) p];
  }
}
