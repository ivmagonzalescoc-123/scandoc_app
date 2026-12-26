import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/documents_tab.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/theme.dart';
import 'package:scandoc/widgets/document_selection.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Gives the prepared scans one by one; null means the user cancelled.
class _Scanner extends CunningDocumentScannerPlatform {
  _Scanner(this.scans);

  final List<String?> scans;
  final modes = <AndroidScannerMode>[];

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
    modes.add(androidScannerMode);
    final path = scans.removeAt(0);
    return path == null ? null : ScanResult(images: [path]);
  }
}

class _Store extends DocumentsStore {
  _Store() : super(Storage(Directory.systemTemp), []);

  List<String>? sides;

  @override
  Future<ScanDocument> createFromCard(List<String> sides) {
    this.sides = sides;
    throw StateError('Nothing is saved in this test');
  }
}

void main() {
  Future<(_Scanner, _Store)> start(WidgetTester tester, List<String?> scans) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final scanner = _Scanner(scans), store = _Store();
    CunningDocumentScannerPlatform.instance = scanner;
    final api = Api(client: MockClient((_) async => http.Response('', 500)));
    final prefs = await SharedPreferences.getInstance();
    final membership = MembershipStore(api, prefs, null, null, null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<DocumentsStore>.value(value: store),
        ChangeNotifierProvider.value(value: membership),
        ChangeNotifierProvider(create: (_) => NewsStore(membership, prefs)),
      ],
      child: MaterialApp(theme: lightTheme, home: Scaffold(body: DocumentsTab(selection: DocumentSelection()))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ID card'));
    await tester.pumpAndSettle();
    return (scanner, store);
  }

  // The progress ring behind the questions never settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settle(tester);
  }

  testWidgets('one side takes one scan, without enhancing it', (tester) async {
    final (scanner, store) = await start(tester, ['front.jpg']);
    expect(scanner.modes, isEmpty);
    await tap(tester, 'One side');
    expect(store.sides, ['front.jpg']);
    expect(scanner.modes, [AndroidScannerMode.base]);
  });

  testWidgets('front and back go on one page, also when the back is cancelled first', (tester) async {
    final (scanner, store) = await start(tester, ['front.jpg', null, 'back.jpg']);
    await tap(tester, 'Front and back');
    expect(find.text('Front scanned'), findsOneWidget);
    // A tap beside the question must not skip the back.
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    await tap(tester, 'Scan the back');
    expect(find.text('The back isn’t scanned yet'), findsOneWidget);
    expect(store.sides, isNull);
    await tap(tester, 'Scan the back');
    expect(store.sides, ['front.jpg', 'back.jpg']);
    expect(scanner.modes, List.filled(3, AndroidScannerMode.base));
  });

  testWidgets('the front can still be used alone, and closing the choice scans nothing', (tester) async {
    final (scanner, store) = await start(tester, ['front.jpg']);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(scanner.modes, isEmpty);
    await tap(tester, 'ID card');
    await tap(tester, 'Front and back');
    await tap(tester, 'Use front only');
    expect(store.sides, ['front.jpg']);
  });
}
