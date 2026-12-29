import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/documents_tab.dart';
import 'package:scandoc/screens/opening_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/theme.dart';
import 'package:scandoc/widgets/document_selection.dart';
import 'package:scandoc/widgets/home_clip.dart';
import 'package:scandoc/widgets/paper_preview.dart';
import 'package:scandoc/widgets/wordmark.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A clip that counts how many of its pictures were decoded.
class _Clip implements ui.Codec {
  _Clip(this.picture, this.frameCount, this.work);

  final ui.Image picture;
  final Duration work;
  static int decoded = 0;

  /// Holds the next pictures back, like a phone that is busy with something else.
  static Completer<void>? busy;
  bool freed = false;

  @override
  final int frameCount;

  @override
  int get repetitionCount => -1;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    decoded++;
    final watch = Stopwatch()..start();
    while (watch.elapsed < work) {}
    await busy?.future;
    return _Frame(picture.clone());
  }

  @override
  void dispose() {
    expect(freed, isFalse);
    freed = true;
  }
}

class _Frame implements ui.FrameInfo {
  _Frame(this.image);

  @override
  final ui.Image image;

  @override
  Duration get duration => const Duration(milliseconds: 40);
}

void main() {
  group('the clip on the home page', () {
    late _Clip clip;
    late List<bool> opened;

    Future<void> show(
      WidgetTester tester, {
      Widget Function(Widget clip)? around,
      int pictures = 4,
      Duration work = Duration.zero,
    }) async {
      final picture = (await tester.runAsync(() => createTestImage(width: 16, height: 9)))!;
      addTearDown(picture.dispose);
      opened = [];
      _Clip.decoded = 0;
      final widget = HomeClip(
        open: ({required large}) async {
          opened.add(large);
          return clip = _Clip(picture, pictures, work);
        },
      );
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: around?.call(widget) ?? Center(child: widget))));
    }

    Future<void> run(WidgetTester tester, Duration time) async {
      for (var ms = 0; ms < time.inMilliseconds; ms += 20) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    /// Whether pictures were decoded in this time.
    Future<bool> plays(WidgetTester tester, {int ms = 200}) async {
      final before = _Clip.decoded;
      await run(tester, Duration(milliseconds: ms));
      return _Clip.decoded > before;
    }

    final shown = find.byKey(const ValueKey('clip'));

    testWidgets('loops for as long as someone looks at it', (tester) async {
      await show(tester);
      expect(opened, isEmpty, reason: 'It waits until the app has opened.');
      expect(find.text('Put a page\nin view'), findsOneWidget);
      await run(tester, const Duration(seconds: 2));
      expect(shown, findsOneWidget);
      // Each round takes 2.3 seconds with the pause before it.
      for (var round = 0; round < 5; round++) {
        final before = _Clip.decoded;
        await run(tester, const Duration(milliseconds: 2400));
        expect(_Clip.decoded - before, inInclusiveRange(4, 5));
        expect(shown, findsOneWidget);
      }
      expect(opened, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      expect(clip.freed, isTrue);
    });

    testWidgets('waits for a picture that is late, and never jumps back to the start', (tester) async {
      await show(tester, pictures: 100);
      await run(tester, const Duration(milliseconds: 2600));
      expect(find.text('Find the\nedges'), findsOneWidget);
      addTearDown(() => _Clip.busy = null);
      for (var i = 0; i < 2; i++) {
        final busy = _Clip.busy = Completer<void>();
        await run(tester, const Duration(milliseconds: 1500));
        final before = tester.widget<RawImage>(shown).image;
        await run(tester, const Duration(milliseconds: 500));
        expect(tester.widget<RawImage>(shown).image, same(before), reason: 'the last one stays');
        _Clip.busy = null;
        busy.complete();
        await run(tester, const Duration(milliseconds: 400));
        expect(tester.widget<RawImage>(shown).image, isNot(same(before)));
        expect(find.text('Put a page\nin view'), findsNothing);
      }
      expect(opened, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('draws nothing between two pictures', (tester) async {
      await show(tester);
      await run(tester, const Duration(milliseconds: 2500));
      expect(_Clip.decoded, greaterThan(1));
      // Only the picture itself asks for a frame, and not every turn of the screen.
      var frames = 0;
      for (var i = 0; i < 60; i++) {
        if (tester.binding.hasScheduledFrame) frames++;
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(frames, lessThan(5));
    });

    testWidgets('uses the small file on a small screen', (tester) async {
      addTearDown(tester.view.reset);
      for (final (width, large) in [(720.0, false), (1080.0, true)]) {
        tester.view.physicalSize = Size(width, width * 2);
        tester.view.devicePixelRatio = width / 360;
        await show(tester, around: (clip) => Padding(padding: const EdgeInsets.all(16), child: Center(child: clip)));
        await run(tester, const Duration(milliseconds: 2500));
        expect(opened, [large]);
        await tester.pumpWidget(const SizedBox());
        expect(clip.freed, isTrue);
      }
    });

    testWidgets('stands still while someone scrolls, and out of sight', (tester) async {
      await show(tester, around: (clip) => ListView(children: [clip, const SizedBox(height: 3000)]));
      await run(tester, const Duration(milliseconds: 2500));
      final finger = await tester.startGesture(const Offset(400, 300));
      await finger.moveBy(const Offset(0, -40));
      await tester.pump();
      await finger.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(await plays(tester, ms: 6000), isFalse);
      await finger.up();
      expect(await plays(tester, ms: 6000), isTrue);

      // Most of it is above the screen now, but it is still there.
      await tester.drag(find.byType(ListView), const Offset(0, -330));
      await run(tester, const Duration(seconds: 1));
      expect(find.byType(HomeClip, skipOffstage: false), findsOneWidget);
      expect(await plays(tester, ms: 6000), isFalse);
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      expect(await plays(tester, ms: 6000), isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stands still under a window, on another tab and in the background', (tester) async {
      var tab = 0;
      late StateSetter change;
      await show(
        tester,
        around: (clip) => StatefulBuilder(
          builder: (_, setState) {
            change = setState;
            return IndexedStack(index: tab, children: [clip, const Text('Another tab')]);
          },
        ),
      );
      await run(tester, const Duration(milliseconds: 2500));

      change(() => tab = 1);
      await tester.pump();
      expect(await plays(tester, ms: 6000), isFalse);
      change(() => tab = 0);
      await tester.pump();
      expect(await plays(tester, ms: 6000), isTrue);

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      showDialog<void>(context: navigator.context, builder: (_) => const Text('A window'));
      await tester.pump();
      expect(await plays(tester, ms: 6000), isFalse);
      navigator.pop();
      await tester.pump();
      expect(await plays(tester, ms: 6000), isTrue);

      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(await plays(tester, ms: 6000), isFalse);
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(await plays(tester, ms: 6000), isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('is only a picture when animations are turned off', (tester) async {
      await show(
        tester,
        around: (clip) => MediaQuery(data: const MediaQueryData(disableAnimations: true), child: Center(child: clip)),
      );
      await run(tester, const Duration(seconds: 10));
      expect(opened, isEmpty);
    });

    // These are last, because the phone isn't asked again until the app starts again.
    testWidgets('uses the small file when the large one takes too long', (tester) async {
      await show(tester, pictures: 100, work: const Duration(milliseconds: 28));
      await run(tester, const Duration(seconds: 5));
      expect(opened, [true, false]);
      expect(shown, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(tester);
      await run(tester, const Duration(seconds: 3));
      expect(opened, [false]);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('is a picture on a phone that is too slow for both', (tester) async {
      await show(tester, pictures: 100, work: const Duration(milliseconds: 50));
      await run(tester, const Duration(seconds: 5));
      expect(clip.freed, isTrue);
      expect(shown, findsNothing);
      expect(_Clip.decoded, lessThan(8));
      await show(tester, around: (clip) => Align(child: clip));
      await run(tester, const Duration(seconds: 10));
      expect(opened, isEmpty);
    });
  });

  group('the opening', () {
    Future<void> open(WidgetTester tester, Future<Widget> Function() load) =>
        tester.pumpWidget(Opening(load: load));

    testWidgets('shows the app after one pass of the line', (tester) async {
      await open(tester, () async => const MaterialApp(home: Text('Home')));
      await tester.pump();
      expect(find.text('Home'), findsNothing);
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.text('Home'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is OpeningPainter), findsNothing);
    });

    testWidgets('goes on until everything is loaded', (tester) async {
      final loaded = Completer<Widget>();
      await open(tester, () => loaded.future);
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.hasScheduledFrame, isTrue);
      }
      loaded.complete(const MaterialApp(home: Text('Home')));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('doesn’t move when animations are turned off', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(tester, () async => const MaterialApp(home: Text('Home')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Home'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is OpeningPainter), findsNothing);
    });

    testWidgets('says so when loading fails, and tries again', (tester) async {
      var tries = 0;
      await open(tester, () async {
        if (tries++ == 0) throw const FileSystemException('No space left');
        return const MaterialApp(home: Text('Home'));
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isA<FileSystemException>());
      expect(find.text('ScanDoc could not start'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    });

    test('ends with the page larger than any screen', () async {
      for (final size in const [Size(320, 480), Size(360, 800), Size(800, 360), Size(1280, 800), Size(600, 600)]) {
        final recorder = ui.PictureRecorder();
        OpeningPainter(
          scan: const AlwaysStoppedAnimation(1),
          open: const AlwaysStoppedAnimation(0.9999),
          below: 48,
        ).paint(Canvas(recorder), size);
        final image = await recorder.endRecording().toImage(size.width.toInt(), size.height.toInt());
        final pixels = (await image.toByteData())!;
        image.dispose();
        // Nothing covers the app anymore, not even in a corner.
        expect(pixels.buffer.asUint32List().every((p) => p == 0), isTrue, reason: '$size');
      }
    });
  });

  testWidgets('the name has the colors of the brand guide', (tester) async {
    for (final (theme, scan, doc) in [
      (lightTheme, const Color(0xFF0B1B3A), const Color(0xFF0891C2)),
      (darkTheme, const Color(0xFFFFFFFF), const Color(0xFF00C2EE)),
    ]) {
      await tester.pumpWidget(MaterialApp(theme: theme, home: const Wordmark()));
      await tester.pumpAndSettle();
      final words = (tester.widget<Text>(find.text('ScanDoc')).textSpan! as TextSpan).children!.cast<TextSpan>();
      expect([for (final w in words) (w.text, w.style!.color)], [('Scan', scan), ('Doc', doc)]);
    }
  });

  /// Shows the list of [docs] as someone without an account sees it.
  Future<void> Function({List<ScanDocument> docs, DocumentSelection? selection}) prepare(
    WidgetTester tester,
    SharedPreferences prefs,
  ) {
    final api = Api(client: MockClient((_) async => http.Response('', 500)));
    final membership = MembershipStore(api, prefs, null, null, null);
    return ({docs = const [], selection}) => tester.pumpWidget(MultiProvider(
          key: UniqueKey(),
          providers: [
            ChangeNotifierProvider<DocumentsStore>(create: (_) => DocumentsStore(Storage(Directory.systemTemp), docs)),
            ChangeNotifierProvider.value(value: membership),
            ChangeNotifierProvider(create: (_) => NewsStore(membership, prefs)),
          ],
          child: MaterialApp(
            theme: lightTheme,
            home: Scaffold(body: DocumentsTab(selection: selection ?? DocumentSelection())),
          ),
        ));
  }

  testWidgets('a long list only makes the rows on the screen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final docs = [
      for (var i = 0; i < 500; i++)
        ScanDocument(
          id: 'd$i',
          name: 'Scan $i',
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
          pages: const [],
          folder: i.isEven ? 'School' : null,
        ),
    ];
    final selection = DocumentSelection();
    final show = prepare(tester, await SharedPreferences.getInstance());
    int rows() => find.byType(DocumentPicture, skipOffstage: false).evaluate().length;
    await show(docs: docs, selection: selection);
    await tester.pump();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pump();
    expect(rows(), inInclusiveRange(4, 20));
    selection.addAll(docs);
    await tester.pump();
    expect(find.text('500 selected'), findsOneWidget);
    expect(rows(), inInclusiveRange(4, 20));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the home page fits on any phone and tablet, also with large text', (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final show = prepare(tester, await SharedPreferences.getInstance());
    tester.view.devicePixelRatio = 1;
    for (final width in const [320.0, 360.0, 412.0, 560.0, 592.0, 800.0, 1280.0]) {
      for (final text in const [1.0, 1.3, 1.4, 2.0]) {
        tester.view.physicalSize = Size(width, 800);
        tester.platformDispatcher.textScaleFactorTestValue = text;
        await show();
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$width wide, text $text');
        // The heading is there once: beside the figure, or on its own.
        expect(find.textContaining('ScanDoc finds the edges'), findsOneWidget, reason: '$width wide, text $text');
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
