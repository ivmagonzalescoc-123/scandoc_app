import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:scandoc/state/news_store.dart';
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

  /// Saving a file can take longer while other tests run beside this one.
  Future<void> waitFor(WidgetTester tester, Finder what) async {
    for (var i = 0; i < 20 && what.evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(what, findsOneWidget);
  }

  Future<Future<List<Mark>?>> open(WidgetTester tester) async {
    late BuildContext home;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
      ],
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

  /// Opens a page with a signature in the middle, and returns that middle.
  Future<(Future<List<Mark>?>, Offset)> sign(WidgetTester tester) async {
    await tester.runAsync(() => store.storage.saveSignatures(const [Signature(strokes: _signature)]));
    final result = await open(tester);
    await tester.tap(find.text('Signature'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Use signature 1'));
    await settle(tester);
    return (result, tester.getCenter(find.byKey(const ValueKey('page'))));
  }

  /// Turns two fingers around [middle]. They only move apart if [grow] isn't 1.
  /// The first one can stay on the page, and is returned.
  Future<TestGesture> turn(
    WidgetTester tester,
    Offset middle,
    double degrees, {
    double apart = 120,
    double grow = 1,
    bool stay = false,
  }) async {
    Offset side(double part) =>
        Offset.fromDirection(degrees * part * math.pi / 180, apart / 2 * (1 + (grow - 1) * part));
    final first = await tester.startGesture(middle - side(0), pointer: 21);
    final second = await tester.startGesture(middle + side(0), pointer: 22);
    for (var i = 1; i <= 40; i++) {
      await first.moveTo(middle - side(i / 40));
      await second.moveTo(middle + side(i / 40));
    }
    await second.up();
    if (!stay) await first.up();
    await tester.pump();
    return first;
  }

  const degree = math.pi / 180;

  testWidgets('two fingers turn a signature to any angle', (tester) async {
    await setUpStore(tester);
    final (result, middle) = await sign(tester);
    // The fingers stay just as far apart, so there is nothing but the turning.
    await turn(tester, middle, 40);
    await turn(tester, middle, -100);
    await tester.tap(find.text('Save'));
    await settle(tester);
    final mark = (await result)!.single;
    // The first 5 degrees of each touch don't count.
    expect(mark.tilt, closeTo((35 - 95 + 360) * degree, 0.001));
    expect(mark.size, closeTo(0.26, 0.001));
    expect([mark.x, mark.y], [closeTo(0.5, 0.001), closeTo(0.5, 0.001)]);
    expect(Mark.fromJson(mark.toJson()).tilt, closeTo(mark.tilt, 0.0001));
  });

  testWidgets('a signature stays straight when it is only made larger, and snaps to straight', (tester) async {
    await setUpStore(tester);
    final clicks = <dynamic>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') clicks.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final (result, middle) = await sign(tester);
    await turn(tester, middle, 7, grow: 1.5);
    await turn(tester, middle, -4);
    expect(clicks, isEmpty);
    await turn(tester, middle, 96);
    expect(clicks, hasLength(1));
    await tester.tap(find.text('Save'));
    await settle(tester);
    final mark = (await result)!.single;
    expect(mark.size, closeTo(0.39, 0.001));
    expect(mark.tilt, math.pi / 2);
  });

  testWidgets('a turned signature is found where it is seen, and one Undo takes a touch back', (tester) async {
    await setUpStore(tester);
    final (result, middle) = await sign(tester);
    await turn(tester, middle, 95);
    final chosen = find.byTooltip('Delete');
    // It was wide and is now high.
    for (final (at, found) in [(const Offset(50, 0), findsNothing), (const Offset(0, -50), findsOneWidget)]) {
      await tester.tapAt(middle + at);
      await tester.pump();
      expect(chosen, found);
    }

    // The fingers are beside it, and nothing is chosen. One of them moves on.
    await tester.tapAt(middle + const Offset(130, 150));
    await tester.pump();
    expect(chosen, findsNothing);
    final finger = await turn(tester, middle, 50, apart: 200, stay: true);
    await finger.moveBy(const Offset(30, 40));
    await finger.moveBy(const Offset(10, 10));
    await finger.up();
    await tester.pump();
    expect(chosen, findsOneWidget);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);
    final mark = (await result)!.single;
    expect(mark.tilt, math.pi / 2);
    expect([mark.x, mark.y], [closeTo(0.5, 0.001), closeTo(0.5, 0.001)]);
  });

  testWidgets('touching with two fingers changes nothing, and a turned page turns the same way', (tester) async {
    await setUpStore(tester, rotation: 90);
    final (result, middle) = await sign(tester);
    await turn(tester, middle, 0);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    // Nothing is left to undo: only the signature itself was a change.
    expect(tester.widget<IconButton>(find.ancestor(of: find.byIcon(Icons.undo), matching: find.byType(IconButton))).onPressed, isNull);

    await tester.tap(find.text('Signature'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Use signature 1'));
    await settle(tester);
    await turn(tester, middle, 35);
    await tester.tap(find.text('Save'));
    await settle(tester);
    final mark = (await result)!.single;
    expect(mark.turns, 3);
    expect(mark.tilt, closeTo(30 * degree, 0.001));
    expect(turnMark(mark, 1).angle, closeTo(mark.angle - 3 * math.pi / 2, 0.001));
  });

  testWidgets('signs with other ink, sideways, and takes lines back', (tester) async {
    await setUpStore(tester);
    final asked = <dynamic>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') asked.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final result = await open(tester);
    await tester.tap(find.text('Signature'));
    await settle(tester);
    Rect pad() => tester.getRect(find.byKey(const ValueKey('pad')));
    Future<void> line(Offset from, Offset by) async {
      final finger = await tester.startGesture(from);
      for (var i = 1; i <= 10; i++) {
        await finger.moveBy(by / 10, timeStamp: Duration(milliseconds: i * 8));
      }
      await finger.up();
      await tester.pump();
    }

    bool on(String label) =>
        tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>())).enabled;
    expect((on('Undo'), on('Clear'), on('Use this signature')), (false, false, false));
    await line(pad().center, const Offset(80, -40));
    await line(pad().center, const Offset(-80, 40));
    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect((on('Undo'), on('Clear'), on('Use this signature')), (true, false, false));
    // A cleared signature can be brought back too.
    await tester.tap(find.text('Undo'));
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(on('Use this signature'), isTrue);

    // This phone doesn't turn when asked, like a tablet. The screen then does.
    final before = pad();
    await tester.tap(find.text('Turn'));
    await tester.pump(const Duration(milliseconds: 1100));
    expect(asked.last, ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);
    expect(pad().height, greaterThan(before.height * 1.8));
    await line(pad().center, const Offset(0, 200));
    await tester.tap(find.bySemanticsLabel('Blue'));
    await tester.tap(find.bySemanticsLabel('Brush'));
    await tester.tapAt(tester.getCenter(find.byType(Slider).last));
    await tester.pump();

    // Leaving by accident is asked about first.
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.tap(find.text('Keep signing'));
    await settle(tester);
    await tester.tap(find.text('Turn'));
    await tester.pump(const Duration(milliseconds: 1100));
    expect(asked.last, ['DeviceOrientation.portraitUp']);
    expect(pad(), before);
    await tester.tap(find.text('Use this signature'));
    await settle(tester);
    expect(asked.last, isEmpty);

    // Another color on the page keeps it see-through.
    await tester.tap(find.bySemanticsLabel('Red'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);
    final mark = (await result)!.single;
    expect(mark.strokes, hasLength(2));
    expect(mark.ink.line, InkLine.brush);
    expect([for (final f in mark.ink.forces) f.length], [for (final s in mark.strokes) s.length ~/ 2]);
    expect(mark.color & 0xFFFFFF, 0xDC2626);
    expect(mark.color >>> 24, closeTo(0.6 * 255, 3));
    final [saved] = (await tester.runAsync(store.storage.loadSignatures))!;
    expect((saved.color & 0xFFFFFF, saved.ink.line), (0x1D4ED8, InkLine.brush));
    expect(Mark.fromJson(mark.toJson()).ink.thickness, closeTo(mark.ink.thickness, 0.0001));
  });

  testWidgets('signatures from before version 0.5 still work', (tester) async {
    await setUpStore(tester);
    await tester.runAsync(() async {
      await store.storage.resolve('signatures.json').writeAsString('[[[0.0,0.4,0.5,0.0,1.0,0.4]]]');
      final [old] = await store.storage.loadSignatures();
      expect(old.strokes, _signature);
      final mark = Mark.fromJson({
        'type': 'signature', 'color': 0xFF111827, 'size': 0.8, 'x': 0.5, 'y': 0.5, 'strokes': _signature, //
      });
      await store.editPages('d', [page().id], (p) => p.edits.withMarks([mark]));
      final signed = img.decodeJpg(store.storage.resolve(page().file).readAsBytesSync())!;
      final darkest = [for (final p in signed) p.r].reduce((a, b) => a < b ? a : b);
      expect(darkest, lessThan(110));
    });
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

  testWidgets('signing keeps a large page as sharp as it was', (tester) async {
    await tester.runAsync(() async {
      // See-through pictures get white behind them, like paper.
      final large = img.encodePng(img.Image(width: 3000, height: 40, numChannels: 4));
      final signed = await burnMarks(large, const [_pen]);
      expect((signed.width, signed.height), (3000, 40));
      final page = img.decodeJpg(signed.bytes)!;
      expect(page.width, 3000);
      expect(page.getPixel(30, 5).r, greaterThan(250));
      expect(page.getPixel(1500, 20).g, lessThan(80));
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
        ChangeNotifierProvider(create: (c) => NewsStore(c.read<MembershipStore>(), prefs)),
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
    await waitFor(tester, find.text('Draw and sign'));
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
      await store.storage.saveSignatures(const [Signature(strokes: _signature)]);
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
    expect(find.text('Which page to sign?'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Page 2'));
    await settle(tester);
    // The saved signatures are offered at once.
    await tester.tap(find.bySemanticsLabel('Use signature 1'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await waitFor(tester, find.text('Page 2 saved'));
    final [first, second] = store.byId('d')!.pages;
    expect(first.edits.marks, isEmpty);
    expect(second.edits.marks.single.type, MarkType.signature);
    expect((second.width, second.height), (120, 160));
  });

  testWidgets('with Apply to all, a signature goes to the same place on every page', (tester) async {
    await setUpStore(tester);
    await tester.runAsync(() async {
      await store.storage.saveSignatures(const [Signature(strokes: _signature)]);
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
    const drawn = Signature(strokes: [[1, 0.6, 3, 1.6]], color: 0x80DC2626, ink: SignatureInk(thickness: 0.02));
    final trimmed = trimSignature(drawn)!;
    expect(trimmed.strokes, [[0, 0, 1, 0.5]]);
    expect((trimmed.color, trimmed.ink.thickness), (0x80DC2626, 0.01));
    expect(signatureAspect(_signature), 0.4);
    expect(trimSignature(const Signature(strokes: [[0.5, 0.5, 0.52, 0.5]])), isNull);
    expect(trimSignature(const Signature(strokes: [])), isNull);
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

  testWidgets('a turned signature is saved the way it is seen', (tester) async {
    await tester.runAsync(() async {
      Future<int> darkest(double tilt, int x, int y) async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
        paintMarks(canvas, const Size(100, 100), [
          Mark(
            type: MarkType.signature,
            color: 0xFF000000,
            size: 0.8,
            strokes: const [[0, 0.02, 0.5, 0.02, 1, 0.02]],
            ink: const SignatureInk(line: InkLine.ballpoint, thickness: 0.1),
            tilt: tilt,
          ),
        ]);
        final pixels = (await (await recorder.endRecording().toImage(100, 100)).toByteData())!;
        return [
          for (var dx = -3; dx <= 3; dx++)
            for (var dy = -3; dy <= 3; dy++) pixels.getUint8(((y + dy) * 100 + x + dx) * 4),
        ].reduce(math.min);
      }

      // A line to the right goes down to the right when it is turned by 45 degrees.
      expect(await darkest(0, 72, 50), lessThan(60));
      expect(await darkest(0, 66, 66), greaterThan(240));
      expect(await darkest(math.pi / 4, 66, 66), lessThan(60));
      expect(await darkest(math.pi / 4, 66, 34), greaterThan(240));
    });
  });

  test('only web addresses count as links', () {
    expect(webLink('https://example.com/a')?.host, 'example.com');
    for (final other in ['WIFI:S:home;;', 'javascript:alert(1)', 'tel:123', '4800016641503', 'https://']) {
      expect(webLink(other), isNull, reason: other);
    }
  });
}
