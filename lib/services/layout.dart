import '../models.dart';

/// Paper sizes in PDF points (1/72 inch), portrait.
const paperSizes = <PageSizeKey, (double, double)>{
  PageSizeKey.a3: (841.89, 1190.55),
  PageSizeKey.a4: (595.28, 841.89),
  PageSizeKey.a5: (419.53, 595.28),
  PageSizeKey.a6: (297.64, 419.53),
  PageSizeKey.b4: (708.66, 1000.63),
  PageSizeKey.b5: (498.90, 708.66),
  PageSizeKey.letter: (612, 792),
  PageSizeKey.legal: (612, 1008),
  PageSizeKey.tabloid: (792, 1224),
  PageSizeKey.executive: (522, 756),
  PageSizeKey.idCard: (153.01, 242.65),
  PageSizeKey.photo4x6: (288, 432),
};

/// Name and size shown to the user.
const pageSizeLabels = <PageSizeKey, (String, String)>{
  PageSizeKey.auto: ('Fit to scan', 'No white borders'),
  PageSizeKey.a3: ('A3', '297 × 420 mm'),
  PageSizeKey.a4: ('A4', '210 × 297 mm'),
  PageSizeKey.a5: ('A5', '148 × 210 mm'),
  PageSizeKey.a6: ('A6', '105 × 148 mm'),
  PageSizeKey.b4: ('B4', '250 × 353 mm'),
  PageSizeKey.b5: ('B5', '176 × 250 mm'),
  PageSizeKey.letter: ('Letter', '8.5 × 11 in'),
  PageSizeKey.legal: ('Legal', '8.5 × 14 in'),
  PageSizeKey.tabloid: ('Tabloid', '11 × 17 in'),
  PageSizeKey.executive: ('Executive', '7.25 × 10.5 in'),
  PageSizeKey.idCard: ('ID card', '54 × 86 mm'),
  PageSizeKey.photo4x6: ('Photo', '4 × 6 in'),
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
/// With automatic orientation, landscape scans get landscape paper.
PageLayout layoutPage(ScanPage page, PageSizeKey pageSize, [PaperOrientation orientation = PaperOrientation.auto]) {
  final sideways = page.rotation == 90 || page.rotation == 270;
  final w = (sideways ? page.height : page.width).toDouble();
  final h = (sideways ? page.width : page.height).toDouble();

  if (pageSize == PageSizeKey.auto) {
    final height = _autoPageWidth * h / w;
    return PageLayout(_autoPageWidth, height, 0, 0, _autoPageWidth, height);
  }

  final (pw, ph) = paperSizes[pageSize]!;
  final landscape = switch (orientation) {
    PaperOrientation.auto => w > h,
    PaperOrientation.portrait => false,
    PaperOrientation.landscape => true,
  };
  final pageW = landscape ? ph : pw;
  final pageH = landscape ? pw : ph;
  final scale = pageW / w < pageH / h ? pageW / w : pageH / h;
  final bw = w * scale;
  final bh = h * scale;
  return PageLayout(pageW, pageH, (pageW - bw) / 2, (pageH - bh) / 2, bw, bh);
}
