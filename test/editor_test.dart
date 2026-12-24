import 'dart:io';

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

    await tester.tap(find.text('Right'));
    await tester.pump();
    expect(pages().map((p) => p.rotation), [90, 0, 0]);
    await tester.tap(find.text('Magic color'));
    await until(tester, () => pages()[0].edits.filter == PageFilter.enhance);
    expect(pages()[1].edits.isNone, isTrue);
    await until(tester, () => find.text('Working…').evaluate().isEmpty);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.text('Left'));
    await tester.pump();
    expect(pages().map((p) => p.rotation), [0, 270, 270]);
    await tester.ensureVisible(find.text('B&W'));
    await tester.pump();
    await tester.tap(find.text('B&W'));
    await until(tester, () => pages().every((p) => p.edits.filter == PageFilter.blackWhite));
    await until(tester, () => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rotate, delete and black and white are free, other filters ask for Premium', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd'), premium: false);
    await tester.tap(find.text('Right'));
    await tester.pump();
    expect(pages()[0].rotation, 90);
    await tester.tap(find.text('B&W'));
    await until(tester, () => pages()[0].edits.filter == PageFilter.blackWhite);
    await until(tester, () => find.text('Working…').evaluate().isEmpty);

    for (final tool in ['Magic color', 'Adjust']) {
      await tester.tap(find.text(tool));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Premium feature'), findsOneWidget, reason: tool);
      await tester.tap(find.text('Not now'));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(pages()[0].edits.filter, PageFilter.blackWhite);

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

  testWidgets('long press opens the page full screen, and paper sizes can be chosen', (tester) async {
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

    await tester.scrollUntilVisible(find.text('2'), 200, scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('2'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Page 2 of 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
