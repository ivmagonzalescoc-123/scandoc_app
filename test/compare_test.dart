import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/page_editor_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/page_changes.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/widgets/page_compare.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Uint8List paper(void Function(img.Image page) draw) {
    final page = img.Image(width: 200, height: 100)..clear(img.ColorRgb8(225, 220, 210));
    draw(page);
    return img.encodeJpg(page, quality: 95);
  }

  void box(img.Image page, int x, img.Color color) =>
      img.fillRect(page, x1: x, y1: 40, x2: x + 19, y2: 59, color: color);

  test('marks what was added and what was removed', () {
    final black = img.ColorRgb8(20, 20, 20);
    final before = paper((p) => box(p, 20, black));
    final after = paper((p) {
      box(p, 100, black);
      box(p, 150, img.ColorRgb8(255, 241, 118)); // A yellow marker.
    });
    final changes = findChanges(before, after);
    // Three boxes of 400 out of 20000 pixels.
    expect(changes.share, closeTo(0.06, 0.008));
    final picture = img.decodeJpg(changes.picture)!;
    expect((picture.width, picture.height), (200, 100));
    final added = picture.getPixel(110, 50), marker = picture.getPixel(160, 50), removed = picture.getPixel(30, 50);
    expect(added.b, greaterThan(added.r + 80));
    expect(marker.b, greaterThan(marker.r + 40));
    expect(removed.r, greaterThan(removed.b + 80));
    final rest = picture.getPixel(70, 20);
    expect((rest.r - rest.b).abs(), lessThan(6));
  });

  test('saving again is no change, and other sizes are compared too', () {
    final before = paper((p) => box(p, 20, img.ColorRgb8(20, 20, 20)));
    final again = img.encodeJpg(img.decodeJpg(before)!, quality: 80);
    expect(findChanges(before, again).share, lessThan(0.001));
    final large = img.encodeJpg(img.copyResize(img.decodeJpg(before)!, width: 600, interpolation: img.Interpolation.cubic));
    expect(findChanges(large, before).share, lessThan(0.01));
    expect(findChanges(before, large, maxSide: 100).share, lessThan(0.01));
  });

  testWidgets('compares a page while it is edited, without Premium', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    late Directory root;
    late DocumentsStore store;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scandoc_compare');
      final storage = Storage(root);
      final page = await storage.storePageBytes(paper((p) => box(p, 20, img.ColorRgb8(90, 90, 90))), 'jpg');
      final now = DateTime(2026);
      store = DocumentsStore(storage, [
        ScanDocument(id: 'd', name: 'Doc', createdAt: now, updatedAt: now, pages: [page]),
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
        ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
      ],
      child: const MaterialApp(home: PageEditorScreen(docId: 'd')),
    ));
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(done(), isTrue);
    }

    bool seen(String text) => find.textContaining(text).evaluate().isNotEmpty;
    ScanPage page() => store.byId('d')!.pages.single;
    await until(() => seen('B&W'));
    // There is nothing to compare an original page with.
    expect(find.text('Compare'), findsNothing);

    await tester.tap(find.text('B&W'));
    await until(() => find.text('Compare').evaluate().isNotEmpty);
    await tester.tap(find.text('Compare'));
    await until(() => find.byKey(const ValueKey('compare')).evaluate().isNotEmpty);
    expect((seen('Original'), seen('Now')), (true, true));
    final area = tester.getRect(find.byKey(const ValueKey('compare')));
    await tester.dragFrom(area.center, Offset(-area.width * 0.3, 0));
    await tester.pump();
    expect(tester.getCenter(find.byIcon(Icons.swap_horiz)).dx, lessThan(area.center.dx - area.width * 0.2));

    await tester.tap(find.text('Changes'));
    await until(() => seen('of the page changed'));
    String share() => tester.widget<Text>(find.textContaining('of the page changed')).data!;
    final blackWhite = share();

    // Another edit with the comparison open shows at once.
    final file = page().file;
    unawaited(store.editPages('d', [page().id], (_) => const PageEdits(marks: [
      Mark(type: MarkType.pen, color: 0xFF000000, size: 0.1, strokes: [[0.6, 0.5, 0.9, 0.5]]),
    ])));
    await until(() => page().file != file);
    await until(() => share() != blackWhite);

    await tester.tap(find.text('Side by side'));
    await tester.pump();
    expect(find.byType(InteractiveViewer), findsWidgets);
    unawaited(store.editPages('d', [page().id], (_) => const PageEdits()));
    await until(() => seen('still the original page'));

    // Going back leaves the comparison first, not the page.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(PageCompare), findsNothing);
    expect(find.byType(PageEditorScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page that was only cropped starts side by side', (tester) async {
    late Directory root;
    late DocumentsStore store;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scandoc_compare');
      final storage = Storage(root);
      final page = await storage.storePageBytes(paper((_) {}), 'jpg');
      final now = DateTime(2026);
      store = DocumentsStore(storage, [
        ScanDocument(id: 'd', name: 'Doc', createdAt: now, updatedAt: now, pages: [page]),
      ]);
      await store.editPages('d', [page.id], (p) => p.edits.withCorners([0.1, 0.1, 0.9, 0.1, 0.9, 0.9, 0.1, 0.9]));
      final cropped = store.byId('d')!.pages.single;
      final before = img.decodeJpg(await store.pageBefore(cropped))!;
      expect((before.width, before.height), (cropped.width, cropped.height));
      expect((await store.pageChanges(await store.pageBefore(cropped), cropped)).share, lessThan(0.001));
    });
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // As above.
      }
    });
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: store,
      child: MaterialApp(home: Scaffold(body: PageCompare(page: store.byId('d')!.pages.single, onClose: () {}))),
    ));
    for (var i = 0; i < 50 && find.byType(InteractiveViewer).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byType(InteractiveViewer), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
