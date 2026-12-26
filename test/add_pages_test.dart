import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/add_pages_screen.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';

final _png = img.encodePng(img.Image(width: 20, height: 28));

/// The first byte says how many pages the PDF has; none means it is damaged.
Stream<Uint8List> _render(Uint8List pdf, {List<int>? pages, double dpi = 150}) => pdf[0] == 0
    ? Stream.error(const FormatException())
    : Stream.fromIterable([for (var i = 0; i < pdf[0]; i++) _png]);

void main() {
  Future<Future<PagesToAdd?>> open(WidgetTester tester, List<int> pageCounts) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final doc = ScanDocument(
      id: 'd',
      name: 'Contract',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      pages: [for (var i = 0; i < 3; i++) ScanPage(id: '$i', file: 'pages/$i.png', width: 100, height: 140)],
    );
    late BuildContext home;
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => DocumentsStore(Storage(Directory.systemTemp), [doc]),
      child: MaterialApp(
        home: Builder(builder: (context) {
          home = context;
          return const SizedBox();
        }),
      ),
    ));
    final result = Navigator.of(home).push(MaterialPageRoute<PagesToAdd>(
      builder: (_) => AddPagesScreen(
        doc: doc,
        pdfs: [for (final (i, n) in pageCounts.indexed) (name: 'File $i.pdf', bytes: Uint8List.fromList([n]))],
        render: _render,
      ),
    ));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('adds only the chosen pages after the chosen page', (tester) async {
    final result = await open(tester, [4]);
    expect(find.text('Add 4 pages'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Page 1'));
    await tester.tap(find.bySemanticsLabel('Page 3'));
    await tester.tap(find.text('After a page'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('After page 2'));
    await tester.pumpAndSettle();
    expect(find.text('After page 2 of "Contract"'), findsOneWidget);
    await tester.tap(find.text('Add 2 pages'));
    await tester.pumpAndSettle();
    final add = (await result)!;
    expect(add.at, 2);
    expect(add.parts.single.$2, [1, 3]);
  });

  testWidgets('goes to the end unless the start is chosen', (tester) async {
    expect(await _tapAdd(tester, await open(tester, [1])), 3);
    final result = await open(tester, [1]);
    await tester.tap(find.text('At the start'));
    await tester.pump();
    expect(await _tapAdd(tester, result), 0);
  });

  testWidgets('leaves out unselected and damaged files', (tester) async {
    final result = await open(tester, [2, 0, 1]);
    expect(find.textContaining('could not be read as a PDF'), findsOneWidget);
    await tester.tap(find.text('Unselect all').first);
    await tester.pump();
    await tester.tap(find.text('Add 1 page'));
    await tester.pumpAndSettle();
    final add = (await result)!;
    expect(add.parts.single.$1.name, 'File 2.pdf');
  });
}

Future<int> _tapAdd(WidgetTester tester, Future<PagesToAdd?> result) async {
  await tester.tap(find.text('Add 1 page'));
  await tester.pumpAndSettle();
  return (await result)!.at;
}
