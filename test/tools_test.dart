import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:scandoc/config.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/document_screen.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/screens/id_photo_screen.dart';
import 'package:scandoc/screens/page_editor_screen.dart';
import 'package:scandoc/screens/signature_screen.dart';
import 'package:scandoc/screens/stamp_screen.dart';
import 'package:scandoc/screens/translate_screen.dart';
import 'package:scandoc/services/ads.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/exporter.dart';
import 'package:scandoc/services/id_photo.dart';
import 'package:scandoc/services/marks.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/services/translator.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ink_test.dart' show handSigned;

/// The tools that came with version 0.5: watermark and page numbers, a PDF with
/// a password, translating and ID photos. With SCANDOC_SHOTS set to a folder,
/// every screen is also saved there as a picture.
void main() {
  final shots = Platform.environment['SCANDOC_SHOTS'];
  late Directory root;
  late DocumentsStore store;
  final screen = GlobalKey();

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('scandoc_tools');
    await Directory('${root.path}/pages').create();
    final page = img.Image(width: 595, height: 842)..clear(img.ColorRgb8(255, 255, 255));
    for (var y = 90; y < 760; y += 26) {
      img.fillRect(page, x1: 70, y1: y, x2: y % 4 == 0 ? 420 : 520, y2: y + 9, color: img.ColorRgb8(70, 80, 100));
    }
    for (final name in ['a', 'b']) {
      await File('${root.path}/pages/$name.jpg').writeAsBytes(img.encodeJpg(page));
    }
    await File('${root.path}/pages/a.jpg.text.json').writeAsString(jsonEncode([
      ['Good morning, everyone. The meeting', 70, 90, 520, 90, 70, 105],
      ['starts at nine.', 70, 112, 240, 112, 70, 127],
      ['Bring your ID.', 70, 200, 240, 200, 70, 215],
    ]));
    if (shots == null) return;
    final sdk = Platform.environment['FLUTTER_ROOT']!;
    for (final (family, file) in [
      ('MaterialIcons', '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'),
      ('Figtree', 'assets/fonts/Figtree.ttf'),
      for (final f in StampFont.values) (f.family, f.asset),
    ]) {
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(file).readAsBytesSync())))).load();
    }
  });
  tearDownAll(() {
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps images that are still loading locked; it's a temp folder.
    }
  });

  Future<void> shoot(WidgetTester tester, String name) async {
    if (shots == null) return;
    // Page images load from real files, outside of the test's own clock.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.runAsync(() async {
      final image = await (screen.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1.5);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  Future<void> pump(WidgetTester tester, Widget home, {Size size = const Size(360, 780), Stamps? stamps, ThemeData? theme}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime(2026);
    store = DocumentsStore(_QuietStorage(root), [
      ScanDocument(
        id: 'd',
        name: 'Thesis',
        createdAt: now,
        updatedAt: now,
        pageSize: PageSizeKey.a4,
        stamps: stamps ?? const Stamps(),
        pages: [for (final n in ['a', 'b']) ScanPage(id: n, file: 'pages/$n.jpg', width: 595, height: 842)],
      ),
    ]);
    await tester.pumpWidget(RepaintBoundary(
      key: screen,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
          ChangeNotifierProvider(create: (c) => NewsStore(c.read<MembershipStore>(), prefs)),
        ],
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: theme ?? lightTheme, home: home),
      ),
    ));
    await tester.pump();
  }

  /// Scrolls until all of it can be tapped.
  Future<void> reveal(WidgetTester tester, Finder what) async {
    await tester.dragUntilVisible(what, find.byType(ListView), const Offset(0, -60));
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
  }

  ScanDocument saved() => ScanDocument.fromJson(jsonDecode(jsonEncode(store.byId('d')!.toJson())) as Map<String, dynamic>);

  group('watermark and page numbers', () {
    testWidgets('are free, and are set for the whole document', (tester) async {
      await pump(tester, const DocumentScreen(docId: 'd'));
      await shoot(tester, 'document');
      await tester.dragUntilVisible(
        find.text('Watermark and page numbers'),
        find.byType(CustomScrollView),
        const Offset(0, -150),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -120));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Watermark and page numbers'));
      await tester.pumpAndSettle();
      expect(find.text('Premium feature'), findsNothing);

      // It starts with a watermark, so there is something to see.
      await shoot(tester, 'watermark');
      await tester.enterText(find.byType(TextField), 'For Ana ₱ only 😀');
      await tester.pumpAndSettle();
      expect(find.text('For Ana  only '), findsOneWidget, reason: 'only what every font can write');
      for (final choice in [
        find.text('Horizontal'),
        find.text('Fill the page'),
        find.text('Book'),
        find.bySemanticsLabel('Red'),
      ]) {
        await reveal(tester, choice);
        await tester.tap(choice);
      }
      await tester.pumpAndSettle();
      await shoot(tester, 'watermark-look');

      await tester.tap(find.text('Page numbers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show page numbers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Page 1 of 2'));
      await reveal(tester, find.byType(TextField));
      await tester.enterText(find.byType(TextField), '5');
      await reveal(tester, find.text('Same look as the watermark'));
      await tester.tap(find.text('Same look as the watermark'));
      await tester.pumpAndSettle();
      await shoot(tester, 'numbers');
      expect(find.text('Font'), findsNothing, reason: 'the watermark decides');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final stamps = saved().stamps;
      final mark = stamps.watermark!, numbers = stamps.numbers!;
      expect(mark.text, 'For Ana  only');
      expect((mark.direction, mark.amount), (WatermarkDirection.horizontal, WatermarkAmount.everywhere));
      expect((mark.look.font, mark.look.color), (StampFont.serif, 0xFFB91C1C));
      expect(mark.look.size, 36, reason: 'smaller, so it fits many times');
      expect((numbers.style, numbers.first, numbers.likeWatermark), (NumberStyle.pageOf, 5, true));
      expect(find.text('“For Ana  only”, page numbers'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
      await shoot(tester, 'document-stamped');
    });

    testWidgets('are not lost by accident, and can be taken off', (tester) async {
      await pump(tester, const DocumentScreen(docId: 'd'), stamps: const Stamps(watermark: OwnWatermark(text: 'COPY')));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      Future<void> open() async {
        navigator.push(MaterialPageRoute<void>(builder: (_) => const StampScreen(docIds: ['d'])));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Show a watermark'));
        await tester.pumpAndSettle();
      }

      await open();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Leave without saving?'), findsOneWidget);
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(find.byType(StampScreen), findsNothing);
      expect(store.byId('d')!.stamps.watermark!.text, 'COPY');

      await open();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.byId('d')!.stamps.isNone, isTrue);
    });

    testWidgets('fits a small phone with the keyboard open', (tester) async {
      await pump(tester, const StampScreen(docIds: ['d']), size: const Size(320, 560));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('are also on shared pictures', (tester) async {
      await pump(
        tester,
        const SizedBox(),
        stamps: const Stamps(watermark: OwnWatermark(text: 'X', look: StampLook(size: 150, opacity: 100, color: 0xFFFF0000))),
      );
      final doc = store.byId('d')!.withPages([store.byId('d')!.pages.first.copyWith(rotation: 90)]);
      await tester.runAsync(() async {
        final jpeg = await picture(doc, doc.pages.first, store.storage);
        final image = img.decodeJpg(jpeg)!;
        expect((image.width, image.height), (842, 595));
        final middle = image.getPixel(421, 297);
        // The test font draws a solid box.
        expect((middle.r > 200, middle.g < 60), (true, true));
        final plain = img.decodeJpg(await picture(doc.copyWith(stamps: const Stamps()), doc.pages.first, store.storage))!;
        expect((plain.width, plain.height), (842, 595));
      });
    });
  });

  group('the signing screen', () {
    for (final (name, size) in [
      ('phone', const Size(360, 780)),
      ('small-phone', const Size(320, 568)),
      ('phone-sideways', const Size(780, 360)),
      ('small-phone-sideways', const Size(568, 320)),
      ('tablet', const Size(800, 1280)),
      ('tablet-sideways', const Size(1280, 800)),
    ]) {
      testWidgets('has room to sign on a $name', (tester) async {
        await pump(tester, const SignatureScreen(), size: size);
        await shoot(tester, 'sign-$name-empty');
        final pad = tester.getRect(find.byKey(const ValueKey('pad')));
        expect(pad.width, greaterThan(size.width * 0.85));
        expect(pad.height, greaterThan(size.height * 0.24));
        final unit = pad.width / 3.1;
        final hand = handSigned();
        for (final stroke in hand.strokes) {
          Offset at(int i) => pad.topLeft + Offset(stroke[i * 2] * unit + 12, stroke[i * 2 + 1] * unit + pad.height * 0.1);
          final finger = await tester.startGesture(at(0));
          for (var i = 1; i < stroke.length ~/ 2; i++) {
            await finger.moveTo(at(i), timeStamp: Duration(milliseconds: i * 6));
          }
          await finger.up();
        }
        await tester.tap(find.bySemanticsLabel('Blue'));
        await tester.pump();
        await shoot(tester, 'sign-$name');
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('a signed page is compared with its original', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'), size: const Size(360, 780));
    final signature = trimSignature(handSigned(color: 0xFF1D4ED8))!;
    unawaited(store.editPages(
      'd',
      ['a'],
      (p) => p.edits.withFilter(PageFilter.blackWhite).withMarks([
        Mark(
          type: MarkType.signature,
          color: signature.color,
          size: 0.4,
          strokes: signature.strokes,
          ink: signature.ink,
          x: 0.6,
          y: 0.85,
        ),
      ]),
    ));
    Future<void> until(Finder what) async {
      for (var i = 0; i < 150 && what.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(what, findsOneWidget);
    }

    await until(find.text('Compare'));
    await shoot(tester, 'compare-button');
    await tester.tap(find.text('Compare'));
    await until(find.byKey(const ValueKey('compare')));
    await shoot(tester, 'compare-slide');
    await tester.tap(find.text('Side by side'));
    await tester.pump();
    await shoot(tester, 'compare-both');
    await tester.tap(find.text('Changes'));
    await until(find.textContaining('of the page changed'));
    await shoot(tester, 'compare-changes');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a PDF password is typed twice and is free', (tester) async {
    await pump(tester, const DocumentScreen(docId: 'd'));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PDF with a password'));
    await tester.pumpAndSettle();
    TextButton button(String text) => tester.widget(find.widgetWithText(TextButton, text));
    final boxes = find.byType(TextFormField);
    await tester.enterText(boxes.first, 'lihim ñ1');
    await tester.enterText(boxes.last, 'lihim 2');
    await tester.pumpAndSettle();
    expect(button('Save').onPressed, isNull);
    expect(find.text('This is not the same password.'), findsOneWidget);
    await tester.enterText(boxes.last, 'lihim 1');
    await tester.pumpAndSettle();
    expect(button('Save').onPressed, isNotNull, reason: 'the ñ can’t be typed');
    await shoot(tester, 'password');
  });

  group('translate', () {
    const channel = MethodChannel('google_mlkit_on_device_translator');
    var downloaded = <String>{};
    final asked = <Map<Object?, Object?>>[];

    void answer(WidgetTester tester) {
      downloaded = {'en'};
      asked.clear();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final a = call.arguments as Map<Object?, Object?>;
        switch (call.method) {
          case 'nlp#manageLanguageModelModels':
            return a['task'] == 'check' ? downloaded.contains(a['model']) : 'success';
          case 'nlp#startLanguageTranslator':
            asked.add(a);
            return 'Magandang umaga: ${a['text']}';
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    }

    testWidgets('needs Premium, or an ad for this document', (tester) async {
      await pump(tester, const DocumentScreen(docId: 'd'));
      Future<void> choose() async {
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Translate'));
        // The page is being read, so its progress circle keeps turning.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      await choose();
      expect(find.byType(TranslateScreen), findsNothing);
      RewardedAds.player = () async => true;
      await tester.tap(find.text('Watch a short ad'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(TranslateScreen), findsOneWidget);
      expect(saved().translateUnlocked, isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await choose();
      expect(find.byType(TranslateScreen), findsOneWidget, reason: 'one ad is enough for this document');
    }, skip: freeForAll);

    testWidgets('translates paragraphs, with Google’s badge beside them', (tester) async {
      answer(tester);
      await pump(tester, const TranslateScreen(docId: 'd'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(find.textContaining('The meeting starts at nine.'), findsOneWidget);

      // Filipino is not on the phone yet.
      await tester.tap(find.text('Translate with Google'));
      await tester.pumpAndSettle();
      expect(find.text('Download Filipino?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(asked, isEmpty);

      downloaded.add('tl');
      await tester.tap(find.text('Translate with Google'));
      await tester.pumpAndSettle();
      expect([for (final a in asked) (a['source'], a['target'])], [('en', 'tl'), ('en', 'tl')]);
      expect(asked.last['text'], 'Bring your ID.');
      expect(find.bySemanticsLabel('Powered by Google Translate'), findsOneWidget);
      await shoot(tester, 'translate');
      expect(find.textContaining('GOOGLE DISCLAIMS ALL WARRANTIES', skipOffstage: false), findsOneWidget);

      // Another language needs another translation.
      await tester.tap(find.byTooltip('Swap languages'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Powered by Google Translate'), findsNothing);
    });

    test('offers only languages the app can read, and names them', () {
      expect(translateLanguages.take(2).map(languageName), ['English', 'Filipino']);
      expect(translateLanguages.toSet(), TranslateLanguage.values.toSet());
      expect(readableLanguages, contains(TranslateLanguage.spanish));
      expect(readableLanguages, isNot(contains(TranslateLanguage.japanese)));
    });
  });

  group('ID photos', () {
    test('fill the paper, inside its margins and without overlapping', () {
      const most = {
        (PhotoSize.oneInch, PhotoPaper.photo): 24,
        (PhotoSize.twoInch, PhotoPaper.photo): 6,
        (PhotoSize.passport, PhotoPaper.photo): 8,
        (PhotoSize.both, PhotoPaper.photo): 2,
        (PhotoSize.twoInch, PhotoPaper.a4): 15,
      };
      most.forEach((what, n) => expect(mostCopies(what.$1, what.$2), n, reason: '$what'));
      for (final size in PhotoSize.values) {
        for (final paper in PhotoPaper.values) {
          final n = mostCopies(size, paper);
          expect(layoutPhotos(size, paper, n + 1), isNull);
          final sheet = layoutPhotos(size, paper, n)!;
          expect(sheet.photos, hasLength(n * size.pieces.length));
          final room = (Offset.zero & sheet.paper).deflate(paper.margin - 0.1);
          for (final (i, photo) in sheet.photos.indexed) {
            expect(room.contains(photo.topLeft) && room.contains(photo.bottomRight - const Offset(0.1, 0.1)), isTrue);
            for (final other in sheet.photos.skip(i + 1)) {
              expect(photo.deflate(0.1).overlaps(other), isFalse, reason: '$size $paper');
            }
          }
        }
      }
    });

    test('a photo without a person is refused, and unsure edges are soft', () {
      expect(maskAlpha(List.filled(1000, 0.2)), isNull);
      final alpha = maskAlpha([...List.filled(500, 0.0), ...List.filled(500, 1.0), 0.55])!;
      expect((alpha[0], alpha[500 * 4], alpha[1000 * 4]), (0, 255, 128));
    });

    test('an edge keeps nothing of the old background', () async {
      // Someone in dark blue in front of a light green wall, and a tool that is
      // less and less sure around the real edge, like Google's.
      const side = 400, edge = side ~/ 2;
      final picture = img.Image(width: side, height: side)..clear(img.ColorRgb8(120, 220, 130));
      img.fillRect(picture, x1: 0, y1: 0, x2: edge - 1, y2: side, color: img.ColorRgb8(30, 40, 110));
      final photo = await openPhoto(img.encodePng(picture));
      final person = (await cutOut(
        photo,
        [for (var y = 0; y < side; y++) for (var x = 0; x < side; x++) (0.5 + (edge - x - 0.5) / 8).clamp(0.0, 1.0)],
        side,
        side,
      ))!;
      final pixels = (await person.toByteData())!;
      var soft = 0;
      for (var x = 0; x < side; x++) {
        final at = (edge * side + x) * 4;
        final alpha = pixels.getUint8(at + 3);
        if (alpha < 16) continue;
        if (alpha < 240) soft++;
        // The colors are kept mixed with how visible they are.
        final green = pixels.getUint8(at + 1) * 255 / alpha;
        expect(green, lessThan(90), reason: 'pixel $x, visible for $alpha');
      }
      expect(soft, greaterThan(1));
      expect(pixels.getUint8((edge * side + edge + 10) * 4 + 3), 0);
    });

    testWidgets('need Premium', (tester) async {
      await pump(tester, const HomeScreen());
      await shoot(tester, 'home');
      await tester.tap(find.text('ID photo'));
      await tester.pumpAndSettle();
      expect(find.text('Premium feature'), findsOneWidget);
    }, skip: freeForAll);

    testWidgets('make a document in the size of the paper', (tester) async {
      final photo = (await tester.runAsync(() async {
        // A face with hair on a green wall, a bit off the middle.
        final picture = img.Image(width: 900, height: 1200)..clear(img.ColorRgb8(120, 170, 130));
        img.fillCircle(picture, x: 430, y: 420, radius: 230, color: img.ColorRgb8(50, 35, 30));
        img.fillCircle(picture, x: 430, y: 450, radius: 185, color: img.ColorRgb8(224, 172, 136));
        img.fillRect(picture, x1: 160, y1: 700, x2: 700, y2: 1200, color: img.ColorRgb8(40, 60, 120));
        return openPhoto(img.encodePng(picture), longest: 600);
      }))!;
      expect((photo.width, photo.height), (450, 600));
      String? made;
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => made = await Navigator.of(context)
                .push(MaterialPageRoute<String>(builder: (_) => IdPhotoScreen(photo: photo))),
            child: const Text('Go'),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      await shoot(tester, 'id-photo');
      double top() => tester.getTopLeft(find.byType(RawImage).first).dy;
      final before = top();
      await tester.drag(find.byType(InteractiveViewer), const Offset(0, -45));
      await tester.pumpAndSettle();
      expect(top(), lessThan(before - 5), reason: 'dragging moves the photo, not the page');
      await tester.tap(find.text('Passport'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('2 × 2 and 1 × 1'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      await shoot(tester, 'id-photo-more');
      // Its picture is made outside of the test's own clock.
      await tester.tap(find.text('Make the sheet'));
      for (var i = 0; i < 100 && made == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      final doc = store.byId(made!)!;
      expect(doc.pageSize, PageSizeKey.photo4x6);
      expect((doc.pages.single.width, doc.pages.single.height), (1200, 1800));
      final file = store.storage.resolve(doc.pages.single.file);
      if (shots != null) file.copySync('$shots/sheet.jpg');
    });
  });
}

/// Page images are real files, but the list of documents isn't saved.
class _QuietStorage extends Storage {
  _QuietStorage(super.root);

  @override
  Future<void> saveDocuments(List<ScanDocument> docs) async {}
}
