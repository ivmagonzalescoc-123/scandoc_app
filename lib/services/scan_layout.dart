import 'dart:typed_data';

import 'font_widths.dart';
import 'page_ink.dart';

// What a scanned page is made of, in the terms of a word processor. All places
// and sizes are in points. The scan reader makes it, the Word writer writes it.

/// Letters that look the same. A tab character goes to the next tab stop.
class TextRun {
  const TextRun(
    this.text, {
    required this.size,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.color,
    this.spacing = 0,
  });

  final String text;
  final double size;
  final bool bold, italic, underline;

  /// As 0xRRGGBB. Null for black.
  final int? color;

  /// Extra room after every letter, so that lines end where they did on paper.
  final double spacing;

  bool sameLook(TextRun other) =>
      size == other.size &&
      bold == other.bold &&
      italic == other.italic &&
      underline == other.underline &&
      color == other.color &&
      spacing == other.spacing;

  TextRun withText(String text) => TextRun(
        text,
        size: size,
        bold: bold,
        italic: italic,
        underline: underline,
        color: color,
        spacing: spacing,
      );
}

enum TextSide { left, center, right, both }

/// A place text goes to after a tab. With [line], the way there is a line to
/// write on.
typedef TabStop = ({double at, TextSide side, bool line});

sealed class ScanPart {
  /// Where it starts and ends on the page.
  double get top;
  double get bottom;

  /// Empty room above it, set when the parts are put below each other.
  double before = 0;
}

class ScanParagraph extends ScanPart {
  ScanParagraph({
    required this.runs,
    required this.side,
    required this.left,
    required this.first,
    required this.right,
    required this.tabs,
    required this.size,
    required this.baselines,
  });

  final List<TextRun> runs;
  final TextSide side;

  /// Room beside it, from the edges of its column. The first line starts at
  /// [left] + [first]. A negative [right] lets it go past the edge.
  final double left, first;
  double right;
  final List<TabStop> tabs;

  /// The largest letters in it, which decide how high its lines are.
  final double size;

  /// What its lines stand on, from the top of the page.
  final List<double> baselines;

  /// The distance between its lines, compared with the usual one of the font.
  double lines = 1;

  /// Lines drawn right above and below it: how far away, and how thick.
  ({double away, double thickness, int? color})? ruleAbove, ruleBelow;

  @override
  double get top => baselines.first - size * 0.8;
  @override
  double get bottom => baselines.last + size * 0.2;
}

class ScanCell {
  ScanCell(this.row, this.column, this.rows, this.columns, this.box);

  /// Its place in the table, and over how many rows and columns it goes.
  final int row, column, rows, columns;
  final Box box;
  List<ScanPart> parts = [];
  int? shade;
  bool middle = false;

  /// How thick its lines are, from 0 for none.
  double left = 0, up = 0, right = 0, down = 0;
}

class ScanTable extends ScanPart {
  ScanTable(this.xs, this.ys, this.cells, this.margin);

  /// Where its columns and rows start, and where the last one ends.
  final List<double> xs, ys;
  final List<ScanCell> cells;

  /// Between its lines and the text in it.
  final double margin;

  /// How far it starts from the edge of the text around it.
  double indent = 0;

  /// The color of its lines as 0xRRGGBB. Null for black.
  int? color;

  @override
  double get top => ys.first;
  @override
  double get bottom => ys.last;
}

/// Text next to each other that is read from top to bottom first.
class ScanColumns extends ScanPart {
  ScanColumns(this.columns, {required this.top, required this.bottom, required this.line});

  final List<({double left, double right, List<ScanPart> parts})> columns;

  @override
  final double top, bottom;

  /// Whether there is a line between them.
  final bool line;
}

/// A logo, stamp, signature, photo, or something written by hand. A watermark is
/// [faint], and goes where Word keeps its own. What is in a colored cell of a
/// table goes in [front] of it, or the color would hide it.
typedef ScanPicture = ({Box box, Uint8List jpeg, bool faint, bool front});

class ScanLayout {
  ScanLayout({
    required this.width,
    required this.height,
    required this.font,
    required this.left,
    required this.right,
    required this.top,
    required this.shift,
    required this.parts,
    required this.pictures,
    this.frame,
    this.tint,
    this.lines = const [],
  }) : isPicture = false;

  /// A page that is written by hand as a whole.
  ScanLayout.picture(this.width, this.height)
      : isPicture = true,
        font = DocumentFont.arial,
        left = 0,
        right = width,
        top = 0,
        shift = 0,
        parts = const [],
        pictures = const [],
        lines = const [],
        frame = null,
        tint = null;

  /// Whether the scan itself is the page, because there is hardly any printed
  /// text on it.
  final bool isPicture;

  /// The size of the paper.
  final double width, height;
  final DocumentFont font;

  /// Where the text starts and ends. [right] is a place too, not a margin.
  final double left, right, top;

  /// How far the scan is from the left side of its paper. The places in [parts]
  /// are on the scan.
  final double shift;
  final List<ScanPart> parts;
  final List<ScanPicture> pictures;

  /// Drawn lines that are not between parts of the text.
  final List<({Box box, int? color})> lines;

  /// How thick the line around the whole page is, if there is one.
  final double? frame;

  /// The color of the paper as 0xRRGGBB, if it is not white.
  final int? tint;
}
