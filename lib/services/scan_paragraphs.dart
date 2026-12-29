import 'dart:math';

import 'font_widths.dart';
import 'scan_layout.dart';
import 'scan_words.dart';

final _bullet = RegExp(r'^[•▪■●○◦➢✓*–—-]$');
final _number = RegExp(r'^\(?\d{1,3}[.)]$');
final _letter = RegExp(r'^\(?([a-zA-Z]|[ivxIVX]{2,4})[.)]$');

/// Makes paragraphs of rows that stand between [left] and [right]. In a
/// [cell] of a table, less room is enough to tell that text is centered.
List<ScanParagraph> findParagraphs(
  List<ScanRow> all,
  double left,
  double right,
  DocumentFont font, {
  bool cell = false,
}) {
  final rows = _closeGaps(all, right);
  if (rows.isEmpty) return [];

  double? hangOf(ScanRow row) {
    final words = row.pieces.first.words;
    if (row.pieces.any((p) => p.isLine) || row.pieces.length > 2) return null;
    final own = row.pieces.length == 2;
    if (own ? words.length != 1 : words.length < 2) return null;
    final sign = words.first.text, next = own ? row.pieces[1].words.first : words[1];
    if (!_bullet.hasMatch(sign) && !_number.hasMatch(sign) && !_letter.hasMatch(sign)) return null;
    final gap = next.box.left - words.first.box.right;
    // A wide gap is the start of a list. Further away it is another column.
    return gap > row.size * 0.42 && gap < row.size * 5 ? next.box.left : null;
  }

  bool startsItem(ScanRow row) {
    final sign = row.pieces.first.words.firstOrNull?.text ?? '';
    return hangOf(row) != null || _bullet.hasMatch(sign) || _number.hasMatch(sign);
  }

  bool flows(ScanRow row) => row.isText || hangOf(row) != null;

  final pitch = middleOf([
    for (var i = 1; i < rows.length; i++)
      if (rows[i].baseline - rows[i - 1].baseline case final d
          when d < rows[i].size * 2.7 && (rows[i].size / rows[i - 1].size - 1).abs() < 0.08)
        d / rows[i].size,
  ], 1.6);
  final atRight = rows.where((r) => (r.right - right).abs() < r.size * 0.3).length;

  // Where lines had to end. The widest one tells more than the edge, which can be
  // a guess, unless all of them are short.
  final widest = rows.where((r) => r.isText).fold(0.0, (most, r) => max(most, r.right));
  final end = widest > left + (right - left) * 0.8 ? widest : right;

  bool continues(List<ScanRow> group, ScanRow next) {
    final last = group.last, size = last.size;
    if (!flows(group.first) || !flows(next) || startsItem(next)) return false;
    if ((next.size / size - 1).abs() > 0.08) return false;
    final down = next.baseline - last.baseline;
    if (group.length > 1) {
      if ((down - (last.baseline - group[group.length - 2].baseline)).abs() > size * 0.25) return false;
    } else if (down > size * max(pitch * 1.2, 1.25)) {
      return false;
    }
    // The first word of the next line would have fitted on this one.
    final word = next.words.first;
    if (last.right + size * 0.25 + word.width < end - size * 0.5) return false;
    final bold = last.words.every((w) => w.bold), nextBold = next.words.every((w) => w.bold);
    if (bold != nextBold && (bold ? next.words.first : last.words.last).bold != nextBold) return false;
    if (bold != nextBold && group.length == 1 && bold) return false;

    if (hangOf(group.first) case final hang?) return (next.left - hang).abs() < size * 0.7;
    if (group.length > 1) {
      if ((next.left - group[1].left).abs() < size * 0.6) return true;
    } else if (next.left < last.left + size * 0.5 && next.left > last.left - size * 8) {
      return true;
    }
    final middle = (left + right) / 2;
    return (last.pieces.first.center - middle).abs() < size * 0.5 && (next.pieces.first.center - middle).abs() < size * 0.5;
  }

  final groups = <List<ScanRow>>[];
  for (final row in rows) {
    if (groups.isNotEmpty && continues(groups.last, row)) {
      groups.last.add(row);
    } else {
      groups.add([row]);
    }
  }

  final result = <ScanParagraph>[];
  for (final group in groups) {
    final first = group.first, hang = hangOf(first);
    if (!flows(first)) {
      result.add(_withTabs(first, rows, left, right, font));
      continue;
    }
    final size = first.size, width = right - left;
    final body = hang ?? (group.length > 1 ? middleOf([for (final r in group.skip(1)) r.left]) : first.left);
    var side = TextSide.left;
    if (group.length > 1) {
      final full = group.take(group.length - 1).every((r) => (r.right - right).abs() < size * 0.3);
      final lefts = [for (final r in group) r.left], centers = [for (final r in group) r.pieces.first.center];
      final rights = [for (final r in group) r.right];
      bool vary(List<double> places) => places.reduce(max) - places.reduce(min) > size * 0.7;
      if (hang == null && vary(lefts) && vary(rights) && centers.reduce(max) - centers.reduce(min) < size * 0.6) {
        side = TextSide.center;
      } else if (full && (group.length > 2 || atRight > 2)) {
        side = TextSide.both;
      }
    } else if (hang == null) {
      final before = first.left - left, after = right - first.right;
      final near = cell ? max(2.5, size * 0.3) : max(size * 0.7, width * 0.015);
      if (before > (cell ? max(2.0, size * 0.3) : min(size * 1.3, width * 0.05)) && (before - after).abs() < near) {
        side = TextSide.center;
      } else if (after < size * 0.5 && before > (cell ? size * 0.8 : width * 0.3)) {
        side = TextSide.right;
      } else if (cell && before < size * 0.4 && after < size * 0.4) {
        side = TextSide.left;
      }
    }
    result.add(_flowing(group, side, body, hang != null, left, right, font));
  }
  return result;
}

/// Justified text can have wide gaps that are only spaces.
List<ScanRow> _closeGaps(List<ScanRow> rows, double right) => [
      for (final (i, row) in rows.indexed)
        if (row.pieces.length > 1 &&
            row.pieces.every((p) => !p.isLine) &&
            (row.right - right).abs() < row.size * 0.35 &&
            [if (i > 0) rows[i - 1], if (i < rows.length - 1) rows[i + 1]].any((r) =>
                r.isText &&
                (r.baseline - row.baseline).abs() < row.size * 2.2 &&
                (r.right - r.left > (row.right - row.left) * 0.8 || i > 0 && r == rows[i - 1])) &&
            _even(row))
          ScanRow(row.baseline, row.size, [ScanPiece([...row.words])])
        else
          row,
    ];

bool _even(ScanRow row) {
  final words = [...row.words];
  final gaps = [for (var i = 1; i < words.length; i++) words[i].box.left - words[i - 1].box.right];
  return gaps.length > 1 && gaps.reduce(min) > gaps.reduce(max) * 0.55;
}

double _natural(List<ScanWord> words, DocumentFont font) {
  var sum = 0.0;
  for (final (i, w) in words.indexed) {
    sum += font.widthOf(i == 0 ? w.text : ' ${w.text}', bold: w.bold) * w.size;
  }
  return sum;
}

int _letters(List<ScanWord> words) => words.fold(words.length - 1, (n, w) => n + w.text.length);

/// How much wider the letters are than those of the font, for each of them.
double _spacing(Iterable<List<ScanWord>> lines, DocumentFont font, {required bool stretched}) {
  var more = 0.0, letters = 0, size = 0.0;
  for (final line in lines) {
    size = max(size, line.first.size);
    if (stretched) {
      for (final w in line) {
        more += w.width + (font.room - font.widthOf(w.text, bold: w.bold)) * w.size;
        letters += w.text.length;
      }
    } else {
      more += line.last.box.right - line.first.box.left + font.room * line.first.size - _natural(line, font);
      letters += _letters(line);
    }
  }
  // Too little to tell.
  if (letters < 3) return 0;
  return _twentieth((more / letters).clamp(-size * 0.05, size * 0.08));
}

/// How much of a space Word can take away in justified text. Measured in Word.
const _squeeze = 0.25;

/// Word keeps distances between letters in twentieths of a point.
double _twentieth(double value) => (value * 20).round() / 20;

List<TextRun> _runs(List<ScanWord> words, double spacing) {
  final runs = <TextRun>[];
  TextRun look(ScanWord w, String text) => TextRun(
        text,
        size: w.size,
        bold: w.bold,
        italic: w.italic,
        underline: w.underline,
        color: w.color,
        spacing: spacing,
      );
  for (final (i, w) in words.indexed) {
    // The space before a word looks like the word before it, but is only
    // underlined between two underlined words.
    if (i > 0) {
      final before = words[i - 1], lined = before.underline && w.underline;
      final space = TextRun(
        ' ',
        size: before.size,
        bold: before.bold,
        italic: before.italic,
        underline: lined,
        color: before.color,
        spacing: spacing,
      );
      _add(runs, space);
    }
    _add(runs, look(w, w.text));
  }
  return runs;
}

void _add(List<TextRun> runs, TextRun run) {
  if (runs.isNotEmpty && runs.last.sameLook(run)) {
    final last = runs.removeLast();
    runs.add(last.withText(last.text + run.text));
    return;
  }
  runs.add(run);
}

/// Text that goes on over one or more lines.
ScanParagraph _flowing(
  List<ScanRow> rows,
  TextSide side,
  double body,
  bool hangs,
  double left,
  double right,
  DocumentFont font,
) {
  final lines = [for (final r in rows) [...r.words]];
  final size = rows.map((r) => r.size).reduce(max);
  final start = rows.first.left - body;
  final sign = hangs ? lines.first.removeAt(0) : null;

  final loose = side == TextSide.both ? [for (final l in lines.take(lines.length - 1)) l] : lines;
  var usual = _spacing(loose, font, stretched: side == TextSide.both);
  final spacing = List.filled(lines.length, usual);
  var after = 0.0;

  // The lines should end at the same words as on paper.
  double wide(int i) => _natural(lines[i], font) + spacing[i] * _letters(lines[i]);
  double indent(int i) => i == 0 && !hangs && side != TextSide.center ? start : 0;
  final centered = side == TextSide.center || side == TextSide.right;
  final room = centered ? right - left : right - body;
  if (lines.length > 1) {
    // Word makes the spaces of justified text smaller if one more word fits then.
    double squeezed(int i) =>
        side == TextSide.both ? lines[i].length * font.widthOf(' ') * lines[i].first.size * _squeeze : 0;
    double next(int i) =>
        font.widthOf(' ${lines[i + 1].first.text}', bold: lines[i + 1].first.bold) * lines[i + 1].first.size +
        usual * lines[i + 1].first.text.length -
        squeezed(i);
    var least = 0.0, most = double.infinity;
    void measure() {
      (least, most) = (0, double.infinity);
      for (var i = 0; i < lines.length; i++) {
        least = max(least, wide(i) + indent(i) + 0.4);
        if (i < lines.length - 1) most = min(most, wide(i) + indent(i) + next(i) - 0.4);
      }
    }

    // As the font is, if the lines end at the right words then.
    final (seen, room0) = (usual, room);
    usual = 0;
    spacing.fillRange(0, lines.length, 0);
    measure();
    if (seen.abs() > size * 0.012 || least > room0 || most < room0) {
      usual = seen;
      spacing.fillRange(0, lines.length, seen);
      measure();
    }
    var width = room;
    if (least <= most) {
      width = room.clamp(least, most);
    } else {
      for (var i = 0; i < lines.length; i++) {
        final over = wide(i) + indent(i) + 0.6 - room;
        final under = i == lines.length - 1 ? 0.0 : room + 0.6 - wide(i) - indent(i) - next(i);
        final change = over > 0 ? -over : under > 0 ? under : 0.0;
        final each = (change / _letters(lines[i])).clamp(-size * 0.05, size * 0.05);
        spacing[i] = ((usual + each) * 20).floor() / 20 + (change > 0 ? 0.05 : 0);
      }
    }
    after = room - width;
  } else {
    // One line stays one line.
    after = min(0, room - wide(0) - indent(0) - 1);
  }

  final runs = <TextRun>[];
  if (sign != null) {
    for (final run in _runs([sign], 0)) {
      _add(runs, run);
    }
    _add(runs, TextRun('\t', size: sign.size));
  }
  for (final (i, line) in lines.indexed) {
    if (i > 0) _add(runs, _runs([lines[i - 1].last], spacing[i - 1]).first.withText(' '));
    for (final run in _runs(line, spacing[i])) {
      _add(runs, run);
    }
  }

  final result = ScanParagraph(
    runs: runs,
    side: side,
    left: switch (side) { TextSide.center => after / 2, TextSide.right => after, _ => body - left },
    first: centered ? 0 : start,
    right: switch (side) { TextSide.center => after / 2, TextSide.right => 0, _ => after },
    tabs: const [],
    size: size,
    baselines: [for (final r in rows) r.baseline],
  );
  if (rows.length > 1) {
    result.lines = (rows.last.baseline - rows.first.baseline) / (rows.length - 1) / font.height / size;
  }
  return result;
}

/// Text with wide gaps in it, such as names next to each other or a list of
/// prices. What stands right above or below shows how each piece is lined up.
ScanParagraph _withTabs(ScanRow row, List<ScanRow> rows, double left, double right, DocumentFont font) {
  final at = rows.indexOf(row);
  final others = [
    for (final (i, r) in rows.indexed)
      if (i != at && (i - at).abs() < 5 && (r.baseline - row.baseline).abs() < row.size * 12) ...r.pieces,
  ];
  TextSide sideOf(ScanPiece piece) {
    int same(double Function(ScanPiece p) place) =>
        others.where((o) => (place(o) - place(piece)).abs() < max(1.6, row.size * 0.17)).length;
    final l = same((p) => p.left), r = same((p) => p.right), c = same((p) => p.center);
    if (c > l && c >= r) return TextSide.center;
    if (r > l) return TextSide.right;
    if (l == 0 && (piece.right - right).abs() < row.size * 0.3) return TextSide.right;
    return TextSide.left;
  }

  final runs = <TextRun>[], tabs = <TabStop>[];
  final plain = TextRun('\t', size: row.size);
  var indent = 0.0, end = left;
  void stop(double place, TextSide side, {bool line = false}) {
    tabs.add((at: place - left, side: side, line: line));
    _add(runs, plain);
  }

  for (final (i, piece) in row.pieces.indexed) {
    if (piece.isLine) {
      if (i == 0) {
        indent = piece.left - left;
      } else if (piece.left - end > row.size * 0.7) {
        stop(piece.left, TextSide.left);
      }
      stop(piece.right, TextSide.left, line: true);
    } else {
      final side = sideOf(piece);
      final place = switch (side) {
        TextSide.center => piece.center,
        TextSide.right => piece.right,
        _ => piece.left,
      };
      if (i == 0 && side == TextSide.left) {
        indent = piece.left - left;
      } else if (i > 0 && row.pieces[i - 1].isLine && piece.left - end < row.size * 0.7) {
        _add(runs, TextRun(' ', size: row.size));
      } else {
        stop(place, side);
      }
      final spacing = _spacing([piece.words], font, stretched: false);
      for (final run in _runs(piece.words, spacing)) {
        _add(runs, run);
      }
    }
    end = piece.right;
  }
  return ScanParagraph(
    runs: runs,
    side: TextSide.left,
    left: indent,
    first: 0,
    right: min(0, right - row.right - 2),
    tabs: tabs,
    size: row.size,
    baselines: [row.baseline],
  );
}

/// Sets the room above every part, so that each ends up where it was. Returns
/// where the last one ends.
double placeParts(List<ScanPart> parts, double top, DocumentFont font) {
  var at = top;
  for (final part in parts) {
    switch (part) {
      case ScanParagraph():
        final height = font.height * part.size;
        final above = part.ruleAbove == null ? 0.0 : part.ruleAbove!.away + part.ruleAbove!.thickness;
        // Word takes room away above a line, and adds it below.
        double room() => part.baselines.first - at - above - font.above * part.size + max(0, 1 - part.lines) * height;
        if (room() < 0 && part.baselines.length == 1) part.lines = max(0.7, 1 + room() / height);
        part.before = max(0, room());
        at += part.before + above + part.baselines.length * part.lines * height;
        if (part.ruleBelow case final rule?) {
          final away = (rule.away - (at - part.baselines.last)).clamp(0.0, 30.0);
          part.ruleBelow = (away: away, thickness: rule.thickness, color: rule.color);
          at += away + rule.thickness;
        }
      case ScanTable():
        part.before = max(0, part.top - at);
        at += part.before + part.bottom - part.top;
      case ScanColumns():
        part.before = 0;
        at = [for (final c in part.columns) placeParts(c.parts, at, font)].reduce(max);
    }
  }
  return at;
}
