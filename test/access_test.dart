import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/config.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/document_screen.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Someone without an account. Run with --dart-define=FREE_FOR_ALL=false to
/// check the Free plan instead.
void main() {
  Future<void> pump(WidgetTester tester, Widget screen) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final page = ScanPage(id: 'p', file: 'pages/p.png', width: 100, height: 140);
    final now = DateTime(2026);
    final doc = ScanDocument(id: 'd', name: 'Doc', createdAt: now, updatedAt: now, pages: [page]);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => DocumentsStore(Storage(Directory.systemTemp), [doc])),
        ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
      ],
      child: MaterialApp(home: screen),
    ));
    await tester.pump();
  }

  testWidgets('editing and watermark', (tester) async {
    await pump(tester, const DocumentScreen(docId: 'd'));
    expect(find.textContaining('watermark'), freeForAll ? findsNothing : findsOneWidget);
    expect(find.byIcon(Icons.lock), freeForAll ? findsNothing : findsOneWidget);

    await tester.tap(find.text('Edit'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Rotate'), freeForAll ? findsOneWidget : findsNothing);
    expect(find.text('Premium feature'), freeForAll ? findsNothing : findsOneWidget);
  });

  testWidgets('upgrade prompts', (tester) async {
    await pump(tester, const HomeScreen());
    expect(find.text('Upgrade'), freeForAll ? findsNothing : findsOneWidget);

    await tester.tap(find.text('Profile'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Using ScanDoc offline'), findsOneWidget);
    expect(find.textContaining('Premium'), freeForAll ? findsNothing : findsWidgets);
  });
}
