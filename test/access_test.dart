import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/config.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/document_screen.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/screens/page_editor_screen.dart';
import 'package:scandoc/services/ads.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Someone without an account, on the Free plan. Run with
/// --dart-define=FREE_FOR_ALL=true to check that everything is unlocked.
class _MemoryStorage extends Storage {
  _MemoryStorage() : super(Directory.systemTemp);

  @override
  Future<void> saveDocuments(List<ScanDocument> docs) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DocumentsStore store;

  /// [ads] is what the server said about them the last time, if anything.
  Future<void> pump(WidgetTester tester, Widget screen, {Map<String, bool>? ads}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      if (ads != null) 'scandoc.news': jsonEncode({'memos': <Object>[], 'banners': <Object>[], 'ads': ads}),
    });
    final prefs = await SharedPreferences.getInstance();
    final page = ScanPage(id: 'p', file: 'pages/p.png', width: 100, height: 140);
    final now = DateTime(2026);
    final doc = ScanDocument(id: 'd', name: 'Doc', createdAt: now, updatedAt: now, pages: [page]);
    store = DocumentsStore(_MemoryStorage(), [doc]);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
        ChangeNotifierProvider(create: (c) => NewsStore(c.read<MembershipStore>(), prefs)),
      ],
      child: MaterialApp(home: screen),
    ));
    await tester.pump();
  }

  testWidgets('editing and watermark', (tester) async {
    await pump(tester, const DocumentScreen(docId: 'd'));
    expect(find.text('Remove ScanDoc watermark'), freeForAll ? findsNothing : findsOneWidget);
    expect(find.text('Save pictures'), findsOneWidget);

    // Scanning more and joining PDFs are free. The button is in view without
    // scrolling.
    await tester.tap(find.text('Add pages'));
    await tester.pumpAndSettle();
    expect(find.text('Scan pages'), findsOneWidget);
    expect(find.text('Add PDFs'), findsOneWidget);
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.byIcon(Icons.lock)), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('All pages'));
    await tester.pumpAndSettle();
    await tester.longPress(find.bySemanticsLabel('Page 1'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock), freeForAll ? findsNothing : findsNWidgets(3));

    // Rotating is free, cutting is not.
    await tester.tap(find.text('Rotate'));
    await tester.pump();
    expect(store.byId('d')!.pages.single.rotation, 90);
    expect(find.text('Premium feature'), findsNothing);
    await tester.tap(find.text('Cut'));
    await tester.pumpAndSettle();
    expect(find.text('Premium feature'), freeForAll ? findsNothing : findsOneWidget);
  });

  testWidgets('Word and PowerPoint need Premium', (tester) async {
    await pump(tester, const DocumentScreen(docId: 'd'));
    for (final format in ['Word', 'PowerPoint']) {
      // Right in the bar, without a menu.
      await tester.tap(find.text(format));
      await tester.pumpAndSettle();
      expect(find.text('Premium feature'), freeForAll ? findsNothing : findsOneWidget);
      expect(find.text('Save as $format'), freeForAll ? findsOneWidget : findsNothing);
      if (freeForAll) {
        await tester.tapAt(const Offset(10, 10));
      } else {
        await tester.tap(find.text('Not now'));
      }
      await tester.pumpAndSettle();
    }
  });

  testWidgets('every filter is free', (tester) async {
    await pump(tester, const PageEditorScreen(docId: 'd', pageId: 'p', select: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    expect(find.text('Vivid'), findsOneWidget);
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.byIcon(Icons.lock)), findsNothing);
  });

  testWidgets('without the ad, Premium is the only way', (tester) async {
    await pump(tester, const DocumentScreen(docId: 'd'), ads: {'watermark': false, 'markup': true, 'translate': false});
    await tester.tap(find.text('Remove ScanDoc watermark'));
    await tester.pumpAndSettle();
    expect(find.text('Get Premium'), findsOneWidget);
    expect(find.text('Watch a short ad'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Each ad has its own switch.
    await tester.tap(find.text('Sign'));
    await tester.pumpAndSettle();
    expect(find.text('Get Premium'), findsOneWidget);
    expect(find.text('Watch a short ad'), findsOneWidget);
  }, skip: freeForAll);

  test('the opening ad is only for people without Premium, and off until an admin turns it on', () async {
    Future<bool> shows(Map<String, bool>? ads, {String plan = 'free', String role = 'user', bool agreed = true}) async {
      SharedPreferences.setMockInitialValues({
        if (ads != null) 'scandoc.news': jsonEncode({'memos': <Object>[], 'banners': <Object>[], 'ads': ads}),
      });
      final prefs = await SharedPreferences.getInstance();
      final user = ApiUser.fromJson({
        'id': 1,
        'name': 'Ana',
        'email': 'ana@example.com',
        'role': role,
        'terms_accepted': agreed,
        'membership': {'plan': plan, 'period': plan == 'free' ? null : 'permanent', 'expires_at': null},
      });
      final membership = MembershipStore(Api(), prefs, null, user, null);
      final news = NewsStore(membership, prefs);
      addTearDown(membership.dispose);
      return news.opensWithAd;
    }

    expect(await shows(null), isFalse);
    expect(await shows({'app_open': false}), isFalse);
    expect(await shows({'app_open': true}), isTrue);
    expect(await shows({'app_open': true}, plan: 'premium'), isFalse);
    expect(await shows({'app_open': true}, role: 'moderator'), isFalse);
    expect(await shows({'app_open': true}, agreed: false), isFalse);
  }, skip: freeForAll);

  test('the app opens when the opening ad fails', () async {
    addTearDown(() => OpeningAd.player = () async {});
    OpeningAd.player = () async => throw StateError('no internet');
    await expectLater(OpeningAd.show(), completes);
  });

  testWidgets('an ad removes the watermark from one export, if watched to the end', (tester) async {
    await pump(tester, const DocumentScreen(docId: 'd'));
    Future<void> watch(Future<bool> Function() ad) async {
      RewardedAds.player = ad;
      await tester.tap(find.text('Remove ScanDoc watermark'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Watch a short ad'));
      await tester.pumpAndSettle();
    }

    await watch(() async => throw AdUnavailableException());
    expect(find.text('The ad could not be shown'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await watch(() async => false);
    expect(store.byId('d')!.watermarkRemoved, isFalse);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await watch(() async => true);
    final doc = store.byId('d')!;
    expect(doc.watermarkRemoved, isTrue);
    expect(ScanDocument.fromJson(doc.toJson()).watermarkRemoved, isTrue);
    expect(find.text('Remove ScanDoc watermark'), findsNothing);
    // After that export it is back.
    await store.restoreWatermark({'d'});
    await tester.pump();
    expect(find.text('Remove ScanDoc watermark'), findsOneWidget);
  }, skip: freeForAll);

  testWidgets('upgrade prompts', (tester) async {
    await pump(tester, const HomeScreen());
    expect(find.text('Upgrade'), freeForAll ? findsNothing : findsOneWidget);
    // Importing a PDF is free; of the scan modes, book, whiteboard and ID photo are not.
    expect(find.byIcon(Icons.lock), freeForAll ? findsNothing : findsNWidgets(3));
    if (!freeForAll) {
      await tester.tap(find.text('Book'));
      await tester.pumpAndSettle();
      expect(find.text('Premium feature'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Profile'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Using ScanDoc offline'), findsOneWidget);
    expect(find.textContaining('Premium'), freeForAll ? findsNothing : findsWidgets);
  });
}
