import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pointycastle/export.dart' show AESEngine, CBCBlockCipher, KeyParameter, ParametersWithIV;
import 'package:scandoc/models.dart';
import 'package:scandoc/services/aes.dart';
import 'package:scandoc/services/pdf_builder.dart';
import 'package:scandoc/services/pdf_password.dart';
import 'package:scandoc/services/stamps.dart';

/// Letters that are half as wide as high.
double _measure(StampFont font, String text) => text.length * 0.5;

List<PlacedStamp> _place(Stamps stamps, {double width = 595, double height = 842, int page = 0, int pages = 1}) =>
    placeStamps(stamps, page: page, pages: pages, width: width, height: height, measure: _measure);

/// The corners of a placed text.
List<(double, double)> _corners(PlacedStamp s) {
  final w = _measure(s.look.font, s.text) * s.size / 2, h = s.size / 2;
  return [
    for (final (x, y) in [(-w, -h), (w, -h), (w, h), (-w, h)])
      (s.x + x * math.cos(s.angle) - y * math.sin(s.angle), s.y + x * math.sin(s.angle) + y * math.cos(s.angle)),
  ];
}

void main() {
  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('scandoc_stamps');
    await Directory('${root.path}/pages').create();
    final page = img.Image(width: 300, height: 424)..clear(img.ColorRgb8(250, 244, 230));
    await File('${root.path}/pages/a.jpg').writeAsBytes(img.encodeJpg(page));
    await File('${root.path}/pages/a.png').writeAsBytes(img.encodePng(page));
  });
  tearDownAll(() => root.delete(recursive: true));

  final fonts = {for (final f in StampFont.values) f: ByteData.sublistView(File(f.asset).readAsBytesSync())};
  ScanDocument doc(Stamps stamps, {PageSizeKey size = PageSizeKey.a4, String file = 'a.jpg', int pages = 3}) =>
      ScanDocument(
        id: 'd',
        name: 'Año (final)',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pageSize: size,
        stamps: stamps,
        pages: [
          for (var i = 0; i < pages; i++) ScanPage(id: 'p$i', file: 'pages/$file', width: 300, height: 424, rotation: i * 90),
        ],
      );

  /// Writes a PDF, and keeps a copy to look at at SCANDOC_PDF_OUT.
  Future<Uint8List> build(ScanDocument doc, String name, {String? password, bool watermark = false}) async {
    final path = '${root.path}/$name.pdf';
    await writePdfHere([(doc: doc, watermark: watermark)], root.path, path, stampFonts: fonts, password: password);
    final bytes = await File(path).readAsBytes();
    final out = Platform.environment['SCANDOC_PDF_OUT'];
    if (out != null) await File('$out.$name.pdf').writeAsBytes(bytes);
    return bytes;
  }

  test('a watermark that is not repeated always stays on the paper', () {
    const words = ['A', 'COPY', 'FOR ID VERIFICATION ONLY - DO NOT USE FOR ANYTHING ELSE 2026'];
    for (final direction in WatermarkDirection.values) {
      for (final amount in [WatermarkAmount.once, WatermarkAmount.three]) {
        for (final (w, h) in const [(595.0, 842.0), (842.0, 595.0), (153.0, 242.0), (595.0, 3000.0)]) {
          for (final text in words) {
            final mark = OwnWatermark(
              text: text,
              direction: direction,
              amount: amount,
              look: const StampLook(size: 120, opacity: 30),
            );
            final placed = _place(Stamps(watermark: mark), width: w, height: h);
            expect(placed, hasLength(amount == WatermarkAmount.once ? 1 : 3));
            for (final (x, y) in placed.expand(_corners)) {
              expect(x, inInclusiveRange(0, w), reason: '$text $direction $amount $w');
              expect(y, inInclusiveRange(0, h), reason: '$text $direction $amount $h');
            }
          }
        }
      }
    }
  });

  test('a short watermark has the chosen size, and a filled page has no gaps', () {
    const mark = OwnWatermark(text: 'COPY', look: StampLook(size: 40, opacity: 30));
    expect(_place(const Stamps(watermark: mark)).single.size, 40);

    for (final direction in WatermarkDirection.values) {
      final many = _place(Stamps(watermark: mark.copyWith(amount: WatermarkAmount.everywhere, direction: direction)));
      expect(many.length, inInclusiveRange(15, 80));
      // Every spot on the paper has a text nearby.
      for (var x = 0.0; x <= 595; x += 85) {
        for (var y = 0.0; y <= 842; y += 105) {
          final nearest = many.map((s) => math.sqrt(math.pow(s.x - x, 2) + math.pow(s.y - y, 2))).reduce(math.min);
          expect(nearest, lessThan(130), reason: '$direction at $x, $y');
        }
      }
    }
  });

  test('page numbers count, sit where they should, and can look like the watermark', () {
    const numbers = PageNumbers(style: NumberStyle.pageOf, first: 5, place: NumberPlace.topRight);
    final placed = _place(const Stamps(numbers: numbers), page: 2, pages: 4).single;
    expect(placed.text, 'Page 7 of 8');
    expect(placed.x, greaterThan(400));
    expect(placed.y, lessThan(60));
    expect([for (final s in NumberStyle.values) s.write(3, 9)], ['3', 'Page 3', '3 of 9', 'Page 3 of 9']);

    const mark = OwnWatermark(text: 'COPY', look: StampLook(font: StampFont.poster, size: 90, opacity: 20, color: 1));
    final same = numberLook(numbers.copyWith(likeWatermark: true), mark);
    expect((same.font, same.opacity, same.color, same.size), (StampFont.poster, 20, 1, numbers.look.size));
    // Without a watermark there is nothing to follow.
    expect(numberLook(numbers.copyWith(likeWatermark: true), null), numbers.look);
  });

  test('they are kept with the document', () {
    const stamps = Stamps(
      watermark: OwnWatermark(
        text: 'Kopya ñ',
        direction: WatermarkDirection.vertical,
        amount: WatermarkAmount.three,
        look: StampLook(font: StampFont.handwritten, size: 33, opacity: 45, color: 0xFFB91C1C),
      ),
      numbers: PageNumbers(style: NumberStyle.numberOf, place: NumberPlace.bottomLeft, first: 12, likeWatermark: true),
    );
    final saved = jsonEncode(doc(stamps).toJson());
    final back = ScanDocument.fromJson(jsonDecode(saved) as Map<String, dynamic>);
    expect(jsonEncode(back.toJson()), saved);
    expect(back.stamps.watermark!.look.font, StampFont.handwritten);
    expect(back.copyWith(name: 'x').stamps.numbers!.first, 12);
    expect(back.withPages(const []).stamps.isNone, isFalse);
    expect(doc(const Stamps()).toJson().containsKey('stamps'), isFalse);
  });

  test('every font can write what people may type', () {
    for (final MapEntry(key: font, value: data) in fonts.entries) {
      final parsed = TtfParser(data);
      for (var c = 0x20; c < 0x2200; c++) {
        if (!stampCharacters.hasMatch(String.fromCharCode(c))) continue;
        expect(parsed.charToGlyphIndexMap.containsKey(c), isTrue, reason: '${font.name} lacks ${c.toRadixString(16)}');
      }
    }
  });

  test('the PDF has the watermark and numbers in every font', () async {
    for (final font in StampFont.values) {
      final direction = WatermarkDirection.values[font.index % 4];
      final amount = WatermarkAmount.values[font.index % 3];
      final stamps = Stamps(
        watermark: OwnWatermark(
          text: 'Kopya ñ “x”',
          direction: direction,
          amount: amount,
          look: StampLook(font: font, size: 60, opacity: 30, color: 0xFFB91C1C),
        ),
        numbers: PageNumbers(style: NumberStyle.pageOf, place: NumberPlace.values[font.index], first: 3),
      );
      final text = latin1.decode(await build(doc(stamps), 'stamps-${font.name}', watermark: true));
      expect(text, contains('/ca 0.3'));
      expect(text, contains('/FontFile2'));
    }
    expect(latin1.decode(await build(doc(const Stamps()), 'plain')), isNot(contains('/FontFile2')));
  });

  test('a password hides everything in the PDF', () async {
    const stamps = Stamps(watermark: OwnWatermark(text: 'SECRET'));
    for (final file in ['a.jpg', 'a.png']) {
      final bytes = await build(doc(stamps, file: file), 'locked-$file', password: r'Tama! (na) \ 1');
      final text = latin1.decode(bytes);
      expect(text, contains('/CFM/AESV3'));
      expect(text, isNot(contains('final')), reason: 'the name of the document');
      expect(text, isNot(contains('JFIF')), reason: 'the page image');
    }
    final page = File('${root.path}/pages/a.jpg').readAsBytesSync();
    expect(PdfPassword.lengthOf(page.length) % 16, 0);
  });

  test('our AES gives the same as the standard and as another package', () {
    Uint8List hex(String s) =>
        Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
    // The examples in FIPS 197, appendix C.
    final text = hex('00112233445566778899aabbccddeeff');
    final key = Uint8List.fromList(List.generate(32, (i) => i));
    expect(aesCbc(Uint8List.sublistView(key, 0, 16), Uint8List(16), text), hex('69c4e0d86a7b0430d8cdb78070b4c55a'));
    expect(aesCbc(key, Uint8List(16), text), hex('8ea2b7ca516745bfeafc49904b496089'));

    final random = math.Random(7);
    Uint8List bytes(int n) => Uint8List.fromList(List.generate(n, (_) => random.nextInt(256)));
    for (var i = 0; i < 60; i++) {
      final key = bytes(i.isEven ? 16 : 32), iv = bytes(16), data = bytes(16 * (1 + i));
      final other = CBCBlockCipher(AESEngine())..init(true, ParametersWithIV(KeyParameter(key), iv));
      final expected = Uint8List(data.length);
      for (var at = 0; at < data.length; at += 16) {
        other.processBlock(data, at, expected, at);
      }
      expect(aesCbc(key, iv, data), expected);
    }
    expect(() => aesCbc(key, Uint8List(16), Uint8List(15)), throwsArgumentError);
  });

  test('a PDF password has a sensible length', () {
    for (final bad in ['', 'x' * 128]) {
      expect(() => PdfPassword(PdfDocument(), bad), throwsArgumentError);
    }
  });
}
