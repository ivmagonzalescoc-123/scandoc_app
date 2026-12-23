import 'package:flutter_test/flutter_test.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/services/layout.dart';

ScanPage page(int w, int h, [int rotation = 0]) => ScanPage(id: 'p', file: 'x.jpg', width: w, height: h, rotation: rotation);

void main() {
  test('fit to scan keeps the scan aspect ratio at A4 width', () {
    final l = layoutPage(page(1000, 2000), PageSizeKey.auto);
    expect(l.pageWidth, closeTo(595.28, 0.01));
    expect(l.pageHeight, closeTo(1190.56, 0.01));
    expect((l.x, l.y), (0.0, 0.0));
  });

  test('A4 fills the paper as far as the shape allows and centres the image', () {
    final l = layoutPage(page(1000, 1000), PageSizeKey.a4);
    expect((l.pageWidth, l.pageHeight), (595.28, 841.89));
    expect(l.x, 0);
    expect(l.width, closeTo(595.28, 0.01));
    expect(l.y, closeTo((841.89 - l.height) / 2, 0.01));
  });

  test('every paper size has a label, and orientation can be forced', () {
    for (final key in PageSizeKey.values) {
      expect(pageSizeLabels[key], isNotNull);
      final l = layoutPage(page(1000, 2000), key, PaperOrientation.landscape);
      if (key != PageSizeKey.auto) expect(l.pageWidth, greaterThan(l.pageHeight));
      expect(l.x >= -0.01 && l.y >= -0.01, isTrue);
    }
  });

  test('documents from older versions still load', () {
    final doc = ScanDocument.fromJson({
      'id': 'd', 'name': 'Old', 'createdAt': '2026-11-23T10:00:00', 'updatedAt': '2026-11-23T10:00:00',
      'pageSize': 'legal', 'margin': 'small',
      'pages': [{'id': 'p', 'file': 'pages/p.jpg', 'width': 10, 'height': 20, 'rotation': 90}],
    });
    expect(doc.pageSize, PageSizeKey.legal);
    expect(doc.pages.single.original, 'pages/p.jpg');
    expect(doc.pages.single.edits.isNone, isTrue);
  });

  test('landscape scans get landscape paper', () {
    final l = layoutPage(page(2000, 1000), PageSizeKey.letter);
    expect((l.pageWidth, l.pageHeight), (792.0, 612.0));
  });

  test('rotating 90 degrees swaps the orientation', () {
    final l = layoutPage(page(2000, 1000, 90), PageSizeKey.a4);
    expect(l.pageWidth < l.pageHeight, isTrue);
    expect(l.height / l.width, closeTo(2, 0.001));
  });

  test('documents survive a save/load round trip', () {
    final now = DateTime(2026, 11, 23, 10, 30);
    final doc = ScanDocument(
      id: 'd1',
      name: 'Receipt',
      createdAt: now,
      updatedAt: now,
      pages: [page(10, 20, 270)],
      pageSize: PageSizeKey.legal,
      orientation: PaperOrientation.landscape,
    );
    final back = ScanDocument.fromJson(doc.toJson());
    expect(back.name, 'Receipt');
    expect(back.pageSize, PageSizeKey.legal);
    expect(back.orientation, PaperOrientation.landscape);
    expect(back.pages.single.rotation, 270);
  });

  test('expired premium counts as free, even offline', () {
    final json = {
      'id': 1,
      'name': 'Ana',
      'email': 'ana@example.com',
      'membership': {'plan': 'premium', 'period': 'monthly', 'expires_at': '2000-01-01T00:00:00Z'},
    };
    expect(ApiUser.fromJson(json).isPremium, isFalse);
    final active = {
      ...json,
      'membership': {'plan': 'premium', 'period': 'yearly', 'expires_at': '2999-01-01T00:00:00Z'},
    };
    expect(ApiUser.fromJson(active).isPremium, isTrue);
    expect(ApiUser.fromJson(ApiUser.fromJson(active).toJson()).isPremium, isTrue);
  });
}
