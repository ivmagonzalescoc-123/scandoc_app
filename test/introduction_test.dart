import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/main.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/screens/introduction_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/widgets/introduction_picture.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _titles = ['Your phone is a scanner now', 'Sign without printing', 'Private stays private'];

void main() {
  Future<SharedPreferences> start(
    WidgetTester tester, {
    Size size = const Size(360, 760),
    double text = 1,
    bool still = false,
    bool introduce = true,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    if (still) {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    }
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = Api(client: MockClient((_) async => http.Response('', 500)));
    final membership = MembershipStore(api, prefs, null, null, null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => DocumentsStore(Storage(Directory.systemTemp), [])),
        ChangeNotifierProvider.value(value: membership),
        ChangeNotifierProvider(create: (_) => NewsStore(membership, prefs)),
      ],
      child: ScanDocApp(introduce: introduce),
    ));
    return prefs;
  }

  /// Tests draw every letter as a wide square, unless they get the real ones.
  Future<void> realLetters(WidgetTester tester) => tester.runAsync(() async {
        final file = File('assets/fonts/Figtree.ttf').readAsBytes();
        await (FontLoader('Figtree')..addFont(file.then(ByteData.sublistView))).load();
      });

  /// The home page has a clip that goes on, so it never settles.
  Future<void> leave(WidgetTester tester, String button) async {
    await tester.tap(find.text(button));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
  }

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
  }

  IntroductionPicture picture(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((paint) => paint.painter)
      .whereType<IntroductionPicture>()
      .single;

  testWidgets('first-timers see three pages before the home page, and only once', (tester) async {
    final prefs = await start(tester);
    expect(needsIntroduction(prefs, used: false), isTrue);
    expect(needsIntroduction(prefs, used: true), isFalse, reason: 'They used ScanDoc before there was an introduction.');
    for (final title in _titles) {
      expect(find.text(title), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
      if (title != _titles.last) await next(tester);
    }
    expect(find.text('Skip'), findsNothing);
    await leave(tester, 'Get started');
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(IntroductionScreen), findsNothing);
    expect(needsIntroduction(prefs, used: false), isFalse);
  });

  testWidgets('swiping and the back button go from page to page, and Skip ends it', (tester) async {
    final prefs = await start(tester);
    await tester.fling(find.byType(PageView), const Offset(-250, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text(_titles[1]), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(_titles[0]), findsOneWidget);
    expect(find.bySemanticsLabel('Page 1 of 3'), findsOneWidget);
    await leave(tester, 'Skip');
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(needsIntroduction(prefs, used: false), isFalse);
  });

  testWidgets('each part plays once, and then nothing is drawn any more', (tester) async {
    await start(tester);
    expect(picture(tester).scan.value, 0);
    await tester.pumpAndSettle();
    expect(picture(tester).scan.value, 1);
    expect(picture(tester).sign.value, 0);
    await next(tester);
    expect(picture(tester).sign.value, 1);
    await tester.fling(find.byType(PageView), const Offset(250, 0), 1000);
    await tester.pumpAndSettle();
    expect(picture(tester).scan.value, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('with animations off, every picture is finished at once', (tester) async {
    await start(tester, still: true);
    await tester.pump();
    expect(picture(tester).scan.value, 1);
    await tester.tap(find.text('Next'));
    await tester.pump();
    await tester.pump();
    expect(find.text(_titles[1]), findsOneWidget);
    expect(picture(tester).sign.value, 1);
  });

  testWidgets('it can be seen again from Settings', (tester) async {
    await start(tester, introduce: false);
    await tester.pump();
    await tester.tap(find.text('Settings').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Introduction'));
    await tester.pumpAndSettle();
    await next(tester);
    await next(tester);
    await leave(tester, 'Done');
    expect(find.byType(IntroductionScreen), findsNothing);
    expect(find.text('Introduction'), findsOneWidget);
  });

  for (final (name, size, letters) in const [
    ('a small phone', Size(320, 533), 1.0),
    ('a phone with large letters', Size(360, 690), 1.5),
    ('a small phone with the largest letters', Size(320, 533), 2.0),
    ('a phone held sideways', Size(740, 340), 1.3),
    ('a tablet', Size(800, 1232), 1.0),
    ('a tablet held sideways', Size(1280, 752), 1.0),
  ]) {
    testWidgets('it fits $name', (tester) async {
      await realLetters(tester);
      await start(tester, size: size, text: letters);
      final screen = Offset.zero & size;
      for (final title in _titles) {
        await tester.pumpAndSettle();
        final page = find.ancestor(of: find.text(title), matching: find.byType(Column)).first;
        // Only the largest letters on the smallest screen have to be scrolled.
        if (letters == 2) await tester.drag(page, const Offset(0, -500));
        await tester.pumpAndSettle();
        final words = tester.getRect(page), button = tester.getRect(find.byType(FilledButton));
        if (letters < 2) expect(screen.contains(words.topLeft), isTrue, reason: title);
        expect(words.bottom, lessThan(button.top - 12), reason: title);
        expect(screen.contains(button.bottomRight), isTrue, reason: title);
        if (title != _titles.last) await next(tester);
      }
    });
  }
}
