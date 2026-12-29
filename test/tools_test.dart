import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show Float32List;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:scandoc/config.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/cut_out_screen.dart';
import 'package:scandoc/screens/document_screen.dart';
import 'package:scandoc/screens/face_camera_screen.dart';
import 'package:scandoc/screens/face_check_screen.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/screens/id_photo_screen.dart';
import 'package:scandoc/screens/markup_screen.dart';
import 'package:scandoc/screens/page_editor_screen.dart';
import 'package:scandoc/screens/signature_screen.dart';
import 'package:scandoc/screens/stamp_screen.dart';
import 'package:scandoc/screens/translate_screen.dart';
import 'package:scandoc/services/ads.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/attachments.dart';
import 'package:scandoc/services/cut_out.dart';
import 'package:scandoc/services/exporter.dart';
import 'package:scandoc/services/face.dart';
import 'package:scandoc/services/face_camera.dart';
import 'package:scandoc/services/hand_cut.dart';
import 'package:scandoc/services/id_photo.dart';
import 'package:scandoc/services/image_ops.dart' show Pixels, composeCard;
import 'package:scandoc/services/marks.dart';
import 'package:scandoc/services/matte.dart';
import 'package:scandoc/services/pixels.dart';
import 'package:scandoc/services/scanner.dart' show CameraDeniedException;
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/services/translator.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/id_photo_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/theme.dart';
import 'package:scandoc/widgets/common.dart' show LabeledSlider;
import 'package:scandoc/widgets/id_photo_tile.dart';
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

  Future<void> pump(WidgetTester tester, Widget home, {
    Size size = const Size(360, 780),
    Stamps? stamps,
    ThemeData? theme,
    bool premium = false,
  }) async {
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
          ChangeNotifierProvider(
            create: (_) => MembershipStore(
              Api(),
              prefs,
              null,
              premium
                  ? ApiUser(id: 1, name: 'Ana', email: 'ana@example.com', plan: 'premium', period: 'permanent')
                  : null,
              null,
            ),
          ),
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
      await tester.ensureVisible(find.text('Watermark and page numbers'));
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

    test('an edge keeps nothing of the old background', () {
      // Someone in dark blue in front of a light green wall. The model looks at a
      // picture of half the size, and isn't sure right at the edge.
      const side = 400, edge = side ~/ 2, small = side ~/ 2;
      final photo = Uint8List(side * side * 4);
      for (var i = 0; i < side * side; i++) {
        photo.setAll(i * 4, i % side < edge ? const [30, 40, 110, 255] : const [120, 220, 130, 255]);
      }
      final person = cutPerson(
        photo,
        side,
        side,
        [for (var y = 0; y < small; y++) for (var x = 0; x < small; x++) (0.5 + (small / 2 - x - 0.5) / 3).clamp(0.0, 1.0)],
        small,
        small,
      )!;
      for (var x = 0; x < side; x++) {
        final at = (edge * side + x) * 4, alpha = person.rgba[at + 3];
        // The photo shows the edge better than the model does.
        expect(alpha, x < edge ? greaterThan(240) : lessThan(10), reason: 'pixel $x');
        if (alpha > 0) expect(person.rgba[at + 1], lessThan(60), reason: 'pixel $x, visible for $alpha');
      }
    });

    test('keep single hairs, and refuse a photo without a person', () {
      const side = 400, small = side ~/ 2;
      final photo = Uint8List(side * side * 4);
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          // Below 200 is hair, and some hairs of two pixels stick out.
          final hair = y >= 200 || y >= 170 && x % 16 < 2;
          photo.setAll((y * side + x) * 4, hair ? const [40, 30, 28, 255] : const [205, 205, 200, 255]);
        }
      }
      final person = cutPerson(
        photo,
        side,
        side,
        [
          for (var y = 0; y < small; y++)
            for (var x = 0; x < small; x++) y >= 100 ? 1.0 : y < 85 ? 0.0 : x % 8 == 0 ? 0.8 : 0.1,
        ],
        small,
        small,
      )!;
      int alpha(int x, int y) => person.rgba[(y * side + x) * 4 + 3];
      expect(alpha(160, 185), greaterThan(200));
      expect(alpha(168, 185), lessThan(20));
      expect(cutPerson(photo, side, side, List.filled(small * small, 0.2), small, small), isNull);
    });

    test('other clothes go below the head, and long hair stays', () {
      // A head of 200 pixels in a red shirt, with hair beside the neck.
      const width = 400, height = 500, chin = 260;
      (List<int>, Part) what(int x, int y) {
        final side = (x - 200).abs();
        return switch (0) {
          _ when y < 60 => (const [0, 0, 0, 0], Part.behind),
          _ when y < 90 && side < 70 => (const [40, 30, 28, 255], Part.hair),
          _ when side >= 62 && side < 90 && y < 330 => (const [40, 30, 28, 255], Part.hair),
          _ when y < 310 && side < 62 => (const [205, 155, 125, 255], y < chin ? Part.face : Part.body),
          _ when y >= 310 => (const [200, 30, 40, 255], Part.clothes),
          _ => (const [0, 0, 0, 0], Part.behind),
        };
      }

      final rgba = Uint8List(width * height * 4);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          rgba.setAll((y * width + x) * 4, what(x, y).$1);
        }
      }
      // What the model says about a square of 500 pixels around the head.
      const side = 200, left = -50, top = -10;
      final sure = Float32List(side * side * Part.values.length);
      for (var i = 0; i < side * side; i++) {
        final (_, part) = what((left + i % side * 2.5).round(), (top + i ~/ side * 2.5).round());
        sure[i * Part.values.length + part.index] = 1;
      }
      final (head, body) = keepHead(
        (rgba: rgba, width: width, height: height),
        (chinX: 200, chinY: 260, size: 200, lean: 0),
        (sure: sure, side: side, left: left.toDouble(), top: top.toDouble(), size: 500),
      );
      List<int> at(int x, int y) => head.rgba.sublist((y * width + x) * 4, (y * width + x) * 4 + 4);
      expect(at(200, 200), [205, 155, 125, 255], reason: 'the face');
      expect(at(200 + 75, chin + 40), [40, 30, 28, 255], reason: 'the hair');
      for (final y in [chin + 51, chin + 70]) {
        final [r, g, b, a] = at(200, y);
        expect(a, 255);
        expect((r - 205).abs() + (g - 155).abs() + (b - 125).abs(), lessThan(40), reason: 'skin instead of the shirt');
      }
      expect(at(350, 400)[3], 0, reason: 'the shoulder');

      // The clothes follow from how wide the person is.
      expect(body.neck, closeTo(0.62, 0.03));
      expect(body.neckline, closeTo(0.25, 0.03));
      final small = fitFor((neck: 0.4, shoulders: 1.5, neckline: 0.2)), large = fitFor((neck: 0.5, shoulders: 2.1, neckline: 0.2));
      expect(small.size, lessThan(large.size));
      expect(small.size * small.wide, lessThan(large.size * large.wide));
    });

    test('the models get the photo in a size they know', () {
      expect(personSize(1350, 1800), (512, 672));
      expect(personSize(1800, 1350), (672, 512));
      final (width, height) = personSize(600, 1800);
      expect((width % 32, height % 32, height), (0, 0, 896));
      // Read-only, as the answer of a model is on a phone.
      final shares = asShares(Float32List.fromList([0, 0, 1000, -5, 1000, -1000]).asUnmodifiableView(), 3);
      expect(shares.sublist(0, 3), [0, 0, 1]);
      expect(shares[4], 1);
    });

    test('can be cut out by hand, and every change undone', () async {
      const side = 200;
      Future<ui.Image> square(int color, double from, double to) => drawPicture(
            side,
            side,
            (canvas, _) => canvas.drawRect(Rect.fromLTRB(from, from, to, to), Paint()..color = Color(color)),
          );
      final photo = await square(0xFF20A040, 0, 200), automatic = await square(0xFF2040A0, 60, 140);
      final cut = await HandCut.open(photo, automatic, automatic);
      Future<List<int>> at(int x, int y) async {
        final image = await cut.finish(), pixels = (await image.toByteData())!;
        image.dispose();
        return [for (var c = 0; c < 4; c++) pixels.getUint8((y * side + x) * 4 + c)];
      }

      Future<void> brush(CutTool tool, List<Offset> line, {double width = 30, double strength = 1}) {
        final stroke = CutStroke(tool, width: width, soft: 0, strength: strength);
        line.forEach(stroke.add);
        return cut.add(stroke);
      }

      expect(cut.isChanged, isFalse);
      expect(await at(100, 100), [0x20, 0x40, 0xA0, 255]);
      expect(await at(20, 20), [0, 0, 0, 0]);
      await brush(CutTool.erase, const [Offset(100, 100)]);
      expect((await at(100, 100))[3], 0);
      expect((await at(65, 65))[3], 255);
      await brush(CutTool.restore, const [Offset(10, 20), Offset(60, 20)]);
      expect(await at(30, 20), [0x20, 0xA0, 0x40, 255], reason: 'the photo itself comes back');
      await cut.undo();
      await cut.undo();
      expect((await at(100, 100))[3], 255);
      expect((await at(30, 20))[3], 0);
      expect(cut.canUndo, isFalse);
      await cut.redo();
      expect((await at(100, 100))[3], 0);
      await brush(CutTool.restore, const [Offset(100, 100)], strength: 0.5);
      expect((await at(100, 100))[3], closeTo(128, 3));
      expect(cut.canRedo, isFalse);

      // A spot that was left behind goes away with the smooth brush, the rest stays.
      await brush(CutTool.restore, const [Offset(170.5, 100.5)], width: 1);
      expect((await at(170, 100))[3], greaterThan(150));
      await cut.evens(true);
      await brush(CutTool.smooth, const [Offset(170, 90), Offset(170, 110)]);
      expect((await at(170, 100))[3], lessThan(30));
      await brush(CutTool.smooth, const [Offset(75, 75), Offset(75, 125)], width: 20);
      expect((await at(75, 100))[3], greaterThan(250));

      await cut.startAgain();
      expect((await at(100, 100))[3], 255);
      await cut.undo();
      expect((await at(100, 100))[3], closeTo(128, 3));
      cut.dispose();
      photo.dispose();
      automatic.dispose();
    });

    test('are only made of a good photo', () {
      const size = Size(1200, 1600);
      FaceShape face({double turned = 0, double? open = 0.95, double by = 1, Offset move = Offset.zero}) => FaceShape(
            box: Rect.fromLTRB(420, 520, 780, 930).shift(move),
            leftEye: const Offset(515, 670) + move,
            rightEye: const Offset(685, 670) + move,
            chin: const Offset(600, 930) + move,
            width: 345,
            turned: turned,
            eyesOpen: open,
          ).scaled(by);
      const light = (bright: 0.8, burnt: 0.0, uneven: 0.1, sharp: 0.05);
      List<String> wrong(List<FaceShape> faces, [FaceLight light = light]) =>
          [for (final c in checkPhoto(faces, light, size)) if (!c.good) c.title];
      expect(wrong([face()]), isEmpty);
      expect(wrong([]), ['No face found']);
      expect(wrong([face(), face()]), ['More than one face']);
      expect(wrong([face(turned: 25)]), ['Not looking straight']);
      expect(wrong([face(open: 0.1)]), ['Eyes closed']);
      expect(wrong([face(open: null)]), isEmpty);
      expect(wrong([face(by: 0.5)]), ['Too far away']);
      expect(wrong([face(move: const Offset(0, -480))]), ['Part of the head is missing']);
      expect(wrong([face()], (bright: 0.2, burnt: 0, uneven: 0.1, sharp: 0.05)), ['Too dark']);
      expect(wrong([face()], (bright: 0.8, burnt: 0, uneven: 0.6, sharp: 0.05)), ['One side is in the shade']);
      // Every tip is there when something is wrong.
      expect(checkPhoto([face(turned: 25)], light, size).where((c) => !c.good && c.tip.isEmpty), isEmpty);

      final place = face().place;
      expect((place.chinX, place.chinY, place.lean), (600, 930, 0));
      expect(place.size, closeTo(520, 6));
      final dark = Uint8List(100 * 100 * 4);
      for (var i = 0; i < 100 * 100; i++) {
        dark.setAll(i * 4, i % 100 < 50 ? const [60, 60, 60, 255] : const [180, 180, 180, 255]);
      }
      final read = readLight(dark, 100, 100, const Rect.fromLTWH(10, 10, 80, 80));
      expect(read.uneven, closeTo(0.67, 0.03));
      expect(read.bright, closeTo(0.7, 0.02));
    });

    test('the live camera asks for one thing at a time', () {
      const size = Size(480, 640);
      const light = (bright: 0.8, burnt: 0.0, uneven: 0.1, sharp: 0.05);
      // The head of this one is 280 high, with its chin at 395.
      FaceShape face({double by = 1, Offset move = Offset.zero, double turned = 0, double? open = 0.9}) {
        const chin = Offset(240, 395), eyes = Offset(240, 255);
        Offset at(Offset p) => chin + (p - chin) * by + move;
        return FaceShape(
          box: Rect.fromPoints(at(const Offset(145, 180)), at(const Offset(335, 395))),
          leftEye: at(eyes - const Offset(45, 0)),
          rightEye: at(eyes + const Offset(45, 0)),
          chin: at(chin),
          turned: turned,
          eyesOpen: open,
        );
      }

      FaceAdvice advise(List<FaceShape> faces, {FaceLight? light = light, FaceShape? before}) =>
          adviseFace(faces, light, size, before: before ?? faces.firstOrNull);
      expect(advise([]), FaceAdvice.nobody);
      expect(advise([face()]), FaceAdvice.good);
      expect(advise([face()], light: null), FaceAdvice.good);
      expect(advise([face(), face(by: 0.8)]), FaceAdvice.others);
      expect(advise([face(), face(by: 0.3)]), FaceAdvice.good, reason: 'someone far behind');
      expect(advise([face(by: 0.6)]), FaceAdvice.closer);
      expect(advise([face(by: 1.4)]), FaceAdvice.further);
      expect(advise([face(move: const Offset(90, 0))]), FaceAdvice.middle);
      expect(advise([face(move: const Offset(0, 90))]), FaceAdvice.middle);
      expect(advise([face()], light: (bright: 0.2, burnt: 0, uneven: 0, sharp: 0)), FaceAdvice.dark);
      expect(advise([face()], light: (bright: 1, burnt: 0.4, uneven: 0, sharp: 0)), FaceAdvice.bright);
      expect(advise([face()], light: (bright: 0.8, burnt: 0, uneven: 0.6, sharp: 0)), FaceAdvice.shade);
      expect(advise([face(turned: 30)]), FaceAdvice.straight);
      expect(advise([face(open: 0.1)]), FaceAdvice.eyes);
      expect(advise([face()], before: face(move: const Offset(30, 0))), FaceAdvice.still);
      expect(adviseFace([face()], light, size), FaceAdvice.still, reason: 'nothing to compare with yet');
      // What passes here also passes the check of the photo, which is larger.
      expect(checkPhoto([face().scaled(2.8)], light, size * 2.8).where((c) => !c.good), isEmpty);
      expect(checkPhoto([face(by: 0.85).scaled(2.8)], light, size * 2.8).where((c) => !c.good), isEmpty);
    });

    test('pictures of the camera are read upright', () {
      // A picture of 4 by 3 in which each pixel has its own number.
      final own = img.Image(width: 4, height: 3, numChannels: 1);
      for (final p in own) {
        p.r = p.y * 4 + p.x;
      }
      for (var turns = 0; turns < 4; turns++) {
        final upright = img.copyRotate(own, angle: turns * 90);
        for (final p in upright) {
          expect(uprightPixel(p.x, p.y, 4, 3, turns), p.r, reason: '$turns turns, ${p.x}, ${p.y}');
        }
      }
    });

    testWidgets('are taken by the camera itself when all is right', (tester) async {
      final camera = _FakeCamera();
      final opened = <bool>[];
      var refuse = true;
      Uint8List? photo;
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => photo = await Navigator.of(context).push(MaterialPageRoute<Uint8List>(
              builder: (_) => FaceCameraScreen(
                open: ({required front}) async {
                  opened.add(front);
                  if (refuse) throw CameraDeniedException();
                  return camera;
                },
              ),
            )),
            child: const Text('Go'),
          ),
        ),
      );
      Future<void> wait([int ms = 400]) async {
        for (var i = 0; i < ms ~/ 50; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.tap(find.text('Go'));
      await wait();
      // Refused two times, only the phone's settings help.
      expect(find.text('Allow the camera'), findsOneWidget);
      await shoot(tester, 'face-camera-denied');
      await tester.tap(find.text('Allow the camera'));
      await wait();
      expect(find.text('Open the settings'), findsOneWidget);
      expect(find.text('Choose a photo instead'), findsOneWidget);
      final asked = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('scandoc/device'), (call) async {
        asked.add(call.method);
        return true;
      });
      await tester.tap(find.text('Open the settings'));
      await wait();
      expect(asked, ['settings']);
      refuse = false;
      for (final state in ['inactive', 'hidden', 'paused', 'hidden', 'inactive', 'resumed']) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.values.byName(state));
      }
      await wait();
      expect(find.text('Put your face in the oval'), findsOneWidget);
      expect(opened, [true, true, true]);

      FaceSight sight({double turned = 0}) => (
            faces: [
              FaceShape(
                box: const Rect.fromLTRB(145, 180, 335, 395),
                leftEye: const Offset(195, 255),
                rightEye: const Offset(285, 255),
                chin: const Offset(240, 395),
                turned: turned,
              ),
            ],
            light: (bright: 0.8, burnt: 0, uneven: 0.1, sharp: 0.05),
            size: const Size(480, 640),
          );
      Future<void> see(FaceSight sight, int times) async {
        for (var i = 0; i < times; i++) {
          camera.sees!(sight);
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await see(sight(turned: 40), 4);
      expect(find.text('Look straight into the camera'), findsOneWidget);
      await shoot(tester, 'face-camera');
      await wait(1500);
      await see(sight(), 6);
      expect(find.text('Perfect! Hold still'), findsOneWidget);
      await shoot(tester, 'face-camera-good');
      // Looking away starts it again.
      await see(sight(turned: 40), 6);
      expect(camera.taken, 0);
      await see(sight(), 18);
      expect(camera.taken, 1);
      await wait();
      expect(photo, [1, 2, 3]);
      expect(camera.isClosed, isTrue);
    });

    testWidgets('can be taken with the button too, with either camera', (tester) async {
      final cameras = <_FakeCamera>[], sides = <bool>[];
      Uint8List? photo;
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => photo = await Navigator.of(context).push(MaterialPageRoute<Uint8List>(
              builder: (_) => FaceCameraScreen(
                open: ({required front}) async {
                  sides.add(front);
                  return (cameras..add(_FakeCamera())).last;
                },
              ),
            )),
            child: const Text('Go'),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Use the other camera'));
      await tester.pumpAndSettle();
      expect(sides, [true, false]);
      expect([for (final c in cameras) c.isClosed], [true, false]);
      // This phone can't look for faces.
      cameras.last.sees!(null);
      await tester.pumpAndSettle();
      expect(find.text('Tap the button to take the photo'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Take the photo'));
      await tester.pumpAndSettle();
      expect(photo, [1, 2, 3]);
    });

    test('are saved as JPG, PNG or PDF in their real size', () async {
      void paint(Canvas canvas, Rect place) => canvas.drawRect(place, Paint()..color = const Color(0xFF2060C0));
      final jpg = await singlePhoto(PhotoSize.twoInch, paint);
      expect(jpg.take(3), [0xFF, 0xD8, 0xFF]);
      // 300 dots per inch.
      expect(jpg.sublist(13, 18), [1, 1, 44, 1, 44]);
      final decoded = img.decodeJpg(jpg)!;
      expect((decoded.width, decoded.height), (600, 600));

      final png = await singlePhoto(PhotoSize.passport, paint, format: PhotoFormat.png);
      final picture = img.decodePng(png)!;
      expect((picture.width, picture.height, picture.numChannels), (600, 771, 3));
      expect(picture.getPixel(300, 300).b, 0xC0);

      final pdf = await singlePhoto(PhotoSize.twoInch, paint, format: PhotoFormat.pdf);
      final text = latin1.decode(pdf);
      expect(text, startsWith('%PDF'));
      expect(text, matches(RegExp(r'/MediaBox\s*\[\s*0 0 144 144\s*\]')));
    });

    test('scanned cards are found on their page', () {
      Pixels card(int r, int g, int b) {
        final image = img.Image(width: 856, height: 540, numChannels: 4)..clear(img.ColorRgba8(r, g, b, 255));
        // Most of a card can be white.
        img.fillRect(image, x1: 40, y1: 150, x2: 800, y2: 260, color: img.ColorRgba8(255, 255, 255, 255));
        return (rgba: image.buffer.asByteData(), width: 856, height: 540);
      }

      Pixels small(Uint8List page) {
        final image = img.copyResize(img.decodeJpg(page)!, width: 707).convert(numChannels: 4);
        return (rgba: image.buffer.asByteData(), width: image.width, height: image.height);
      }

      final both = findCards(small(composeCard([card(200, 220, 250), card(240, 235, 200)])));
      expect(both, hasLength(2));
      for (final place in both) {
        // 85.6 by 54 mm on A4.
        expect(place.width * 210, closeTo(85.6, 1));
        expect(place.height * 297, closeTo(54, 1));
      }
      expect(both.first.bottom, lessThan(both.last.top));
      expect(findCards(small(composeCard([card(200, 220, 250)]))), hasLength(1));
      final empty = img.Image(width: 300, height: 400, numChannels: 4)..clear(img.ColorRgba8(255, 255, 255, 255));
      expect(findCards((rgba: empty.buffer.asByteData(), width: 300, height: 400)), isEmpty);
    });

    testWidgets('are only attached with Premium, whatever ad was watched', (tester) async {
      await pump(tester, const DocumentScreen(docId: 'd'));
      await tester.runAsync(() => store.unlockMarkup('d'));
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(find.text('Attach an image'), find.byType(CustomScrollView), const Offset(0, -150));
      await tester.ensureVisible(find.text('Attach an image'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Attach an image'));
      await tester.pumpAndSettle();
      expect(find.text('Premium feature'), findsOneWidget);
      expect(find.textContaining('Attaching images is available with ScanDoc Premium.'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Premium feature'), findsNothing);

      // The ad opens the page for drawing and signing, but not for images.
      await pump(tester, MarkupScreen(page: store.byId('d')!.pages.first));
      await shoot(tester, 'markup-free');
      await tester.tap(find.text('Image'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Premium feature'), findsOneWidget);
      expect(find.text('From your gallery'), findsNothing);
    }, skip: freeForAll);

    testWidgets('and scanned cards can be attached to a document', (tester) async {
      await pump(tester, const DocumentScreen(docId: 'd'), premium: true);
      Future<void> wait(bool Function() ready) async {
        for (var i = 0; i < 100 && !ready(); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.runAsync(() async {
        final card = img.Image(width: 856, height: 540)..clear(img.ColorRgb8(190, 215, 245));
        img.fillRect(card, x1: 50, y1: 130, x2: 260, y2: 400, color: img.ColorRgb8(90, 90, 110));
        for (var y = 150; y < 400; y += 60) {
          img.fillRect(card, x1: 310, y1: y, x2: 760, y2: y + 20, color: img.ColorRgb8(40, 50, 80));
        }
        final file = File('${root.path}/card.png');
        await file.writeAsBytes(img.encodePng(card));
        final doc = await store.createFromCard([file.path, file.path]);
        expect(ScanDocument.fromJson(jsonDecode(jsonEncode(doc.toJson())) as Map<String, dynamic>).isCard, isTrue);
      });
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(find.text('Attach an image'), find.byType(CustomScrollView), const Offset(0, -150));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -120));
      await tester.pumpAndSettle();
      await shoot(tester, 'document-attach');
      await tester.tap(find.text('Attach an image'));
      await tester.pumpAndSettle();
      expect(find.text('On which page?'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Page 2').last);
      await wait(() => find.text('Scanned ID cards').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('From your gallery'), findsOneWidget);
      expect(find.bySemanticsLabel('Use ID card 2'), findsOneWidget, reason: 'the back is a picture of its own');
      await shoot(tester, 'attach');
      await tester.tap(find.bySemanticsLabel('Use ID card 1'));
      await wait(() => find.byTooltip('Larger').evaluate().isNotEmpty);
      await shoot(tester, 'attach-placed');
      await tester.tap(find.text('Save'));
      await wait(() => saved().pages.last.edits.marks.isNotEmpty);
      final mark = saved().pages.last.edits.marks.single;
      expect(mark.type, MarkType.picture);
      // Its real size on A4.
      expect(mark.size * 297, closeTo(85.6, 1));
      final picture = img.decodeJpg(mark.picture!)!;
      expect(picture.width / picture.height, closeTo(856 / 540, 0.02));
      expect(picture.getPixel(10, 10).b, greaterThan(230));
      await tester.pumpAndSettle();
    });

    testWidgets('check the face first', (tester) async {
      final photo = (await tester.runAsync(() async {
        final picture = img.Image(width: 600, height: 800)..clear(img.ColorRgb8(190, 190, 185));
        img.fillCircle(picture, x: 300, y: 330, radius: 130, color: img.ColorRgb8(205, 155, 125));
        return openPhoto(img.encodePng(picture));
      }))!;
      const shape = FaceShape(
        box: Rect.fromLTRB(200, 250, 400, 460),
        leftEye: Offset(255, 330),
        rightEye: Offset(345, 330),
        chin: Offset(300, 460),
        turned: 30,
      );
      Object? result;
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await Navigator.of(context).push(MaterialPageRoute<Object>(
              builder: (_) => FaceCheckScreen(photo: photo, study: (_) async => ([shape], null)),
            )),
            child: const Text('Go'),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('Looking at the face and the light…'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Not looking straight'), findsOneWidget);
      await shoot(tester, 'face-check');
      await tester.tap(find.text('Use it anyway'));
      await tester.pumpAndSettle();
      expect((result! as Portrait).face, shape);
      (result! as Portrait).dispose();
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
      const face = FaceShape(
        box: Rect.fromLTRB(125, 150, 305, 322),
        leftEye: Offset(178, 225),
        rightEye: Offset(252, 225),
        chin: Offset(215, 317),
      );
      // The models only work on a phone.
      Future<PersonMask?> find_(ui.Image photo) async => (
            sure: [
              for (var y = 0; y < 60; y++)
                for (var x = 0; x < 45; x++)
                  math.pow(x - 21.5, 2) + math.pow(y - 21, 2) < 132 || y >= 35 && x >= 8 && x < 35 ? 1.0 : 0.0,
            ],
            width: 45,
            height: 60,
          );
      Future<PartsMask> parts(ui.Image photo, HeadPlace head) async {
        const side = 90;
        final sure = Float32List(side * side * Part.values.length);
        for (var i = 0; i < side * side; i++) {
          final x = i % side * 7.0, y = i ~/ side * 7.0, far = (Offset(x, y) - const Offset(215, 225)).distance;
          final part = switch (0) {
            _ when far < 92 => Part.face,
            _ when far < 130 && y < 330 => Part.hair,
            _ when y >= 350 && x >= 80 && x < 350 => Part.clothes,
            _ => Part.behind,
          };
          sure[i * Part.values.length + part.index] = 1;
        }
        return (sure: sure, side: side, left: 0.0, top: 0.0, size: side * 7.0);
      }

      String? made;
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => made = await Navigator.of(context)
                .push(MaterialPageRoute<String>(builder: (_) => IdPhotoScreen(portrait: Portrait(photo, face: face, findPerson: find_, findParts: parts)))),
            child: const Text('Go'),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      await shoot(tester, 'id-photo');
      Future<void> wait(bool Function() ready) async {
        for (var i = 0; i < 100 && !ready(); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      /// The color in the middle of the photo, this far down.
      Future<ui.Color> colorAt(double down) async => (await tester.runAsync(() async {
            final area = tester.getRect(find.byKey(const ValueKey('photo')));
            final image = await (screen.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
            final pixels = (await image.toByteData())!;
            final at = ((area.top + area.height * down).round() * image.width + area.center.dx.round()) * 4;
            image.dispose();
            return ui.Color.fromARGB(255, pixels.getUint8(at), pixels.getUint8(at + 1), pixels.getUint8(at + 2));
          }))!;

      // The wall becomes white by itself, once the person is found.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await wait(() => false);
      expect(await colorAt(0.02), const ui.Color(0xFFFFFFFF));
      expect((await colorAt(0.97)).b, greaterThan((await colorAt(0.97)).r + 0.1), reason: 'the own blue shirt');

      // Their own clothes stay, until they ask for others.
      expect(find.text('Navy suit'), findsNothing);
      await tester.tap(find.text('Digital suit'));
      await wait(() => find.text('Navy suit').evaluate().isNotEmpty);
      await tester.tap(find.text('Navy suit'));
      // It can be further down on a small phone.
      expect(find.text('Fit it for me', skipOffstage: false), findsOneWidget);
      var tie = await colorAt(0.93);
      // The black suit has a blue tie. The other one takes a moment to open.
      for (var i = 0; i < 40 && tie.r < tie.b; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
        tie = await colorAt(0.93);
      }
      await shoot(tester, 'id-photo-suit');
      expect(tie.r, greaterThan(tie.b + 0.1), reason: 'the red tie');

      // Dragging the suit moves the suit, and not the photo.
      final frame = tester.getRect(find.byKey(const ValueKey('photo')));
      final onSuit = frame.topLeft + Offset(frame.width / 2, frame.height * 0.9);
      double size() => tester
          .widget<LabeledSlider>(find.byWidgetPredicate((w) => w is LabeledSlider && w.label == 'Size', skipOffstage: false))
          .value;
      final cheeks = await colorAt(0.45), fits = size();
      await tester.dragFrom(onSuit, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect((await colorAt(0.93)).r, lessThan(tie.r - 0.1), reason: 'the tie went to the right');
      expect(await colorAt(0.45), cheeks);
      final left = await tester.startGesture(onSuit - const Offset(20, 0));
      final right = await tester.startGesture(onSuit + const Offset(20, 0), pointer: 7);
      for (var i = 0; i < 6; i++) {
        await left.moveBy(const Offset(-6, 0));
        await right.moveBy(const Offset(6, 0));
        await tester.pump();
      }
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      expect(size(), greaterThan(fits + 0.05), reason: 'two fingers make it larger');
      await tester.ensureVisible(find.text('Fit it for me', skipOffstage: false));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fit it for me'));
      await tester.pumpAndSettle();
      expect(size(), fits);
      expect((await colorAt(0.93)).r, closeTo(tie.r, 0.02));

      // A brush takes away what should not be there. Here that is the nose.
      await tester.tap(find.text('Cut out by hand'));
      await wait(() => find.byKey(const ValueKey('cut-out')).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final nose = tester.getCenter(find.byKey(const ValueKey('cut-out')));
      FilledButton done() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Done'));
      expect(done().onPressed, isNull);
      final finger = await tester.startGesture(nose);
      await finger.moveBy(const Offset(4, 0));
      await tester.pump();
      await shoot(tester, 'cut-out-brush');
      await finger.up();
      await wait(() => done().onPressed != null);
      await shoot(tester, 'cut-out');
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      await shoot(tester, 'cut-out-restore');
      await tester.tap(find.text('Done'));
      await wait(() => find.byType(CutOutScreen).evaluate().isEmpty);
      await tester.pumpAndSettle();
      expect(await colorAt(0.53), const ui.Color(0xFFFFFFFF), reason: 'the white background is seen there');

      final before = await colorAt(0.93);
      await tester.drag(find.byKey(const ValueKey('photo')), const Offset(0, 70));
      await tester.pumpAndSettle();
      expect(await colorAt(0.93), isNot(before), reason: 'dragging moves the photo, not the page');

      await tester.tap(find.text('Name tag'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fill in here'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Juan P. Dela Cruz Jr.');
      await tester.pumpAndSettle();
      await shoot(tester, 'id-photo-name');
      tester.testTextInput.hide();

      await tester.tap(find.text('Size'));
      await tester.pumpAndSettle();
      for (final size in ['Passport', '5 × 7 cm', 'Wallet', '2 × 2 and 1 × 1']) {
        await tester.ensureVisible(find.text(size));
        await tester.pumpAndSettle();
        await tester.tap(find.text(size));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: size);
      }
      await tester.tap(find.text('Save photo'));
      await tester.pumpAndSettle();
      expect(find.text('Save to gallery'), findsOneWidget);
      expect(find.textContaining('This is only the 2 × 2 photo.'), findsOneWidget);
      await shoot(tester, 'id-photo-save');
      await tester.tap(find.text('PDF'));
      await tester.pumpAndSettle();
      expect(find.text('Save to gallery'), findsNothing);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Print sheet'));
      await tester.pumpAndSettle();
      await shoot(tester, 'id-photo-sheet');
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

      // The photo itself is kept too, and has its real size on an A4 page.
      final kept = (await tester.runAsync(store.idPhotos.load))!.single;
      expect(kept.width, 144);
      await pump(tester, MarkupScreen(page: store.byId('d')!.pages.first), premium: true);
      await wait(() => find.byKey(const ValueKey('page')).evaluate().isNotEmpty);
      await tester.tap(find.text('Image'));
      await wait(() => find.byTooltip('Delete ID photo 1').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byTooltip('Delete ID photo 1')) - const Offset(0, 70));
      await wait(() => find.byTooltip('Larger').evaluate().isNotEmpty);
      expect(find.byTooltip('Larger'), findsOneWidget);
      expect(find.bySemanticsLabel('Black'), findsNothing, reason: 'a photo has its own colors');
      await shoot(tester, 'photo-on-page');

      // It has its own tab, where it goes on as it was left.
      await pump(tester, const HomeScreen(), premium: true);
      await tester.tap(find.text('ID photos'));
      await wait(() => find.byType(IdPhotoTile).evaluate().isNotEmpty);
      await shoot(tester, 'id-photos');
      await tester.tap(find.byType(IdPhotoTile));
      await tester.pumpAndSettle();
      await shoot(tester, 'id-photo-view');
      await tester.tap(find.text('Original'));
      await tester.pumpAndSettle();
      await shoot(tester, 'id-photo-taken');
      await tester.tap(find.text('Edit'));
      await wait(() => find.byType(IdPhotoScreen).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Name tag'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Juan P. Dela Cruz Jr.');
      await tester.tap(find.text('Background'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('None'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Stays see-through as PNG'), findsOneWidget);
      await shoot(tester, 'id-photo-no-background');
      await tester.pageBack();
      await wait(() => find.byType(IdPhotoScreen).evaluate().isEmpty);
      await tester.pumpAndSettle();
      expect(store.idPhotos.photos!.single.isSeeThrough, isTrue);
      await shoot(tester, 'id-photo-view-see-through');

      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('No ID photos yet'), findsOneWidget);
      await shoot(tester, 'id-photos-empty');
      await tester.tap(find.text('Undo'));
      await wait(() => find.byType(IdPhotoTile).evaluate().isNotEmpty);
      expect(find.byType(IdPhotoTile), findsOneWidget);
    });

    testWidgets('are listed by month, and only changing them needs Premium', (tester) async {
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pumpAndSettle();
      }

      await tester.runAsync(() async {
        final folder = Directory('${root.path}/id_photos');
        if (folder.existsSync()) folder.deleteSync(recursive: true);
        final photos = IdPhotoStore(Storage(root));
        for (final (i, (size, color)) in const [
          (PhotoSize.wallet, ui.Color(0xFFC62828)),
          (PhotoSize.twoInch, ui.Color(0xFFFFFFFF)),
          (PhotoSize.passport, ui.Color(0xFF9CC9F5)),
          (PhotoSize.long, seeThrough),
          (PhotoSize.oneInch, ui.Color(0xFF1E4FA3)),
        ].indexed) {
          final portrait = Portrait.again(
            await drawPicture(60, 80, (canvas, area) => canvas.drawColor(const ui.Color(0xFF7FA98A), BlendMode.src)),
            null,
            (person: null, bare: null, automaticPerson: null, automaticBare: null),
          );
          await photos.keep(portrait).finish(
                PhotoPlan(size: size, background: color),
                (format) => singlePhoto(size, (canvas, place) {
                  canvas
                    ..drawRect(place, Paint()..color = color)
                    ..drawCircle(place.center, place.width * 0.24, Paint()..color = const ui.Color(0xFFE0AC88))
                    ..drawRect(
                      Rect.fromLTRB(place.width * 0.2, place.height * 0.78, place.width * 0.8, place.height),
                      Paint()..color = const ui.Color(0xFF22304F),
                    );
                }, format: format),
              );
          portrait.dispose();
          if (i > 1) continue;
          final notes = File('${photos.photos!.first.file.parent.path}/photo.json');
          final json = jsonDecode(notes.readAsStringSync()) as Map<String, dynamic>;
          notes.writeAsStringSync(jsonEncode({...json, 'madeAt': '2026-11-0${i + 3}T10:00:00.000'}));
        }
      });

      await pump(tester, const HomeScreen(), theme: darkTheme);
      await tester.tap(find.text('ID photos'));
      await waitFor(find.byType(IdPhotoTile));
      expect(find.byType(IdPhotoTile), findsNWidgets(5));
      expect(find.text('November 2026'), findsOneWidget);
      expect(tester.getTopLeft(find.text('November 2026')).dy, greaterThan(tester.getTopLeft(find.text('Passport')).dy));
      // Photos of any shape stand on one line.
      double foot(String size) => tester.getTopLeft(find.text(size)).dy;
      expect(foot('1 × 1 in'), closeTo(foot('Passport'), 0.01));
      expect(foot('3.3 × 4.8 cm'), closeTo(foot('Passport'), 0.01));
      await shoot(tester, 'id-photos-dark');

      await tester.tap(find.text('Passport'));
      await tester.pumpAndSettle();
      await shoot(tester, 'id-photo-view-dark');
      if (!freeForAll) {
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();
        expect(find.text('Premium feature'), findsOneWidget);
        await tester.tap(find.text('Not now'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Save photo'));
      await tester.pumpAndSettle();
      expect(find.text('Save to gallery'), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // Large text on a small phone.
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await shoot(tester, 'id-photo-view-large');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await shoot(tester, 'id-photos-large');
    });
  });
}

/// A camera that sees what a test tells it.
class _FakeCamera implements FaceCamera {
  void Function(FaceSight? sight)? sees;
  int taken = 0;
  bool isClosed = false;

  @override
  bool get canSwitch => true;

  @override
  Widget preview({required Widget child}) =>
      AspectRatio(aspectRatio: 3 / 4, child: ColoredBox(color: const Color(0xFFB9B2A6), child: child));

  @override
  Future<void> watch(void Function(FaceSight? sight) onSight) async => sees = onSight;

  @override
  Future<Uint8List> take() async {
    taken++;
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<void> close() async => isClosed = true;
}

/// Page images are real files, but the list of documents isn't saved.
class _QuietStorage extends Storage {
  _QuietStorage(super.root);

  @override
  Future<void> saveDocuments(List<ScanDocument> docs) async {}
}
