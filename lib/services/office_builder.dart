import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:archive/archive_io.dart';

import '../models.dart';
import 'image_ops.dart';
import 'layout.dart';
import 'page_text.dart';

// Word and PowerPoint files are zip files with XML inside. Only the parts these
// programs need to open them are written.

/// Writes a Word file (.docx) with the recognized text, to edit it. The layout,
/// drawings and signatures are not kept. Pages without text become pictures.
/// [pictures] replaces page images, by the ID of the page, with upright JPEGs.
Future<void> writeWord(ScanDocument doc, String rootPath, String path, {Map<String, String> pictures = const {}}) =>
    Isolate.run(() => _write(path, (files) => _addWord(files, doc, rootPath, pictures)));

/// Writes a PowerPoint file (.pptx) with each page as a picture on its own slide.
Future<void> writePowerPoint(
  ScanDocument doc,
  String rootPath,
  String path, {
  Map<String, String> pictures = const {},
}) =>
    Isolate.run(() => _write(path, (files) => _addPowerPoint(files, doc, rootPath, pictures)));

/// Every part goes to the disk as soon as it is added, so a long document
/// doesn't fill the memory. Leaves no file if it fails.
void _write(String path, void Function(ZipEncoder files) add) {
  final output = OutputFileStream(path);
  var done = false;
  try {
    final files = ZipEncoder()..startEncode(output);
    add(files);
    files.endEncode();
    done = true;
  } finally {
    output.closeSync();
    if (!done) File(path).deleteSync();
  }
}

typedef TextParagraph = ({String text, double height});

/// Joins recognized lines that belong to the same paragraph. The height is that
/// of one line, in pixels of the page image.
List<TextParagraph> joinLines(List<PageTextLine> lines) {
  final result = <TextParagraph>[];
  PageTextLine? last;
  var widest = 0.0;
  for (final line in lines) {
    final text = line.text.trim();
    if (text.isEmpty) continue;
    final height = line.topLeft.distanceTo(line.bottomLeft), width = line.topLeft.distanceTo(line.topRight);
    if (last != null && _continues(last, line, widest)) {
      final before = result.removeLast();
      // A word that was cut at the end of the line.
      final cut = before.text.endsWith('-') && RegExp(r'^\p{Ll}', unicode: true).hasMatch(text);
      result.add((
        text: cut ? before.text.substring(0, before.text.length - 1) + text : '${before.text} $text',
        height: before.height,
      ));
      widest = max(widest, width);
    } else {
      result.add((text: text, height: height));
      widest = width;
    }
    last = line;
  }
  return result;
}

final _listItem = RegExp(r'^([•▪●*–-]|\(?(\d{1,3}|[a-zA-Z])[.)])\s');

/// Whether [next] goes on where [last] ended: right below it, with letters of
/// the same size, after a line that was full. Measured along the line itself,
/// so it also works on pages that lie sideways.
bool _continues(PageTextLine last, PageTextLine next, double widest) {
  final across = last.topRight - last.topLeft, down = last.bottomLeft - last.topLeft;
  final width = across.magnitude, height = down.magnitude;
  if (width == 0 || height == 0 || _listItem.hasMatch(next.text.trim())) return false;

  final move = next.topLeft - last.topLeft;
  final right = (move.x * across.x + move.y * across.y) / width;
  final gap = (move.x * down.x + move.y * down.y) / height - height;
  final ratio = next.topLeft.distanceTo(next.bottomLeft) / height;
  final end = max(widest, right + next.topLeft.distanceTo(next.topRight));
  return ratio > 0.7 &&
      ratio < 1.4 &&
      gap > -height / 2 &&
      gap < height * 0.9 &&
      // The first line of a paragraph can start further to the right.
      right < height &&
      right > -height * 5 &&
      width > end * 0.8;
}

const _emuPerPoint = 12700;
const _relationships = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _drawing = 'http://schemas.openxmlformats.org/drawingml/2006';
const _xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

void _addWord(ZipEncoder files, ScanDocument doc, String rootPath, Map<String, String> pictures) {
  final first = layoutPage(doc.pages.first, doc.pageSize, doc.orientation);
  // Very small paper, and "Fit to scan", have no room for text.
  final paper = switch (doc.pageSize) {
    PageSizeKey.auto || PageSizeKey.a6 || PageSizeKey.idCard || PageSizeKey.photo4x6 => PageSizeKey.a4,
    final size => size,
  };
  final landscape = first.pageWidth > first.pageHeight;
  final (short, long) = paperSizes[paper]!;
  final (width, height) = landscape ? (long, short) : (short, long);
  final margin = short * 0.12;

  final pages = [
    for (final page in doc.pages)
      [
        for (final p in joinLines(readPageText(rootPath, page) ?? const []))
          (text: p.text, size: p.height * _pointsPerPixel(page, doc) * 0.9),
      ],
  ];
  final body = _usualSize([for (final page in pages) ...page]);

  final content = StringBuffer();
  final images = <int>[];
  for (final (i, page) in doc.pages.indexed) {
    final start = i == 0 ? '' : '<w:pageBreakBefore/>';
    if (pages[i].isEmpty) {
      images.add(i + 1);
      _addJpeg(files, 'word/media/page${i + 1}.jpg', page, rootPath, pictures[page.id]);
      final (w, h) = _fit(page, width - 2 * margin, (height - 2 * margin) * 0.95);
      content.write('<w:p><w:pPr>$start</w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
          '<wp:extent cx="${_emu(w)}" cy="${_emu(h)}"/><wp:docPr id="${i + 1}" name="Page ${i + 1}"/>'
          '<a:graphic><a:graphicData uri="$_drawing/picture"><pic:pic><pic:nvPicPr>'
          '<pic:cNvPr id="${i + 1}" name="Page ${i + 1}"/><pic:cNvPicPr/></pic:nvPicPr>'
          '<pic:blipFill><a:blip r:embed="page${i + 1}"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
          '<pic:spPr>${_box(0, 0, w, h)}</pic:spPr></pic:pic></a:graphicData></a:graphic>'
          '</wp:inline></w:drawing></w:r></w:p>');
    }
    for (final (n, paragraph) in pages[i].indexed) {
      // Sizes read from a scan vary a little; only clearly larger text differs.
      final size = paragraph.size < body * 1.25 ? null : min(paragraph.size.round(), 36);
      content.write('<w:p>${n == 0 && i > 0 ? '<w:pPr>$start</w:pPr>' : ''}<w:r>'
          '${size == null ? '' : '<w:rPr><w:sz w:val="${size * 2}"/><w:szCs w:val="${size * 2}"/></w:rPr>'}'
          '<w:t xml:space="preserve">${_escape(paragraph.text)}</w:t></w:r></w:p>');
    }
  }

  const word = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  const type = 'application/vnd.openxmlformats-officedocument.wordprocessingml';
  int twips(double points) => (points * 20).round();
  _addPackage(files, 'word/document.xml', {
    'word/document.xml': '$type.document.main+xml',
    'word/styles.xml': '$type.styles+xml',
  });
  _addText(
    files,
    'word/document.xml',
    '<w:document xmlns:w="$word" xmlns:r="$_relationships" xmlns:wp="$_drawing/wordprocessingDrawing" '
        'xmlns:a="$_drawing/main" xmlns:pic="$_drawing/picture"><w:body>$content<w:sectPr>'
        '<w:pgSz w:w="${twips(width)}" w:h="${twips(height)}"${landscape ? ' w:orient="landscape"' : ''}/>'
        '<w:pgMar w:top="${twips(margin)}" w:right="${twips(margin)}" w:bottom="${twips(margin)}" '
        'w:left="${twips(margin)}" w:header="0" w:footer="0" w:gutter="0"/></w:sectPr></w:body></w:document>',
  );
  _addText(
    files,
    'word/styles.xml',
    '<w:styles xmlns:w="$word"><w:docDefaults><w:rPrDefault><w:rPr>'
        '<w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:eastAsia="Arial" w:cs="Arial"/>'
        '<w:sz w:val="${body * 2}"/><w:szCs w:val="${body * 2}"/></w:rPr></w:rPrDefault>'
        '<w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="264" w:lineRule="auto"/></w:pPr></w:pPrDefault>'
        '</w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>'
        '</w:style></w:styles>',
  );
  _addLinks(files, 'word/_rels/document.xml.rels', [
    ('styles', 'styles', 'styles.xml'),
    for (final n in images) ('page$n', 'image', 'media/page$n.jpg'),
  ]);
}

void _addPowerPoint(ZipEncoder files, ScanDocument doc, String rootPath, Map<String, String> pictures) {
  // All slides have the same size, so it follows the paper of the first page.
  final paper = layoutPage(doc.pages.first, doc.pageSize, doc.orientation);
  final scale = 720 / max(paper.pageWidth, paper.pageHeight);
  // PowerPoint refuses slides smaller than an inch, such as for a long receipt.
  final width = max(paper.pageWidth * scale, 72.0), height = max(paper.pageHeight * scale, 72.0);

  const type = 'application/vnd.openxmlformats-officedocument';
  const namespaces = 'xmlns:a="$_drawing/main" xmlns:r="$_relationships" '
      'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"';
  const emptyTree = '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>';
  final count = doc.pages.length;
  _addPackage(files, 'ppt/presentation.xml', {
    'ppt/presentation.xml': '$type.presentationml.presentation.main+xml',
    'ppt/slideMasters/slideMaster1.xml': '$type.presentationml.slideMaster+xml',
    'ppt/slideLayouts/slideLayout1.xml': '$type.presentationml.slideLayout+xml',
    'ppt/theme/theme1.xml': '$type.theme+xml',
    for (var n = 1; n <= count; n++) 'ppt/slides/slide$n.xml': '$type.presentationml.slide+xml',
  });
  _addText(
    files,
    'ppt/presentation.xml',
    '<p:presentation $namespaces><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="master"/></p:sldMasterIdLst>'
        '<p:sldIdLst>${[for (var n = 1; n <= count; n++) '<p:sldId id="${255 + n}" r:id="slide$n"/>'].join()}</p:sldIdLst>'
        '<p:sldSz cx="${_emu(width)}" cy="${_emu(height)}"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>',
  );
  _addLinks(files, 'ppt/_rels/presentation.xml.rels', [
    ('master', 'slideMaster', 'slideMasters/slideMaster1.xml'),
    ('theme', 'theme', 'theme/theme1.xml'),
    for (var n = 1; n <= count; n++) ('slide$n', 'slide', 'slides/slide$n.xml'),
  ]);
  _addText(
    files,
    'ppt/slideMasters/slideMaster1.xml',
    '<p:sldMaster $namespaces><p:cSld><p:bg><p:bgPr><a:solidFill><a:schemeClr val="bg1"/></a:solidFill><a:effectLst/>'
        '</p:bgPr></p:bg><p:spTree>$emptyTree</p:spTree></p:cSld><p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" '
        'accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" '
        'hlink="hlink" folHlink="folHlink"/><p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="layout"/>'
        '</p:sldLayoutIdLst></p:sldMaster>',
  );
  _addLinks(files, 'ppt/slideMasters/_rels/slideMaster1.xml.rels', [
    ('layout', 'slideLayout', '../slideLayouts/slideLayout1.xml'),
    ('theme', 'theme', '../theme/theme1.xml'),
  ]);
  _addText(
    files,
    'ppt/slideLayouts/slideLayout1.xml',
    '<p:sldLayout $namespaces type="blank"><p:cSld name="Blank"><p:spTree>$emptyTree</p:spTree></p:cSld>'
        '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>',
  );
  _addLinks(files, 'ppt/slideLayouts/_rels/slideLayout1.xml.rels', [
    ('master', 'slideMaster', '../slideMasters/slideMaster1.xml'),
  ]);
  _addText(files, 'ppt/theme/theme1.xml', _theme);

  for (final (i, page) in doc.pages.indexed) {
    final n = i + 1;
    final (w, h) = _fit(page, width, height);
    _addText(
      files,
      'ppt/slides/slide$n.xml',
      '<p:sld $namespaces><p:cSld><p:spTree>$emptyTree<p:pic><p:nvPicPr><p:cNvPr id="2" name="Page $n"/>'
          '<p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>'
          '<p:blipFill><a:blip r:embed="page"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>'
          '<p:spPr>${_box((width - w) / 2, (height - h) / 2, w, h)}</p:spPr></p:pic></p:spTree></p:cSld>'
          '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>',
    );
    _addLinks(files, 'ppt/slides/_rels/slide$n.xml.rels', [
      ('layout', 'slideLayout', '../slideLayouts/slideLayout1.xml'),
      ('page', 'image', '../media/page$n.jpg'),
    ]);
    _addJpeg(files, 'ppt/media/page$n.jpg', page, rootPath, pictures[page.id]);
  }
}

double _pointsPerPixel(ScanPage page, ScanDocument doc) {
  final sideways = page.rotation == 90 || page.rotation == 270;
  return layoutPage(page, doc.pageSize, doc.orientation).width / (sideways ? page.height : page.width);
}

/// The letter size most of the text has, in points.
int _usualSize(List<({String text, double size})> paragraphs) {
  if (paragraphs.isEmpty) return 11;
  final sorted = [...paragraphs]..sort((a, b) => a.size.compareTo(b.size));
  var left = sorted.fold(0, (sum, p) => sum + p.text.length) / 2;
  final middle = sorted.firstWhere((p) => (left -= p.text.length) <= 0, orElse: () => sorted.last);
  return middle.size.round().clamp(9, 14);
}

/// The size of the upright page image inside a space, in points.
(double, double) _fit(ScanPage page, double width, double height) {
  final image = layoutPage(page, PageSizeKey.auto);
  final scale = min(width / image.width, height / image.height);
  return (image.width * scale, image.height * scale);
}

int _emu(double points) => (points * _emuPerPoint).round();

String _box(double x, double y, double width, double height) =>
    '<a:xfrm><a:off x="${_emu(x)}" y="${_emu(y)}"/><a:ext cx="${_emu(width)}" cy="${_emu(height)}"/></a:xfrm>'
    '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>';

/// XML can't hold control characters at all, not even escaped.
String _escape(String text) =>
    const HtmlEscape(HtmlEscapeMode.element).convert(text.replaceAll(RegExp(r'[\x00-\x1F\uFFFE\uFFFF]'), ' '));

void _addText(ZipEncoder files, String name, String xml) => files.add(ArchiveFile.string(name, '$_xml$xml'));

void _addJpeg(ZipEncoder files, String name, ScanPage page, String rootPath, String? picture) {
  final jpeg =
      picture == null ? pageAsJpeg('$rootPath/${page.file}', page.rotation) : File(picture).readAsBytesSync();
  files.add(ArchiveFile.noCompress(name, jpeg.length, jpeg));
}

/// The list of what is in the file, and which part to open first.
void _addPackage(ZipEncoder files, String main, Map<String, String> types) {
  _addText(
    files,
    '[Content_Types].xml',
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/><Default Extension="jpg" ContentType="image/jpeg"/>'
        '${[for (final MapEntry(:key, :value) in types.entries) '<Override PartName="/$key" ContentType="$value"/>'].join()}'
        '</Types>',
  );
  _addLinks(files, '_rels/.rels', [('main', 'officeDocument', main)]);
}

void _addLinks(ZipEncoder files, String name, List<(String id, String type, String target)> links) => _addText(
      files,
      name,
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '${[for (final (id, type, target) in links) '<Relationship Id="$id" Type="$_relationships/$type" Target="$target"/>'].join()}'
          '</Relationships>',
    );

/// PowerPoint doesn't open a file without a complete theme.
final _theme = () {
  String color(String name, String hex) => '<a:$name><a:srgbClr val="$hex"/></a:$name>';
  const font = '<a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface=""/>';
  const fill = '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>';
  const effect = '<a:effectStyle><a:effectLst/></a:effectStyle>';
  return '<a:theme xmlns:a="$_drawing/main" name="ScanDoc"><a:themeElements><a:clrScheme name="ScanDoc">'
      '${color('dk1', '000000')}${color('lt1', 'FFFFFF')}${color('dk2', '0B1E4A')}${color('lt2', 'E6F1F8')}'
      '${color('accent1', '075F87')}${color('accent2', '0A6C96')}${color('accent3', '47597A')}'
      '${color('accent4', '2E9CCA')}${color('accent5', '6B7280')}${color('accent6', '0B1E4A')}'
      '${color('hlink', '075F87')}${color('folHlink', '47597A')}</a:clrScheme>'
      '<a:fontScheme name="ScanDoc"><a:majorFont>$font</a:majorFont><a:minorFont>$font</a:minorFont></a:fontScheme>'
      '<a:fmtScheme name="ScanDoc"><a:fillStyleLst>${fill * 3}</a:fillStyleLst>'
      '<a:lnStyleLst>${'<a:ln w="9525">$fill</a:ln>' * 3}</a:lnStyleLst>'
      '<a:effectStyleLst>${effect * 3}</a:effectStyleLst><a:bgFillStyleLst>${fill * 3}</a:bgFillStyleLst>'
      '</a:fmtScheme></a:themeElements></a:theme>';
}();
