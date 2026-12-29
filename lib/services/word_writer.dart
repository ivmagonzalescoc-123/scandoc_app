part of 'office_builder.dart';

const _word = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const _wordNames = 'xmlns:w="$_word" xmlns:r="$_relationships" xmlns:wp="$_drawing/wordprocessingDrawing" '
    'xmlns:a="$_drawing/main" xmlns:pic="$_drawing/picture"';

int _twips(double points) => (points * 20).round();

/// Every page gets its own section, because pages can differ in size, margins
/// and columns.
class _WordWriter {
  _WordWriter(this.files, this.doc, this.rootPath, this.pictures, this.layouts) {
    final fonts = [for (final p in doc.pages) if (layouts[p.id] case final layout? when !layout.isPicture) layout.font];
    font = fonts.isEmpty ? DocumentFont.arial : (fonts..sort((a, b) => _count(fonts, b) - _count(fonts, a))).first;
  }

  final ZipEncoder files;
  final ScanDocument doc;
  final String rootPath;
  final Map<String, String> pictures;
  final Map<String, ScanLayout> layouts;
  late final DocumentFont font;

  final _content = StringBuffer();
  final _images = <String>[];
  int _headers = 0;

  /// The color of the paper, if all pages have about the same.
  late final int? _paper = () {
    final tints = [for (final p in doc.pages) layouts[p.id]?.tint];
    if (tints.first == null) return null;
    int away(int a, int b) =>
        [for (final by in const [0, 8, 16]) ((a >> by & 255) - (b >> by & 255)).abs()].reduce(max);
    return tints.every((t) => t != null && away(t, tints.first!) < 24) ? tints.first : null;
  }();

  static int _count(List<DocumentFont> fonts, DocumentFont font) => fonts.where((f) => f == font).length;

  void write() {
    final pages = doc.pages;
    for (final (i, page) in pages.indexed) {
      final last = i == pages.length - 1;
      final lines = readPageText(rootPath, page) ?? const <PageTextLine>[];
      final layout = layouts[page.id];
      if (layout == null ? lines.isEmpty : layout.isPicture) {
        _addPicture(page, last);
      } else if (layout != null) {
        _addLayout(layout, last);
      } else {
        _addPlain(page, lines, last);
      }
    }
    const type = 'application/vnd.openxmlformats-officedocument.wordprocessingml';
    _addPackage(files, 'word/document.xml', {
      'word/document.xml': '$type.document.main+xml',
      'word/styles.xml': '$type.styles+xml',
      'word/settings.xml': '$type.settings+xml',
      for (var n = 1; n <= _headers; n++) 'word/header$n.xml': '$type.header+xml',
    });
    _addText(
      files,
      'word/document.xml',
      '<w:document $_wordNames>${_paper == null ? '' : '<w:background w:color="${_hex(_paper)}"/>'}<w:body>$_content</w:body></w:document>',
    );
    _addText(
      files,
      'word/styles.xml',
      '<w:styles xmlns:w="$_word"><w:docDefaults><w:rPrDefault><w:rPr>${_font(font)}'
          '<w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr>'
          '<w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
          '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>'
          '<w:pPr><w:widowControl w:val="0"/></w:pPr></w:style></w:styles>',
    );
    // Without this, Word opens it as a file from an older version.
    _addText(
      files,
      'word/settings.xml',
      '<w:settings xmlns:w="$_word">${_paper == null ? '' : '<w:displayBackgroundShape/>'}<w:defaultTabStop w:val="720"/><w:compat><w:compatSetting '
          'w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat></w:settings>',
    );
    _addLinks(files, 'word/_rels/document.xml.rels', [
      ('styles', 'styles', 'styles.xml'),
      ('settings', 'settings', 'settings.xml'),
      for (final name in _images) (name, 'image', 'media/$name.jpg'),
      for (var n = 1; n <= _headers; n++) ('header$n', 'header', 'header$n.xml'),
    ]);
  }

  static String _font(DocumentFont font) {
    final f = font.family;
    return '<w:rFonts w:ascii="$f" w:hAnsi="$f" w:eastAsia="$f" w:cs="$f"/>';
  }

  // ------------------------------------------------------------------- Pages

  void _addLayout(ScanLayout layout, bool last) {
    // Text next to each other needs its own section.
    final bands = <(List<ScanPart>, ScanColumns?)>[];
    for (final part in layout.parts) {
      if (part is ScanColumns) {
        bands.add((const [], part));
      } else if (bands.isEmpty || bands.last.$2 != null) {
        bands.add(([part], null));
      } else {
        bands.last.$1.add(part);
      }
    }
    if (bands.isEmpty) bands.add((const [], null));

    final anchors = StringBuffer(), marks = StringBuffer(), names = <String>[];
    if (layout.tint case final tint? when _paper == null) {
      // Pages of different colors: Word has only one for a whole document.
      anchors.write(_drawingOf(_plain(tint), 0, 0, layout.width, layout.height));
    }
    for (final p in layout.pictures) {
      final b = p.box;
      final drawing = _drawingOf(p.jpeg, b.left, b.top, b.right - b.left, b.bottom - b.top, front: p.front);
      if (p.faint) names.add(_images.last);
      (p.faint ? marks : anchors).write(drawing);
    }
    for (final (box: b, :color) in layout.lines) {
      anchors.write(_drawingOf(_plain(color ?? 0), b.left, b.top, b.right - b.left, max(0.4, b.bottom - b.top)));
    }
    final header = marks.isEmpty ? '' : _header('$marks', names);
    for (final (i, (parts, columns)) in bands.indexed) {
      var (left, right, middle) = (layout.left, layout.right, '');
      final sets = columns == null ? [parts] : [for (final c in columns.columns) c.parts];
      if (columns != null) {
        final all = columns.columns;
        left = all.first.left + layout.shift;
        right = all.last.right + layout.shift;
        middle = '<w:cols w:num="${all.length}" w:equalWidth="0"${columns.line ? ' w:sep="1"' : ''}>${[
          for (final (n, c) in all.indexed)
            '<w:col w:w="${_twips(c.right - c.left)}"'
                '${n == all.length - 1 ? '' : ' w:space="${_twips(all[n + 1].left - c.right)}"'}/>',
        ].join()}</w:cols>';
      }
      final section = _section(
        layout.width,
        layout.height,
        top: layout.top,
        left: left,
        right: layout.width - right,
        // Some room to spare, so that a page stays one page.
        bottom: min(28, layout.height * 0.04),
        next: i == 0,
        columns: middle,
        frame: layout.frame,
        header: header,
      );
      _addParts(
        sets,
        layout.font,
        start: i == 0 ? '$anchors' : '',
        section: section,
        end: last && i == bands.length - 1,
      );
    }
  }

  static Uint8List _plain(int color) => img.encodeJpg(
        img.Image(width: 8, height: 8)..clear(img.ColorRgb8(color >> 16, color >> 8 & 255, color & 255)),
      );

  String _drawingOf(Uint8List jpeg, double x, double y, double width, double height, {bool front = false}) {
    final name = 'picture${_images.length + 1}';
    files.add(ArchiveFile.noCompress('word/media/$name.jpg', jpeg.length, jpeg));
    return _anchor(name, x, y, width, height, front: front);
  }

  /// Watermarks go in the header, like Word's own, so nobody moves them while
  /// typing.
  String _header(String content, List<String> images) {
    final n = ++_headers;
    _addText(files, 'word/header$n.xml', '<w:hdr $_wordNames>${_gap(1, content)}</w:hdr>');
    _addLinks(files, 'word/_rels/header$n.xml.rels', [for (final name in images) (name, 'image', 'media/$name.jpg')]);
    return '<w:headerReference w:type="default" r:id="header$n"/>';
  }

  /// Writes the parts of a section, with [start] in its first paragraph and the
  /// section itself after the last. [sets] are its columns.
  void _addParts(
    List<List<ScanPart>> sets,
    DocumentFont font, {
    required String start,
    required String section,
    required bool end,
  }) {
    var lead = start;
    final out = <String>[];
    // The last thing written, if the section can still go in it.
    var open = false;
    for (final (n, parts) in sets.indexed) {
      if (n > 0) lead += '<w:r><w:br w:type="column"/></w:r>';
      for (final (i, part) in parts.indexed) {
        switch (part) {
          case ScanParagraph():
            final after = switch (parts.elementAtOrNull(i + 1)) { ScanTable(:final before) => before, _ => 0.0 };
            out.add(_paragraph(part, font, lead: lead, after: after));
            lead = '';
            open = true;
          case ScanTable():
            // A paragraph before it keeps the room above it.
            if (lead.isNotEmpty || i == 0 && part.before > 1 || i > 0 && parts[i - 1] is ScanTable) {
              out.add(_gap(i > 0 && parts[i - 1] is ScanParagraph ? 1 : part.before, lead));
            }
            lead = '';
            out.add(_table(part, font));
            open = false;
          case ScanColumns():
            break;
        }
      }
    }
    if (lead.isNotEmpty || out.isEmpty || !open) out.add(_gap(1, lead));
    if (end) {
      out.add(section);
    } else {
      final p = out.removeLast(), at = p.indexOf('</w:pPr>');
      out.add('${p.substring(0, at)}$section${p.substring(at)}');
    }
    _content.writeAll(out);
  }

  /// Only room, of [height] points.
  static String _gap(double height, String content) =>
      '<w:p><w:pPr><w:spacing w:line="${max(20, _twips(height))}" w:lineRule="exact"/>'
      '<w:rPr><w:sz w:val="2"/><w:szCs w:val="2"/></w:rPr></w:pPr>$content</w:p>';

  String _section(
    double width,
    double height, {
    required double top,
    required double left,
    required double right,
    required double bottom,
    required bool next,
    String columns = '',
    double? frame,
    String header = '',
  }) {
    // Without its own, a page gets the watermark of the page before it.
    if (header.isEmpty && next && _headers > 0) header = _header('', const []);
    final line = frame == null ? '' : 'w:val="single" w:sz="${_eighths(frame)}" w:space="20" w:color="auto"';
    return '<w:sectPr>$header<w:type w:val="${next ? 'nextPage' : 'continuous'}"/>'
        '<w:pgSz w:w="${_twips(width)}" w:h="${_twips(height)}"${width > height ? ' w:orient="landscape"' : ''}/>'
        '<w:pgMar w:top="${_twips(max(0, top))}" w:right="${_twips(max(0, right))}" w:bottom="${_twips(bottom)}" '
        'w:left="${_twips(max(0, left))}" w:header="0" w:footer="0" w:gutter="0"/>'
        '${frame == null ? '' : '<w:pgBorders w:offsetFrom="page"><w:top $line/><w:left $line/><w:bottom $line/><w:right $line/></w:pgBorders>'}'
        '$columns</w:sectPr>';
  }

  // -------------------------------------------------------------- Paragraphs

  static int _eighths(double points) => (points * 8).round().clamp(2, 48);

  String _paragraph(ScanParagraph p, DocumentFont font, {String lead = '', double after = 0}) {
    String rule(String side, ({double away, double thickness, int? color})? r) => r == null
        ? ''
        : '<w:$side w:val="single" w:sz="${_eighths(r.thickness)}" w:space="${r.away.round().clamp(0, 31)}" '
            'w:color="${_lineColor(r.color)}"/>';
    final rules = rule('top', p.ruleAbove) + rule('bottom', p.ruleBelow);
    final tabs = [
      for (final t in p.tabs)
        '<w:tab w:val="${t.side.name}"${t.line ? ' w:leader="underscore"' : ''} w:pos="${_twips(t.at)}"/>',
    ].join();
    final first = p.first == 0 ? '' : ' w:${p.first < 0 ? 'hanging' : 'firstLine'}="${_twips(p.first.abs())}"';
    return '<w:p><w:pPr>${rules.isEmpty ? '' : '<w:pBdr>$rules</w:pBdr>'}${tabs.isEmpty ? '' : '<w:tabs>$tabs</w:tabs>'}'
        '<w:spacing w:before="${_twips(p.before)}" w:after="${_twips(after)}" '
        'w:line="${(240 * p.lines).round()}" w:lineRule="auto"/>'
        '<w:ind w:left="${_twips(p.left)}" w:right="${_twips(p.right)}"$first/>'
        '${p.side == TextSide.left ? '' : '<w:jc w:val="${p.side.name}"/>'}'
        '<w:rPr>${_size(p.size)}</w:rPr></w:pPr>$lead${[for (final r in p.runs) _run(r, font)].join()}</w:p>';
  }

  static String _size(double size) => '<w:sz w:val="${(size * 2).round()}"/><w:szCs w:val="${(size * 2).round()}"/>';

  String _run(TextRun r, DocumentFont font) {
    final look = '${font == this.font ? '' : _font(font)}${r.bold ? '<w:b/><w:bCs/>' : ''}'
        '${r.italic ? '<w:i/><w:iCs/>' : ''}'
        '${r.color == null ? '' : '<w:color w:val="${_hex(r.color!)}"/>'}'
        '${r.spacing == 0 ? '' : '<w:spacing w:val="${_twips(r.spacing)}"/>'}'
        '${_size(r.size)}${r.underline ? '<w:u w:val="single"/>' : ''}';
    final parts = r.text.split('\t');
    return '<w:r><w:rPr>$look</w:rPr>${[
      for (final (i, text) in parts.indexed)
        '${i == 0 ? '' : '<w:tab/>'}${text.isEmpty ? '' : '<w:t xml:space="preserve">${_escape(text)}</w:t>'}',
    ].join()}</w:r>';
  }

  static String _lineColor(int? color) => color == null ? 'auto' : _hex(color);

  static String _hex(int color) => color.toRadixString(16).padLeft(6, '0').toUpperCase();

  // ------------------------------------------------------------------ Tables

  String _table(ScanTable table, DocumentFont font) {
    final columns = table.xs.length - 1, rows = table.ys.length - 1;
    int wide(int from, int count) => _twips(table.xs[from + count]) - _twips(table.xs[from]);
    final out = StringBuffer(
      '<w:tbl><w:tblPr><w:tblW w:w="${wide(0, columns)}" w:type="dxa"/>'
      '<w:tblInd w:w="${_twips(table.indent)}" w:type="dxa"/><w:tblLayout w:type="fixed"/>'
      '<w:tblCellMar><w:left w:w="${_twips(table.margin)}" w:type="dxa"/>'
      '<w:right w:w="${_twips(table.margin)}" w:type="dxa"/></w:tblCellMar></w:tblPr>'
      '<w:tblGrid>${[for (var c = 0; c < columns; c++) '<w:gridCol w:w="${wide(c, 1)}"/>'].join()}</w:tblGrid>',
    );
    for (var r = 0; r < rows; r++) {
      final here = [for (final c in table.cells) if (r >= c.row && r < c.row + c.rows) c]
        ..sort((a, b) => a.column - b.column);
      // Word adds the line above a row to its height.
      final high = table.ys[r + 1] - table.ys[r] - here.map((c) => c.row == r ? c.up : 0.0).reduce(max);
      out.write('<w:tr><w:trPr><w:trHeight w:val="${_twips(high)}" w:hRule="atLeast"/></w:trPr>');
      for (final cell in here) {
        final starts = cell.row == r;
        String side(String name, double thick) => thick == 0
            ? '<w:$name w:val="nil"/>'
            : '<w:$name w:val="single" w:sz="${_eighths(thick)}" w:space="0" w:color="${_lineColor(table.color)}"/>';
        out.write('<w:tc><w:tcPr><w:tcW w:w="${wide(cell.column, cell.columns)}" w:type="dxa"/>'
            '${cell.columns > 1 ? '<w:gridSpan w:val="${cell.columns}"/>' : ''}'
            '${cell.rows > 1 ? '<w:vMerge${starts ? ' w:val="restart"' : ''}/>' : ''}'
            '<w:tcBorders>${side('top', starts ? cell.up : 0)}${side('left', cell.left)}'
            '${side('bottom', r == cell.row + cell.rows - 1 ? cell.down : 0)}${side('right', cell.right)}</w:tcBorders>'
            '${cell.shade == null ? '' : '<w:shd w:val="clear" w:color="auto" w:fill="${_hex(cell.shade!)}"/>'}'
            '${cell.middle ? '<w:vAlign w:val="center"/>' : ''}</w:tcPr>');
        final parts = starts ? cell.parts.whereType<ScanParagraph>() : const <ScanParagraph>[];
        if (parts.isEmpty) {
          final size = min(10.0, (table.ys[r + 1] - table.ys[r]) / 1.4);
          out.write('<w:p><w:pPr><w:rPr>${_size(size)}</w:rPr></w:pPr></w:p>');
        }
        for (final p in parts) {
          out.write(_paragraph(p, font));
        }
        out.write('</w:tc>');
      }
      out.write('</w:tr>');
    }
    return (out..write('</w:tbl>')).toString();
  }

  // ---------------------------------------------------------------- Pictures

  /// A picture at a place on the page, behind the text or in [front] of it.
  String _anchor(String name, double x, double y, double width, double height, {bool front = false}) {
    _images.add(name);
    final id = _images.length;
    return '<w:r><w:drawing><wp:anchor distT="0" distB="0" distL="0" distR="0" simplePos="0" relativeHeight="${251658240 + id * 1024}" '
        'behindDoc="${front ? 0 : 1}" locked="0" layoutInCell="1" allowOverlap="1"><wp:simplePos x="0" y="0"/>'
        '<wp:positionH relativeFrom="page"><wp:posOffset>${_emu(x)}</wp:posOffset></wp:positionH>'
        '<wp:positionV relativeFrom="page"><wp:posOffset>${_emu(y)}</wp:posOffset></wp:positionV>'
        '<wp:extent cx="${_emu(width)}" cy="${_emu(height)}"/><wp:wrapNone/><wp:docPr id="$id" name="Picture $id"/>'
        '<a:graphic><a:graphicData uri="$_drawing/picture"><pic:pic><pic:nvPicPr>'
        '<pic:cNvPr id="$id" name="Picture $id"/><pic:cNvPicPr/></pic:nvPicPr>'
        '<pic:blipFill><a:blip r:embed="$name"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
        '<pic:spPr>${_box(0, 0, width, height)}</pic:spPr></pic:pic></a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>';
  }

  /// A page without text goes in as it is.
  void _addPicture(ScanPage page, bool last) {
    final paper = layoutPage(page, doc.pageSize, doc.orientation);
    // Word stops at 22 inches, for a long receipt.
    final scale = min(1.0, 1580 / max(paper.pageWidth, paper.pageHeight));
    final name = 'page${_images.length + 1}';
    _addJpeg(files, 'word/media/$name.jpg', page, rootPath, pictures[page.id]);
    final anchor = _anchor(name, paper.x * scale, paper.y * scale, paper.width * scale, paper.height * scale);
    final section =
        _section(paper.pageWidth * scale, paper.pageHeight * scale, top: 36, left: 36, right: 36, bottom: 0, next: true);
    _addParts(const [[]], font, start: anchor, section: section, end: last);
  }

  /// A page of which only the text could be read.
  void _addPlain(ScanPage page, List<PageTextLine> lines, bool last) {
    final paper = layoutPage(page, PageSizeKey.a4);
    final section =
        _section(paper.pageWidth, paper.pageHeight, top: 72, left: 72, right: 72, bottom: 72, next: true);
    final texts = [for (final p in joinLines(lines)) p.text];
    for (final (i, text) in texts.indexed) {
      final end = i == texts.length - 1 && !last ? section : '';
      _content.write('<w:p><w:pPr><w:spacing w:after="120"/>$end</w:pPr><w:r><w:t xml:space="preserve">${_escape(text)}</w:t></w:r></w:p>');
    }
    if (last) _content.write(section);
  }
}
