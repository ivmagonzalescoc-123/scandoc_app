import '../models.dart';

/// Paper sizes in PDF points (1/72 inch).
const paperSizes = <PageSizeKey, (double, double)>{
  PageSizeKey.a4: (595.28, 841.89),
  PageSizeKey.letter: (612, 792),
  PageSizeKey.legal: (612, 1008),
};

const pageSizeLabels = <PageSizeKey, String>{
  PageSizeKey.auto: 'Fit to scan',
  PageSizeKey.a4: 'A4',
  PageSizeKey.letter: 'Letter',
  PageSizeKey.legal: 'Legal',
};

const marginPoints = <MarginKey, double>{
  MarginKey.none: 0,
  MarginKey.small: 18,
  MarginKey.normal: 36,
};

const marginLabels = <MarginKey, String>{
  MarginKey.none: 'None',
  MarginKey.small: 'Small',
  MarginKey.normal: 'Normal',
};

/// "Fit to scan" pages are as wide as A4 so they print at a sensible size.
const _autoPageWidth = 595.28;

class PageLayout {
  const PageLayout(this.pageWidth, this.pageHeight, this.x, this.y, this.width, this.height);

  final double pageWidth;
  final double pageHeight;

  /// Box the (rotated) image occupies on the page, origin at the top-left.
  final double x, y, width, height;
}

/// Works out where a page image sits on the chosen paper. Used by both the
/// PDF writer and the on-screen preview, so what you see is what you export.
/// Paper orientation follows the image: landscape scans get landscape paper.
PageLayout layoutPage(ScanPage page, PageSizeKey pageSize, MarginKey margin) {
  final sideways = page.rotation == 90 || page.rotation == 270;
  final w = (sideways ? page.height : page.width).toDouble();
  final h = (sideways ? page.width : page.height).toDouble();
  final m = marginPoints[margin]!;

  if (pageSize == PageSizeKey.auto) {
    final contentW = _autoPageWidth - m * 2;
    final contentH = contentW * h / w;
    return PageLayout(_autoPageWidth, contentH + m * 2, m, m, contentW, contentH);
  }

  final (pw, ph) = paperSizes[pageSize]!;
  final landscape = w > h;
  final pageW = landscape ? ph : pw;
  final pageH = landscape ? pw : ph;
  final scale = [(pageW - m * 2) / w, (pageH - m * 2) / h].reduce((a, b) => a < b ? a : b);
  final bw = w * scale;
  final bh = h * scale;
  return PageLayout(pageW, pageH, (pageW - bw) / 2, (pageH - bh) / 2, bw, bh);
}
