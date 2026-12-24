import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/document_screen.dart';
import 'package:scandoc/screens/markup_screen.dart';
import 'package:scandoc/screens/page_editor_screen.dart';
import 'package:scandoc/services/ads.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/code_scanner.dart';
import 'package:scandoc/services/marks.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pen = Mark(type: MarkType.pen, color: 0xFFFF0000, size: 0.05, strokes: [[0.1, 0.5, 0.9, 0.5]]);
const _signature = [[0.0, 0.4, 0.5, 0.0, 1.0, 0.4]];

void main() {
  late Directory root;
  late DocumentsStore store;

  /// A white page of 120 x 160 pixels.
  Future<void> setUpStore(WidgetTester tester, {int rotation = 0}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scandoc_markup');
      final storage = Storage(root);
      final jpg = img.encodeJpg(img.Image(width: 120, height: 160)..clear(img.ColorRgb8(255, 255, 255)));
      final page = (await storage.storePageBytes(jpg, 'jpg')).copyWith(rotation: rotation);
      final now = DateTime(2026);
      store = DocumentsStore(storage, [ScanDocument(id: 'd', name: 'D', createdAt: now, updatedAt: now, pages: [page])]);
    });
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows keeps images that are still loading locked; it's a temp folder.
      }
    });
  }

  ScanPage page() => store.byId('d')!.pages.single;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<Future<List<Mark>?>> open(WidgetTester tester) async {
    late BuildContext home;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: store,
      child: MaterialApp(home: Builder(builder: (context) {
        home = context;
        return const SizedBox();
      })),
    ));
    final result = Navigator.of(home)
        .push(MaterialPageRoute<List<Mark>>(builder: (_) => MarkupScreen(page: page())));
    await settle(tester);
    return result;
  }

  testWidgets('draws, highlights, undoes and saves', (tester) async {
    await setUpStore(tester);
    final result = await open(tester);
    final area = tester.getRect(find.byKey(const ValueKey('page')));
    Offset at(double x, double y) => area.topLeft + Offset(x * area.width, y * area.height);

    final finger = await tester.startGesture(at(0.2, 0.3));
    await finger.moveTo(at(0.6, 0.3));
    await finger.up();
    await tester.tap(find.text('Highlight'));
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      final marker = await tester.startGesture(at(0.1, 0.7));
      await marker.moveTo(at(0.9, 0.7));
      await marker.up();
    }
    await tester.pump();
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);

    final marks = (await result)!;
    expect([for (final m in marks) m.type], [MarkType.pen, MarkType.highlight]);
    expect(marks.first.strokes.single.first, closeTo(0.2, 0.01));
    expect(marks.first.strokes.single.last, closeTo(0.3, 0.01));
  });

  testWidgets('types text upright on a rotated page, then moves and resizes it', (tester) async {
    await setUpStore(tester, rotation: 90);
    final result = await open(tester);
    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Approved');
    await tester.tap(find.widgetWithText(TextButton, 'Save').last);
    await tester.pumpAndSettle();
    final area = tester.getRect(find.byKey(const ValueKey('page')));
    // Turned by a quarter, so moving down the screen moves along the page.
    await tester.dragFrom(area.center, Offset(0, area.height * 0.25));
    await tester.pump();
    await tester.tap(find.byTooltip('Larger'));
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await settle(tester);

    final text = (await result)!.single;
    expect((text.text, text.turns), ('Approved', 3));
    expect(text.size, closeTo(0.022 * 1.2, 0.0001));
    expect(text.x, greaterThan(0.6));
    expect(text.y, closeTo(0.5, 0.02));
  });

  testWidgets('a drawn signature is placed and can be used again', (tester) async {
    await setUpStore(tester);
    final result = await open(tester);
    await tester.tap(find.text('Signature'));
    await settle(tester);
    expect(find.text('Your signature'), findsOneWidget);
    final pad = tester.getRect(find.byKey(const ValueKey('pad')));
    final finger = await tester.startGesture(pad.centerLeft + const Offset(30, 0));
    await finger.moveBy(const Offset(60, -40));
    await finger.moveBy(const Offset(60, 40));
    await finger.up();
    await tester.pump();
    await tester.tap(find.text('Use this signature'));
    await settle(tester);

    await tester.tap(find.text('Signature'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Use signature 1'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    final marks = (await result)!;
    expect([for (final m in marks) m.type], [MarkType.signature, MarkType.signature]);
    expect(marks.first.strokes, hasLength(1));
    final saved = await tester.runAsync(store.storage.loadSignatures);
    expect(saved, hasLength(1));
  });

  testWidgets('marks are put on the page, survive a restart, and come off again', (tester) async {
    await setUpStore(tester);
    await tester.runAsync(() async {
      await store.editPages('d', [page().id], (p) => p.edits.withMarks(const [_pen]));
      final drawn = img.decodeJpg(store.storage.resolve(page().file).readAsBytesSync())!;
      expect((drawn.width, drawn.height), (120, 160));
      expect(drawn.getPixel(60, 80).g, lessThan(80));
      expect(drawn.getPixel(60, 30).g, greaterThan(240));

      final loaded = (await Storage(root).loadDocuments()).single.pages.single;
      expect(loaded.edits.marks.single.strokes, _pen.strokes);
      final clean = img.decodeJpg(await store.pageWithoutMarks(page()))!;
      expect(clean.getPixel(60, 80).g, greaterThan(240));

      // Another filter keeps them; another crop does not.
      await store.editPages('d', [page().id], (p) => p.edits.withFilter(PageFilter.blackWhite));
      expect(page().edits.marks, hasLength(1));
      await store.editPages('d', [page().id], (p) => p.edits.withCorners(null).withFilter(PageFilter.original));
      expect(page().file, page().original);
    });
  });

  testWidgets('without Premium, one ad unlocks signing for the document', (tester) async {
    await setUpStore(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
      ],
      child: const MaterialApp(home: PageEditorScreen(docId: 'd')),
    ));
    await settle(tester);
    var ads = 0;
    Future<void> watch(bool toTheEnd) async {
      RewardedAds.player = () async {
        ads++;
        return toTheEnd;
      };
      await tester.tap(find.text('Draw'));
      await settle(tester);
      await tester.tap(find.text('Watch a short ad'));
      await settle(tester);
    }

    await watch(false);
    expect(find.text('Draw and sign'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    await watch(true);
    expect(find.text('Draw and sign'), findsOneWidget);
    expect(ScanDocument.fromJson(store.byId('d')!.toJson()).markupUnlocked, isTrue);

    await tester.tap(find.byType(BackButton).evaluate().isEmpty ? find.byType(CloseButton) : find.byType(BackButton));
    await settle(tester);
    await tester.tap(find.text('Draw'));
    await settle(tester);
    expect(find.text('Draw and sign'), findsOneWidget);
    expect(ads, 2);
  });

  testWidgets('a PDF is signed from its own screen, on the chosen page', (tester) async {
    await setUpStore(tester);
    await tester.runAsync(() async {
      await store.storage.saveSignatures([_signature]);
      await store.insertRenderedPages('d', Stream.value(img.encodePng(img.Image(width: 120, height: 160))), at: 1);
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.runAsync(() => store.unlockMarkup('d'));
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
      ],
      child: const MaterialApp(home: DocumentScreen(docId: 'd')),
    ));
    await settle(tester);
    await tester.tap(find.text('Sign'));
    await settle(tester);
    expect(find.text('Which page do you want to sign?'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Page 2'));
    await settle(tester);
    // The saved signatures are offered at once.
    await tester.tap(find.bySemanticsLabel('Use signature 1'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    await settle(tester);

    expect(find.text('Page 2 saved'), findsOneWidget);
    final [first, second] = store.byId('d')!.pages;
    expect(first.edits.marks, isEmpty);
    expect(second.edits.marks.single.type, MarkType.signature);
    expect((second.width, second.height), (120, 160));
  });

  testWidgets('with Apply to all, a signature goes to the same place on every page', (tester) async {
    await setUpStore(tester);
    await tester.runAsync(() async {
      await store.storage.saveSignatures([_signature]);
      await store.insertRenderedPages('d', Stream.value(img.encodePng(img.Image(width: 160, height: 120))), at: 1);
      await store.rotatePages('d', {store.byId('d')!.pages[1].id});
      await store.unlockMarkup('d');
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
      ],
      child: const MaterialApp(home: PageEditorScreen(docId: 'd')),
    ));
    await settle(tester);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.text('Sign'));
    await settle(tester);
    expect(find.text('Goes on all 2 pages'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Use signature 1'));
    await settle(tester);
    final area = tester.getRect(find.byKey(const ValueKey('page')));
    await tester.dragFrom(area.center, Offset(area.width * 0.2, area.height * 0.3));
    await tester.pump();
    await tester.tap(find.text('Save'));
    for (var i = 0; i < 8 && store.byId('d')!.pages.any((p) => p.edits.marks.isEmpty); i++) {
      await settle(tester);
    }

    final [first, second] = [for (final p in store.byId('d')!.pages) p.edits.marks.single];
    expect(first.y, greaterThan(0.7));
    // The second page is turned to the right by a quarter: its left side is up.
    expect([second.x, second.y], [closeTo(first.y, 0.001), closeTo(1 - first.x, 0.001)]);
    expect((first.turns, second.turns), (0, 3));
  });

  test('a mark is turned with its lines', () {
    final turned = turnMark(_pen, 1);
    expect(turned.strokes.single, [0.5, 0.1, 0.5, closeTo(0.9, 0.001)]);
    expect(turnMark(turned, -1).strokes.single, [for (final v in _pen.strokes.single) closeTo(v, 0.001)]);
  });

  test('a signature is trimmed to what was drawn', () {
    final trimmed = trimSignature([[const Offset(100, 60), const Offset(300, 160)]])!;
    expect(trimmed, [[0, 0, 1, 0.5]]);
    expect(signatureAspect(_signature), 0.4);
    expect(trimSignature([[const Offset(5, 5)]]), isNull);
  });

  testWidgets('a highlighter leaves the print dark', (tester) async {
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..drawColor(const Color(0xFFFFFFFF), BlendMode.src)
        ..drawRect(const Rect.fromLTWH(0, 0, 50, 100), Paint()..color = const Color(0xFF000000));
      paintMarks(canvas, const Size(100, 100), const [
        Mark(type: MarkType.highlight, color: 0xFFFFF176, size: 0.2, strokes: [[0, 0.5, 1, 0.5]]),
      ]);
      final pixels = (await (await recorder.endRecording().toImage(100, 100)).toByteData())!;
      int blue(int x) => pixels.getUint8((50 * 100 + x) * 4 + 2);
      expect(blue(25), 0);
      expect(blue(75), 0x76);
    });
  });

  test('only web addresses count as links', () {
    expect(webLink('https://example.com/a')?.host, 'example.com');
    for (final other in ['WIFI:S:home;;', 'javascript:alert(1)', 'tel:123', '4800016641503', 'https://']) {
      expect(webLink(other), isNull, reason: other);
    }
  });
}
