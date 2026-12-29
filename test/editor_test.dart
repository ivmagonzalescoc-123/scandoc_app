import 'dart:async';
import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:scandoc/config.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/crop_screen.dart';
import 'package:scandoc/screens/document_screen.dart';
import 'package:scandoc/screens/page_editor_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A scanner that stays open until [done] gets the scanned pages, or none if
/// the user cancelled.
class _Scanner extends CunningDocumentScannerPlatform {
  var opened = 0;
  var done = Completer<List<String>>();

  @override
  Future<void> cleanCache() async {}

  @override
  Future<ScanResult?> scanDocuments({
    int noOfPages = 100,
    ScannerSource scannerSource = ScannerSource.camera,
    ScanOutput output = ScanOutput.images,
    AndroidScannerMode androidScannerMode = AndroidScannerMode.full,
    IosScannerOptions? iosScannerOptions,
  }) async {
    opened++;
    final images = await done.future;
    done = Completer();
    return images.isEmpty ? null : ScanResult(images: images);
  }
}

void main() {
  late Directory root;
  late DocumentsStore store;

  Future<void> pump(WidgetTester tester, Widget screen, {bool premium = true}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final user = !premium
        ? null
        : ApiUser(id: 1, name: 'Ana', email: 'ana@example.com', plan: 'premium', period: 'permanent');
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scandoc_editor');
      final storage = Storage(root);
      final jpg = img.encodeJpg(img.Image(width: 120, height: 160)..clear(img.ColorRgb8(200, 190, 170)));
      final now = DateTime(2026);
      store = DocumentsStore(storage, [
        ScanDocument(id: 'd', name: 'Doc', createdAt: now, updatedAt: now, pages: [
          for (var i = 0; i < 3; i++) await storage.storePageBytes(jpg, 'jpg'),
        ]),
      ]);
    });
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows keeps images that are still loading locked; it's a temp folder.
      }
    });
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, user, null)),
      ],
      child: MaterialApp(home: screen),
    ));
    await tester.pump(const Duration(milliseconds: 100));
  }

  List<ScanPage> pages() => store.byId('d')!.pages;

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
  }

  testWidgets('filters and rotation change one page, or all of them', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'));
    expect(find.text('Page 1 of 3'), findsOneWidget);

    await tester.tap(find.text('Rotate'));
    await tester.pump();
    expect(pages().map((p) => p.rotation), [90, 0, 0]);
    await tester.tap(find.text('Magic color'));
    await until(tester, () => pages()[0].edits.filter == PageFilter.enhance);
    expect(pages()[1].edits.isNone, isTrue);
    await until(tester, () => find.text('Working…').evaluate().isEmpty);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.text('Rotate'));
    await tester.pump();
    expect(pages().map((p) => p.rotation), [180, 90, 90]);
    await tester.ensureVisible(find.text('B&W'));
    await tester.pump();
    await tester.tap(find.text('B&W'));
    await until(tester, () => pages().every((p) => p.edits.filter == PageFilter.blackWhite));
    await until(tester, () => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('anyone can scan more right from a page, and the first new one opens', (tester) async {
    final scanner = _Scanner();
    CunningDocumentScannerPlatform.instance = scanner;
    await pump(tester, const PageEditorScreen(docId: 'd'), premium: false);

    // Once, also when tapped twice. Nobody can leave while the scanner is open.
    await tester.tap(find.text('Scan more'));
    await tester.pump();
    await tester.tap(find.text('Scan more'));
    await tester.tap(find.text('Done'));
    await tester.pump();
    expect(scanner.opened, 1);
    expect(find.text('Page 1 of 3'), findsOneWidget);

    // Cancelled: nothing changes, and it works again.
    scanner.done.complete([]);
    await tester.pump();
    await tester.pump();
    expect(pages(), hasLength(3));
    await tester.tap(find.text('Scan more'));
    await tester.pump();
    expect(scanner.opened, 2);

    final before = pages();
    final scans = [for (var i = 0; i < 2; i++) store.storage.resolve(before[i].file).path];
    scanner.done.complete(scans);
    await until(tester, () => find.text('Page 4 of 5').evaluate().isNotEmpty);
    expect(pages().take(3).map((p) => p.id), before.map((p) => p.id));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Page 4 of 5'), findsOneWidget, reason: 'it stays there');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page that was added while all pages show opens too', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'));
    await tester.tap(find.byTooltip('All pages'));
    await tester.pumpAndSettle();
    final scans = [for (final p in pages().take(2)) store.storage.resolve(p.file).path];
    await tester.runAsync(() => store.appendScans('d', scans));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Page 5'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Page 5 of 5'), findsOneWidget);
  });

  testWidgets('rotate, delete and filters are free, changing the light asks for Premium', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'), premium: false);
    await tester.tap(find.text('Rotate'));
    await tester.pump();
    expect(pages()[0].rotation, 90);
    await tester.tap(find.text('Magic color'));
    await until(tester, () => pages()[0].edits.filter == PageFilter.enhance);
    await until(tester, () => find.text('Working…').evaluate().isEmpty);

    await tester.tap(find.text('Adjust'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Premium feature'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pump(const Duration(seconds: 1));
    expect(pages()[0].edits.filter, PageFilter.enhance);

    await tester.tap(find.text('Delete'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Delete').last);
    await until(tester, () => pages().length == 2);
  }, skip: freeForAll);

  testWidgets('dragging a corner crops the page, also without Premium', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'), premium: false);
    await tester.tap(find.text('Crop'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final painted = find.descendant(
      of: find.byType(CropScreen),
      matching: find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter != null),
    );
    await until(tester, () => painted.evaluate().isNotEmpty && tester.any(find.byIcon(Icons.document_scanner)));
    final box = tester.getRect(painted.first);
    await tester.dragFrom(box.topLeft + const Offset(4, 4), Offset(box.width * 0.3, box.height * 0.2));
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await until(tester, () => pages()[0].edits.corners != null);
    expect(pages()[0].edits.corners![0], greaterThan(0.1));
    expect(pages()[0].edits.corners!.sublist(2), [1, 0, 1, 1, 0, 1]);
    await until(tester, () => find.text('Working…').evaluate().isEmpty);
  });

  testWidgets('paper sizes can be chosen, and holding a page selects it', (tester) async {
    await pump(tester, const DocumentScreen(docId: 'd'));
    await tester.tap(find.text('Paper size'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A3'));
    await tester.pump();
    expect(store.byId('d')!.pageSize, PageSizeKey.a3);
    await tester.tap(find.text('Landscape'));
    await tester.pump();
    expect(store.byId('d')!.orientation, PaperOrientation.landscape);
    await tester.tapAt(const Offset(180, 20));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.longPress(find.bySemanticsLabel('Page 2'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<void> swipe(WidgetTester tester, double dx) async {
    await tester.fling(find.byType(PageView), Offset(dx, 0), 1200);
    await tester.pumpAndSettle();
  }

  /// Moves two fingers towards each other, by [by] pixels each.
  Future<void> pinch(WidgetTester tester, double by) async {
    final center = tester.getCenter(find.byType(PageView));
    final fingers = [
      await tester.startGesture(center - const Offset(100, 60), pointer: 11),
      await tester.startGesture(center + const Offset(100, 60), pointer: 12),
    ];
    await tester.pump();
    for (var moved = 0.0; moved < by; moved += 5) {
      await fingers[0].moveBy(const Offset(5, 3));
      await fingers[1].moveBy(const Offset(-5, -3));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await fingers[0].up();
    await fingers[1].up();
    await tester.pumpAndSettle();
  }

  testWidgets('Edit opens the first page in full, and swiping goes through the others', (tester) async {
    await pump(tester, const DocumentScreen(docId: 'd'));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 of 3'), findsOneWidget);
    expect(tester.getRect(find.byKey(ValueKey(pages()[0].id))).width, 360);

    await swipe(tester, -250);
    expect(find.text('Page 2 of 3'), findsOneWidget);
    await tester.tap(find.text('Rotate'));
    await tester.pump();
    expect(pages().map((p) => p.rotation), [0, 90, 0]);
    await swipe(tester, 250);
    expect(find.text('Page 1 of 3'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(DocumentScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('zooming out shows all pages, and a tap opens one', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'));
    // A small pinch springs back.
    await pinch(tester, 20);
    expect(find.text('Page 1 of 3'), findsOneWidget);
    await pinch(tester, 70);
    expect(find.text('3 pages'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Page 3'));
    // It waits a moment for the large picture.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Page 3 of 3'), findsOneWidget);

    // Back goes to the page first, and only then away.
    await tester.tap(find.byTooltip('All pages'));
    await tester.pumpAndSettle();
    expect(find.text('3 pages'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Page 3 of 3'), findsOneWidget);

    // Deleting the last page moves to the one before it.
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await until(tester, () => pages().length == 2);
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 2'), findsOneWidget);
    await swipe(tester, 250);
    expect(find.text('Page 1 of 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a zoomed page is moved around, not swiped away', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'));
    Matrix4 zoom() => tester
        .widgetList<InteractiveViewer>(find.byType(InteractiveViewer, skipOffstage: false))
        .firstWhere((v) => v.transformationController != null)
        .transformationController!
        .value;
    Future<void> doubleTap() async {
      await tester.tapAt(tester.getCenter(find.byType(PageView)));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(tester.getCenter(find.byType(PageView)));
      await tester.pumpAndSettle();
    }

    await doubleTap();
    expect(zoom().getMaxScaleOnAxis(), closeTo(2.5, 0.01));
    final before = zoom().getTranslation().x;
    await tester.drag(find.byType(PageView), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(zoom().getTranslation().x, lessThan(before));
    expect(find.text('Page 1 of 3'), findsOneWidget);
    await doubleTap();
    await swipe(tester, -250);
    expect(find.text('Page 2 of 3'), findsOneWidget);
    expect(zoom().getMaxScaleOnAxis(), 1);
  });

  testWidgets('held pages are deleted together', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'));
    final last = pages()[2].id;
    await tester.tap(find.byTooltip('All pages'));
    await tester.pumpAndSettle();
    await tester.longPress(find.bySemanticsLabel('Page 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Page 2'));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);
    // Back only stops selecting.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('3 pages'), findsOneWidget);

    await tester.longPress(find.bySemanticsLabel('Page 1'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Page 2'));
    await tester.pump();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 2 pages?'), findsOneWidget);
    await tester.tap(find.text('Delete').last);
    await until(tester, () => find.text('1 page').evaluate().isNotEmpty);
    expect(pages().single.id, last);

    // An empty document can still get new pages.
    await tester.tap(find.text('Select'));
    await tester.pump();
    await tester.tap(find.text('Select all'));
    await tester.pump();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await until(tester, () => find.text('Add pages').evaluate().isNotEmpty);
    expect(pages(), isEmpty);
    expect(find.text('There are no pages here.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
