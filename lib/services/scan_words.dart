import 'dart:math';

import 'font_widths.dart';
import 'page_ink.dart';
import 'page_text.dart';

/// A word on a page, with what its letters look like. Places are in points.
class ScanWord {
  ScanWord(this.text, this.box, [this.sure = 0]);

  final String text;

  /// How sure text recognition is of it, up to 1, or 0 if it doesn't tell.
  final double sure;

  /// Right around its letters, once they were measured.
  Box box;
  double baseline = 0, size = 0;
  bool bold = false, italic = false, underline = false;

  /// Whether it is on a colored ground, so that its own color says a lot.
  bool lifted = false;
  int? color;

  double get width => box.right - box.left;
}

/// Words that stand next to each other, or a line to write on.
class ScanPiece {
  ScanPiece(this.words) : _left = 0, _right = 0;
  ScanPiece.line(this._left, this._right) : words = const [];

  final List<ScanWord> words;
  final double _left, _right;

  bool get isLine => words.isEmpty;
  double get left => isLine ? _left : words.first.box.left;
  double get right => isLine ? _right : words.map((w) => w.box.right).reduce(max);
  double get center => (left + right) / 2;
}

/// Everything that stands on the same line, from left to right. Pieces are
/// separated by more room than there is between words.
class ScanRow {
  ScanRow(this.baseline, this.size, this.pieces);

  final double baseline;

  /// Of its largest letters. For a line to write on, the usual size of the page.
  final double size;
  final List<ScanPiece> pieces;

  double get left => pieces.first.left;
  double get right => pieces.last.right;
  Iterable<ScanWord> get words => pieces.expand((p) => p.words);
  bool get isText => pieces.length == 1 && !pieces.first.isLine;
}

/// Boxes around lines of text as they were recognized, on the straight page.
List<List<ScanWord>> placeWords(List<PageTextLine> lines, PageInk ink, int width, int height) {
  Box boxOf(PageTextLine l) {
    final last = l.topRight + (l.bottomLeft - l.topLeft);
    final corners = [for (final c in [l.topLeft, l.topRight, l.bottomLeft, last]) ink.place(c.x / width, c.y / height)];
    return (
      left: corners.map((c) => c.x).reduce(min),
      top: corners.map((c) => c.y).reduce(min),
      right: corners.map((c) => c.x).reduce(max),
      bottom: corners.map((c) => c.y).reduce(max),
    );
  }

  final result = <List<ScanWord>>[];
  for (final line in lines) {
    final a = ink.place(line.topLeft.x / width, line.topLeft.y / height);
    final b = ink.place(line.topRight.x / width, line.topRight.y / height);
    // Text in another direction, as in a stamp, stays a picture.
    if (b.x - a.x <= 0 || (b.y - a.y).abs() > max(3, (b.x - a.x) * 0.12)) continue;
    final words = <ScanWord>[];
    if (line.words case final known? when known.isNotEmpty) {
      for (final word in known) {
        if (word.text.trim().isNotEmpty) words.add(ScanWord(word.text.trim(), boxOf(word), word.sure ?? 0));
      }
    } else {
      // Only the line is known: the words are where letters of usual widths are.
      final box = boxOf(line), whole = max(0.1, DocumentFont.arial.widthOf(line.text.trim()));
      final scale = (box.right - box.left) / whole;
      var at = 0.0;
      for (final text in line.text.trim().split(RegExp(r'\s+'))) {
        final wide = DocumentFont.arial.widthOf(text);
        if (text.isNotEmpty) {
          words.add(ScanWord(
            text,
            (left: box.left + at * scale, top: box.top, right: box.left + (at + wide) * scale, bottom: box.bottom),
          ));
        }
        at += wide + 0.278;
      }
    }
    if (words.isNotEmpty) result.add(words);
  }
  return result;
}

/// Fits the boxes to the letters, and finds the line they stand on. Words
/// without ink are left out.
void measureWords(List<List<ScanWord>> lines, PageInk ink) {
  for (final line in lines) {
    for (final word in line) {
      final b = word.box, h = b.bottom - b.top;
      word.lifted = ink.lift(b);
      final tight = ink.inkIn((left: b.left - h * 0.1, top: b.top - h * 0.1, right: b.right + h * 0.1, bottom: b.bottom + h * 0.1));
      // Not much smaller, or it is a speck beside faint letters.
      if (tight != null && tight.right - tight.left > (b.right - b.left) * 0.5) word.box = tight;
    }
    final base = ink.baseline([for (final w in line) if (w.text.contains(RegExp(r'[\p{L}\p{N}]', unicode: true))) w.box]);
    // Most of a single 1 ends above the line, but its lowest part is on it.
    final short = _onLine.hasMatch([for (final w in line) w.text].join()) ? line.map((w) => w.box.bottom).reduce(max) - 0.15 : null;
    for (final word in line) {
      word.baseline = short ?? base ?? word.box.bottom;
    }
  }
}

/// One or two letters without a tail.
final _onLine = RegExp(r'^[A-IK-PR-Za-fhik-or-xz0-9]{1,2}$');

double sizeOf(Iterable<ScanWord> words, DocumentFont font) {
  var wide = 0.0, units = 0.0;
  for (final w in words) {
    wide += w.width;
    units += font.widthOf(w.text, bold: w.bold) - font.room;
  }
  return units <= 0 ? 0 : wide / units;
}

/// The font whose letters have the widths that were measured. With the right
/// one, every word of a line gives the same letter size.
DocumentFont findFont(List<List<ScanWord>> lines) {
  final miss = {for (final font in DocumentFont.values) font: 0.0};
  for (final line in lines) {
    final words = [for (final w in line) if (w.text.length > 2) w];
    if (words.length < 2) continue;
    for (final font in DocumentFont.values) {
      var least = double.infinity;
      for (final bold in const [false, true]) {
        final sizes = [for (final w in words) w.width / (font.widthOf(w.text, bold: bold) - font.room)];
        final sorted = [...sizes]..sort();
        final middle = sorted[sorted.length ~/ 2];
        var sum = 0.0;
        for (final (i, w) in words.indexed) {
          // One wrong word must not decide it.
          sum += min((sizes[i] / middle - 1).abs(), 0.15) * w.text.length;
        }
        least = min(least, sum);
      }
      miss[font] = miss[font]! + least;
    }
  }
  return DocumentFont.values.reduce((a, b) => miss[b]! < miss[a]! ? b : a);
}

double middleOf(Iterable<double> values, [double none = 0]) {
  final sorted = [...values]..sort();
  return sorted.isEmpty ? none : sorted[sorted.length ~/ 2];
}

/// Finds the size, boldness, slant and color of all words. Returns the size most
/// of the text has.
double findLooks(List<List<ScanWord>> lines, PageInk ink, DocumentFont font) {
  final strokes = <ScanWord, double>{};
  for (final line in lines) {
    final size = sizeOf(line, font);
    for (final word in line) {
      strokes[word] = size == 0 ? 0 : ink.strokeIn(word.box) / size / (word.lifted ? _depth(ink.colorIn(word.box)) : 1);
    }
  }
  final usual = middleOf([
    for (final MapEntry(key: w, value: s) in strokes.entries)
      for (var i = 0; i < w.text.length; i++) s,
  ]);
  // Most of a page is not bold, unless its letters are as wide as bold ones.
  final known = _usualStroke[font]!;
  final plain = usual < known * 1.35 ? min(usual, known * 1.08) : _allBold(lines, font) ? known : usual;
  final thin = [
    for (final line in lines)
      if (line.length > 3 && middleOf([for (final w in line) strokes[w]! / plain]) < 1.1) sizeOf(line, font),
  ];
  for (final line in lines) {
    _findBold(line, [for (final w in line) strokes[w]! / plain], font, middleOf(thin));
    final letters = [for (final w in line) if (w.text.length > 1) w];
    final chars = letters.fold(0, (n, w) => n + w.text.length);
    if (chars >= 4) {
      if (ink.leans([for (final w in letters) w.box])) {
        for (final w in line) {
          w.italic = true;
        }
      } else if (line.length > 3) {
        for (final w in letters) {
          w.italic = w.text.length > 5 && ink.leans([w.box], sure: true);
        }
      }
    }
  }
  _findColors([for (final line in lines) ...line], ink);
  // A heading of one word looks like the others in its color.
  for (final line in lines) {
    final color = line.first.color;
    // White letters on a dark ground have that color because of the ground.
    if (color == null || line.any((w) => w.bold || w.lifted) || strokes[line.first]! / plain < 1) continue;
    final same = [for (final l in lines) if (l != line) for (final w in l) if (w.color == color) w];
    if (same.where((w) => w.bold).length > same.length * 0.6) {
      for (final w in line) {
        w.bold = true;
      }
    }
  }

  // The same size where it is about the same.
  final sizes = {
    for (final line in lines)
      // A sign or a letter says too little.
      if (line.fold(0, (n, w) => n + lettersOf(w.text)) > 2) line: sizeOf(line, font),
  };
  final body = middleOf([
    for (final MapEntry(key: line, value: size) in sizes.entries)
      for (final w in line)
        for (var i = 0; i < w.text.length; i++) size,
  ], 11);
  double half(double size) => (size * 2).round() / 2;
  final groups = <double>[half(body)];
  final long = [...sizes.keys]..sort((a, b) => _width(b).compareTo(_width(a)));
  for (final line in long) {
    final size = sizes[line]!;
    var near = groups.where((g) => (size / g - 1).abs() < 0.075);
    if (near.isEmpty) {
      groups.add(max(4, half(size)));
      near = [groups.last];
    }
    final best = near.reduce((a, b) => (size - b).abs() < (size - a).abs() ? b : a);
    for (final w in line) {
      w.size = best;
    }
  }
  // Those get the size of what is beside them, if they are not much higher.
  for (final line in lines) {
    if (sizes.containsKey(line)) continue;
    final beside = sizes.keys.where((l) => (l.first.baseline - line.first.baseline).abs() < 2).firstOrNull;
    final usual = beside?.first.size ?? groups.first;
    final high = line.any((w) => lettersOf(w.text) > 0)
        ? (line.first.baseline - line.map((w) => w.box.top).reduce(min)) / font.capHeight
        : usual;
    for (final w in line) {
      w.size = high > usual * 1.4 ? half(high) : usual;
    }
  }
  return groups.first;
}

/// How dark letters of a color are next to black ones. On a colored ground they
/// are measured by their light, so brown ones look thinner than they are.
double _depth((double, double, double)? color) {
  if (color == null) return 1;
  final (r, g, b) = color;
  final light = r * 0.3 + g * 0.59 + b * 0.11;
  return light < 0.5 && max(r, max(g, b)) - min(r, min(g, b)) > 0.18 ? 1 - light : 1;
}

final _signs = RegExp(r'[^\p{L}\p{N}]', unicode: true);

int lettersOf(String text) => text.replaceAll(_signs, '').length;

/// Whether the words are as wide as bold ones. Only asked if they look it.
bool _allBold(List<List<ScanWord>> lines, DocumentFont font) {
  double miss(bool bold) {
    var sum = 0.0;
    for (final line in lines) {
      final sizes = [for (final w in line) if (w.text.length > 2) w.width / (font.widthOf(w.text, bold: bold) - font.room)];
      if (sizes.length < 2) continue;
      final middle = middleOf(sizes);
      for (final s in sizes) {
        sum += min((s / middle - 1).abs(), 0.15);
      }
    }
    return sum;
  }

  return miss(true) < miss(false) * 0.8;
}

/// Tells which words of a line are bold. [thick] is how wide their strokes are,
/// where 1 is usual, and [body] the size of text that is not bold.
void _findBold(List<ScanWord> line, List<double> strokes, DocumentFont font, double body) {
  // In a shadow all letters look a little thicker.
  final dark = line.length < 5 ? 1.0 : middleOf(strokes);
  final thick = [for (final s in strokes) dark > 1.04 && dark < 1.2 ? s / dark : s];
  // Clear ones first. With those, the letter size is known, and how wide the
  // others would be with and without bold letters.
  final sure = [
    for (final (i, word) in line.indexed)
      if (lettersOf(word.text) > 2) thick[i] > (lettersOf(word.text) > 3 ? 1.38 : 1.5) ? true : thick[i] < 1.08 ? false : null else null,
  ];
  for (final (i, word) in line.indexed) {
    word.bold = sure[i] ?? false;
  }
  final size = sizeOf([for (final (i, w) in line.indexed) if (sure[i] != null) w], font);
  final scores = [
    for (final (i, word) in line.indexed)
      if (sure[i] case final bold?)
        bold ? 1.5 : -1.5
      else if (lettersOf(word.text) == 0)
        0.0
      else
        _boldness(word, thick[i], size, font) * (lettersOf(word.text) < 4 ? 0.5 : 1),
  ];
  // A heading or a name has one look.
  if (!sure.contains(false)) {
    var sum = 0.0, letters = 0;
    for (final (i, word) in line.indexed) {
      sum += thick[i] * lettersOf(word.text);
      letters += lettersOf(word.text);
    }
    // Letters that are not bold are as wide as those on the rest of the page.
    final large = body > 0 ? sizeOf(line, font) / body : 1;
    // A scan makes the strokes of small letters thicker, and those of large ones
    // hardly.
    final limit = letters < 2 ? 1.4 : letters < 3 ? 1.3 : large > 1.5 ? 1.16 : large < 0.9 || (large - 1).abs() < 0.025 ? 1.26 : 1.235;
    for (final word in line) {
      word.bold = letters > 0 && sum / letters > limit;
    }
    return;
  }
  for (final (i, word) in line.indexed) {
    if (sure[i] != null) continue;
    final beside = (i > 0 ? scores[i - 1] : 0) + (i < line.length - 1 ? scores[i + 1] : 0);
    word.bold = scores[i] + beside * (lettersOf(word.text) < 4 ? 0.8 : 0.35) > 0;
  }
}

/// From -3 for thin to 3 for bold, by the strokes and the width of a word.
double _boldness(ScanWord word, double thick, double size, DocumentFont font) {
  final stroke = ((thick - 1.2) / 0.11).clamp(-1.5, 1.5);
  final thin = (font.widthOf(word.text) - font.room) * size;
  final wide = (font.widthOf(word.text, bold: true) - font.room) * size;
  if (wide - thin <= thin * 0.02) return stroke;
  final like = (word.width - (thin + wide) / 2) / (wide - thin) * 2;
  return stroke + like.clamp(-1.5, 1.5) * min(1, (wide / thin - 1) / 0.06);
}

double _width(List<ScanWord> line) => line.fold(0, (sum, w) => sum + w.width);

/// How wide the strokes of letters that are not bold are, in parts of the size.
const _usualStroke = {
  DocumentFont.times: 0.113,
  DocumentFont.arial: 0.138,
  DocumentFont.calibri: 0.123,
  DocumentFont.courier: 0.09,
};

/// Finds the words that are not black, or on a dark ground not white either.
void _findColors(List<ScanWord> words, PageInk ink) {
  final colors = {for (final w in words) w: ?ink.colorIn(w.box)};
  double light((double, double, double) c) => max(c.$1, max(c.$2, c.$3));
  double strong((double, double, double) c) => light(c) - min(c.$1, min(c.$2, c.$3));
  // Thin letters and old ink are gray in a scan, but were black on paper.
  final black = middleOf([for (final c in colors.values) if (strong(c) < 0.18) light(c)], 0.2);
  for (final MapEntry(key: word, value: color) in colors.entries) {
    if (light(color) - strong(color) > (word.lifted ? 0.72 : 0.86)) {
      word.color = 0xFFFFFF;
    } else if (strong(color) > 0.18 || light(color) > max(0.3, black + 0.14) && lettersOf(word.text) > 2) {
      // Blurred edges make thin letters look lighter than they are.
      double part(double v) => max(0, v - 0.04);
      word.color = ink.onPaper((part(color.$1), part(color.$2), part(color.$3)));
    }
  }
  _sameColors(words);
}

/// Gives letters that were printed in one color exactly the same one.
void _sameColors(List<ScanWord> words) {
  final groups = <List<ScanWord>>[];
  int part(int color, int c) => color >> (16 - 8 * c) & 255;
  for (final word in words) {
    final color = word.color;
    if (color == null) continue;
    final group = groups.where((g) {
      final other = g.first.color!;
      return [for (var c = 0; c < 3; c++) (part(color, c) - part(other, c)).abs()].reduce(max) < 48;
    }).firstOrNull;
    group == null ? groups.add([word]) : group.add(word);
  }
  for (final group in groups) {
    final color = [
      for (var c = 0; c < 3; c++) middleOf([for (final w in group) part(w.color!, c).toDouble()]).round(),
    ];
    for (final word in group) {
      word.color = color[0] << 16 | color[1] << 8 | color[2];
    }
  }
}

/// Puts words and lines to write on together in rows, from top to bottom.
List<ScanRow> findRows(Iterable<ScanWord> words, Iterable<Rule> blanks, double body) {
  final sorted = [...words]..sort((a, b) => a.baseline.compareTo(b.baseline));
  final rows = <List<ScanWord>>[];
  for (final word in sorted) {
    final row = rows.reversed.take(4).where((r) {
      final near = (r.first.baseline - word.baseline).abs() < min(r.first.size, word.size) * 0.4;
      return near && r.every((w) => min(w.box.right, word.box.right) - max(w.box.left, word.box.left) < word.size * 0.3);
    }).firstOrNull;
    row == null ? rows.add([word]) : row.add(word);
  }
  final free = [...blanks], result = <ScanRow>[];
  for (final row in rows) {
    row.sort((a, b) => a.box.left.compareTo(b.box.left));
    final size = row.map((w) => w.size).reduce(max);
    final base = middleOf([for (final w in row) w.baseline]);
    final beside = [
      for (final b in free)
        if (b.at - base > -size * 0.3 &&
            b.at - base < size * 0.45 &&
            row.every((w) => min(w.box.right, b.end) - max(w.box.left, b.start) < 4))
          b,
    ];
    beside.forEach(free.remove);

    final gaps = [for (var i = 1; i < row.length; i++) row[i].box.left - row[i - 1].box.right];
    // Justified text has wide spaces, but then all of them are wide.
    final usual = gaps.length < 3 ? 0.0 : ([...gaps]..sort())[(gaps.length - 1) ~/ 4];
    final pieces = [ScanPiece([row.first])];
    for (var i = 1; i < row.length; i++) {
      final between = beside.any((b) => b.start < row[i].box.left && b.end > row[i - 1].box.right);
      if (between || gaps[i - 1] > max(size * 1.1, usual * 2.3)) {
        pieces.add(ScanPiece([row[i]]));
      } else {
        pieces.last.words.add(row[i]);
      }
    }
    pieces
      ..addAll([for (final b in beside) ScanPiece.line(b.start, b.end)])
      ..sort((a, b) => a.left.compareTo(b.left));
    result.add(ScanRow(base, size, pieces));
  }
  // What is left has no text beside it, like the line above a name.
  while (free.isNotEmpty) {
    final first = free.first, same = [for (final b in free) if ((b.at - first.at).abs() < 3) b];
    same.forEach(free.remove);
    same.sort((a, b) => a.start.compareTo(b.start));
    result.add(ScanRow(first.at - 1.5, body, [for (final b in same) ScanPiece.line(b.start, b.end)]));
  }
  return result..sort((a, b) => a.baseline.compareTo(b.baseline));
}
