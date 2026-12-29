import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show ZipDecoder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/document_screen.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/screens/merge_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/document_lock.dart';
import 'package:scandoc/services/page_text.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/theme.dart';
import 'package:scandoc/widgets/common.dart';
import 'package:scandoc/widgets/filter_picker.dart';
import 'package:scandoc/widgets/folders.dart';
import 'package:scandoc/widgets/tool_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  DocumentLock.usualRounds = 1000;

  late Directory root;
  late DocumentsStore store;
  var shade = 0;

  /// A new document with a name, and photos that differ from all others.
  Future<ScanDocument> scan(String name, int pages) async {
    final photos = [
      for (var i = 0; i < pages; i++)
        (File('${root.path}/incoming-${++shade}.jpg')
              ..writeAsBytesSync(
                img.encodeJpg(img.Image(width: 60, height: 80)..clear(img.ColorRgb8(shade * 7 % 256, 120, shade))),
              ))
            .path,
    ];
    final doc = await store.createFromScan(photos);
    await store.rename(doc.id, name);
    for (final page in store.byId(doc.id)!.pages) {
      File('${root.path}/${textFileFor(page.file)}').writeAsStringSync('[["$name",5,5,50,5,5,15]]');
    }
    return store.byId(doc.id)!;
  }

  /// The page files that anyone could read.
  Set<String> readable() => {
        for (final f in Directory('${root.path}/pages').listSync())
          if (!f.path.endsWith('.lock') && !f.path.endsWith('.json')) 'pages/${f.uri.pathSegments.last}',
      };

  group('merging', () {
    setUp(() async {
      root = await Directory.systemTemp.createTemp('scandoc_merge');
      store = await DocumentsStore.load(Storage(root));
    });
    tearDown(() => root.delete(recursive: true));

    List<String> files(String id) => [for (final p in store.byId(id)!.pages) p.file];

    test('puts the pages after each other in a new document', () async {
      final a = await scan('A', 2), b = await scan('B', 1), c = await scan('C', 3);
      await store.setLayout(b.id, pageSize: PageSizeKey.letter);
      await store.setStamps({b.id: const Stamps(watermark: OwnWatermark(text: 'Draft'))});
      await store.removeWatermark(b.id);
      await store.rotatePages(a.id, {a.pages.first.id});

      final merged = await store.merge([b.id, a.id], keep: true);
      expect(files(merged.id), [...files(b.id), ...files(a.id)]);
      expect([for (final p in merged.pages) p.rotation], [0, 90, 0]);
      expect({for (final d in store.documents) for (final p in d.pages) p.id}, hasLength(9));
      expect((merged.pageSize, merged.stamps.watermark!.text), (PageSizeKey.letter, 'Draft'));
      final copy = (await store.copyToFolder([b.id], 'Work')).single;
      expect([merged.watermarkRemoved, copy.watermarkRemoved], [false, false], reason: 'one ad is for one export');
      expect(store.byId(b.id)!.watermarkRemoved, isTrue);
      await store.deleteDocuments({copy.id});
      expect(merged.name, startsWith('Merged 20'));
      expect([for (final d in store.documents) d.id], [merged.id, c.id, b.id, a.id]);

      // Neither loses anything through the other.
      await store.editPages(a.id, [a.pages.first.id], (p) => p.edits.withFilter(PageFilter.grayscale));
      await store.deleteDocuments({a.id, b.id});
      expect(readable(), {...files(merged.id), ...files(c.id)});
      store = await DocumentsStore.load(Storage(root));
      expect(files(merged.id), hasLength(3));
      await store.merge([merged.id, merged.id, c.id], keep: false);
      expect(store.documents.single.pages, hasLength(9));
      expect({for (final p in store.documents.single.pages) p.id}, hasLength(9));
      expect([for (final d in store.trash) d.id], unorderedEquals([merged.id, c.id]));
      await store.deleteDocuments({for (final d in [...store.documents, ...store.trash]) d.id});
      expect(readable(), isEmpty);
    });

    test('keeps the password of a locked one, and its pages secret', () async {
      final open = await scan('Open', 1), locked = await scan('Locked', 2), other = await scan('Other', 1);
      for (final (doc, password) in [(locked, 'Tama 123'), (other, 'Iba 1234')]) {
        await store.use(doc.id, () => store.lock(doc.id, password));
      }
      expect(readable(), files(open.id).toSet());
      await expectLater(store.merge([open.id, locked.id], keep: true), throwsStateError);
      expect(store.documents, hasLength(3));

      late String merged;
      await store.use(locked.id, () async {
        await store.use(other.id, () async {
          await store.open(locked.id, 'Tama 123');
          await store.open(other.id, 'Iba 1234');
          merged = (await store.merge([open.id, other.id, locked.id], keep: false)).id;
          await store.use(merged, () async {});
          expect(store.documents.single.id, merged);
        });
      });
      expect(store.isClosed(store.documents.single), isTrue);
      expect(readable(), files(open.id).toSet(), reason: 'it never had a password, and is in the trash');

      // The first one that is locked was the second document.
      store = await DocumentsStore.load(Storage(root));
      await store.use(merged, () async {
        expect(await store.open(merged, 'Tama 123'), isFalse);
        expect(await store.open(merged, 'Iba 1234'), isTrue);
        expect(readable(), files(merged).toSet());
        expect(files(merged), [...files(merged)]..removeWhere((f) => !File('${root.path}/$f').existsSync()));
        expect(files(merged), hasLength(4));
      });
      await store.deleteDocuments({merged, for (final d in store.trash) d.id});
      expect(Directory('${root.path}/pages').listSync(), isEmpty, reason: 'nothing is left of the three either');
    });
  });

  group('in the app', () {
    late List<ScanDocument> docs;

    /// What went to the share sheet, to Downloads and to the gallery.
    late List<(String, Uint8List)> shared, downloads;

    /// Name, pages and PDF of what went to the print window.
    late List<(String, int, Uint8List)> printed;
    late List<String> gallery;
    late int opened;
    String shareResult = 'com.example.mail';

    /// Runs before a download is finished, with its number.
    late Future<void> Function(int n) onDownload;

    /// Until screens, sheets and lists have stopped moving. The app never stops
    /// completely, because of the clip.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    /// Lets real files and isolates work until something is so.
    Future<void> until(WidgetTester tester, bool Function() done, {String? reason}) async {
      for (var i = 0; i < 300 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(done(), isTrue, reason: reason);
      await settle(tester);
    }

    Future<void> tap(WidgetTester tester, Finder what) async {
      await tester.tap(what);
      await tester.pump();
      await settle(tester);
    }

    /// Does something after the app did something itself.
    Future<void> finish(WidgetTester tester, Future<void> Function() action) async {
      var done = false;
      Object? error;
      unawaited(action().then((_) => done = true, onError: (Object e) {
        error = e;
        done = true;
      }));
      await until(tester, () => done);
      if (error case final e?) throw e;
    }

    Future<void> hold(WidgetTester tester, String name) async {
      await tester.longPress(find.text(name));
      await settle(tester);
    }

    Finder tool(String label) => find.widgetWithText(ToolButton, label);
    bool isOn(WidgetTester tester, String label) => tester.widget<ToolButton>(tool(label)).onTap != null;
    bool shows(Object what) => (what is Finder ? what : find.text('$what')).evaluate().isNotEmpty;

    /// The home screen with a document for each name. The last one is on top.
    Future<void> pump(
      WidgetTester tester,
      Map<String, int> pages, {
      bool premium = false,
      Size size = const Size(360, 780),
      double text = 1,
      bool dark = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('scandoc_selection');
        store = await DocumentsStore.load(Storage(root));
        docs = [for (final MapEntry(key: name, value: n) in pages.entries) await scan(name.trim(), n)];
      });
      shared = [];
      downloads = [];
      printed = [];
      gallery = [];
      opened = 0;
      shareResult = 'com.example.mail';
      onDownload = (_) async {};
      final channels = <MethodChannel, Future<Object?> Function(MethodCall call)>{
        const MethodChannel('plugins.flutter.io/path_provider'): (_) async => '${root.path}/cache',
        const MethodChannel('dev.fluttercommunity.plus/share'): (call) async {
          for (final path in (call.arguments as Map)['paths'] as List) {
            final file = File(path as String);
            shared.add((file.uri.pathSegments.last, file.readAsBytesSync()));
          }
          return shareResult;
        },
        const MethodChannel('gal'): (call) async {
          if (call.method != 'putImageBytes') return true;
          gallery.add((call.arguments as Map)['name'] as String);
          return null;
        },
        const MethodChannel('scandoc/files'): (call) async {
          if (call.method == 'showDownloads') {
            opened++;
            return true;
          }
          final file = call.arguments as Map;
          if (call.method == 'print') {
            printed.add((file['name'] as String, file['pages'] as int, File(file['path'] as String).readAsBytesSync()));
            return true;
          }
          expect(call.method, 'download');
          expect(file['type'], (file['name'] as String).endsWith('.zip') ? 'application/zip' : contains('application/'));
          downloads.add((file['name'] as String, File(file['path'] as String).readAsBytesSync()));
          await onDownload(downloads.length);
          return true;
        },
      };
      final messenger = tester.binding.defaultBinaryMessenger;
      channels.forEach(messenger.setMockMethodCallHandler);
      addTearDown(() {
        for (final channel in channels.keys) {
          messenger.setMockMethodCallHandler(channel, null);
        }
        try {
          root.deleteSync(recursive: true);
        } on FileSystemException {
          // Windows keeps pictures that are still loading.
        }
      });

      final user = {
        'id': 1,
        'name': 'Ana Cruz',
        'email': 'ana@example.com',
        'role': 'user',
        'membership': {'plan': 'premium', 'period': 'permanent', 'expires_at': null},
      };
      final api = Api(client: MockClient((_) async => http.Response(jsonEncode(user), 200)));
      final membership = MembershipStore(api, prefs, premium ? 't' : null, premium ? ApiUser.fromJson(user) : null, null);
      await tester.pumpWidget(MultiProvider(
        key: UniqueKey(),
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider.value(value: membership),
          ChangeNotifierProvider(create: (_) => NewsStore(membership, prefs)),
        ],
        child: MaterialApp(
          theme: dark ? darkTheme : lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text), disableAnimations: true),
            child: child!,
          ),
          home: const HomeScreen(),
        ),
      ));
      await tester.pump();
      // The documents are below what someone can scan.
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -3000));
      await settle(tester);
    }

    testWidgets('holding a document selects it, and the three dots open its menu', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 2, 'Diploma': 1});
      Rect card(String name) => tester.getRect(find.ancestor(of: find.text(name), matching: find.byType(Card)));
      final places = [for (final doc in docs) card(doc.name)];

      await hold(tester, 'Contract');
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.text('Save PDF'), findsNothing);
      expect(find.byTooltip('Download, share and more'), findsNothing);
      expect(find.text('Profile'), findsNothing);
      expect([for (final doc in docs) card(doc.name)], places, reason: 'nothing moves away from the finger');
      expect(find.byIcon(Icons.check_circle), findsOneWidget);

      await tap(tester, find.text('Rent'));
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.byType(DocumentScreen), findsNothing);
      await tap(tester, find.text('Contract'));
      expect(find.text('1 selected'), findsOneWidget);
      expect([for (final l in ['Save', 'Share', 'Merge', 'Delete']) isOn(tester, l)], [true, true, false, true]);

      await tap(tester, find.text('Select all'));
      expect(find.text('3 selected'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNWidgets(3));
      expect(isOn(tester, 'Merge'), isTrue);
      await tap(tester, find.text('Unselect all'));
      expect(find.text('None selected'), findsOneWidget);
      expect([for (final l in ['Save', 'Share', 'Merge', 'Delete']) isOn(tester, l)], everyElement(isFalse));

      await tap(tester, find.byTooltip('Stop selecting'));
      expect(find.text('Recent documents'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);
      expect(tool('Delete'), findsNothing);
      await tap(tester, find.byTooltip('Download, share and more').first);
      expect(find.text('Save PDF'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);

      // Without holding, and closed by the phone's back button.
      await tap(tester, find.text('Select'));
      expect(find.text('None selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text('Recent documents'), findsOneWidget);
      await tap(tester, find.text('Rent'));
      expect(find.byType(DocumentScreen), findsOneWidget);
    });

    testWidgets('the bar stays while scrolling', (tester) async {
      await pump(tester, {for (var i = 0; i < 20; i++) 'Scan $i': 1});
      await hold(tester, 'Scan 0');
      Offset bar() => tester.getTopLeft(find.text('1 selected').hitTestable());
      final top = bar();
      expect(top.dy, lessThan(60));
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 500));
      await settle(tester);
      expect(find.text('Scan 0').hitTestable(), findsNothing);
      expect(bar(), top);
      // At the top of the page it is where the title of the list was.
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 5000));
      await settle(tester);
      expect(bar().dy, greaterThan(400));
      expect(tool('Delete'), findsOneWidget);
    });

    testWidgets('deletes only the selected documents, after asking once', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1, 'Diploma': 1, 'Receipt': 1, 'Letter': 1});
      await hold(tester, 'Rent');
      for (final name in ['Contract', 'Diploma', 'Letter']) {
        await tap(tester, find.text(name));
      }
      await tap(tester, tool('Delete'));
      expect(find.text('Delete 4 documents?'), findsOneWidget);
      expect(
        find.text('“Rent”, “Contract” and 2 others will go to the trash. You can put them back for 30 days.'),
        findsOneWidget,
      );
      await tap(tester, find.text('Cancel'));
      expect(find.text('4 selected'), findsOneWidget);

      await tap(tester, tool('Delete'));
      await tap(tester, find.widgetWithText(TextButton, 'Delete'));
      await until(tester, () => shows('Recent documents'));
      expect(store.documents.single.name, 'Receipt');
      expect(readable(), hasLength(5));
      expect(find.text('Profile'), findsOneWidget);

      // The wrong ones? They come back at once.
      expect(find.text('4 documents moved to the trash'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      await until(tester, () => store.documents.length == 5);
      expect(store.trash, isEmpty);
    });

    testWidgets('saves a PDF of each in Downloads, without asking where', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 2, 'Diploma': 1});
      await hold(tester, 'Contract');
      await tap(tester, find.text('Rent'));
      await tap(tester, tool('Save'));
      expect(find.text('Save 2 documents as'), findsOneWidget);
      await tap(tester, find.text('PDF').last);
      await until(tester, () => shows('2 PDFs saved in Downloads > ScanDoc'));
      expect([for (final (name, _) in downloads) name], ['Contract.pdf', 'Rent.pdf']);
      for (final (_, pdf) in downloads) {
        expect(latin1.decode(pdf), allOf(startsWith('%PDF'), isNot(contains('/Encrypt'))));
      }
      expect(find.text('Recent documents'), findsOneWidget);
      expect(Directory('${root.path}/cache/exports').listSync(), isEmpty);
      await tap(tester, find.text('Show'));
      expect(opened, 1);
    });

    testWidgets('what could not be saved stays selected', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1, 'Diploma': 1});
      onDownload = (n) async => n < 2 ? null : throw PlatformException(code: 'save_failed', message: 'No space left');
      await hold(tester, 'Rent');
      await tap(tester, find.text('Select all'));
      await tap(tester, tool('Save'));
      await tap(tester, find.text('PDF').last);
      await until(tester, () => shows('Could not save “Contract”'));
      expect(find.textContaining('PDF saved in Downloads > ScanDoc. The others are still selected.'), findsOneWidget);
      expect(find.textContaining('No space left'), findsOneWidget);
      expect(downloads, hasLength(2));
      await tap(tester, find.text('OK'));
      expect(find.text('2 selected'), findsOneWidget);
    });

    testWidgets('saving can be stopped, and goes on later', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1, 'Diploma': 1});
      final first = Completer<void>();
      onDownload = (n) => n == 1 ? first.future : Future.value();
      await hold(tester, 'Rent');
      await tap(tester, find.text('Select all'));
      await tap(tester, tool('Save'));
      await tap(tester, find.text('PDF').last);
      await until(tester, () => downloads.length == 1);
      expect(find.text('1 of 3: Building PDF…'), findsOneWidget);
      await tap(tester, find.text('Stop'));
      expect(find.text('Stopping…'), findsOneWidget);
      first.complete();
      await until(tester, () => shows('PDF saved in Downloads > ScanDoc. The others are still selected.'));
      expect(find.text('2 selected'), findsOneWidget);

      await tap(tester, tool('Save'));
      await tap(tester, find.text('PDF').last);
      await until(tester, () => downloads.length == 3 && shows('Recent documents'));
      expect([for (final (name, _) in downloads) name], ['Rent.pdf', 'Contract.pdf', 'Diploma.pdf']);
    });

    testWidgets('saves every page as a picture', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 2});
      await hold(tester, 'Rent');
      await tap(tester, find.text('Contract'));
      await tap(tester, tool('Save'));
      await tap(tester, find.text('Pictures'));
      await until(tester, () => shows('3 pictures saved to your gallery'));
      expect(gallery, ['Rent 1', 'Contract 1', 'Contract 2']);
      expect(find.text('Recent documents'), findsOneWidget);
    });

    testWidgets('shares them together, each with its own name', (tester) async {
      // Two with the same name, as the map can't have.
      await pump(tester, {'Rent': 1, 'Rent ': 2});
      await tester.longPress(find.text('Rent').first);
      await settle(tester);
      await tap(tester, find.text('Select all'));

      // Someone who changes their mind doesn't have to select them again.
      shareResult = '';
      await tap(tester, tool('Share'));
      expect(find.text('Share 2 documents as'), findsOneWidget);
      await tap(tester, find.text('PDF').last);
      await until(tester, () => shared.length == 2);
      expect([for (final (name, _) in shared) name], ['Rent.pdf', 'Rent (2).pdf']);
      expect(shared.first.$2, isNot(shared.last.$2));
      expect(find.text('2 selected'), findsOneWidget);

      shared.clear();
      shareResult = 'com.example.mail';
      await tap(tester, tool('Share'));
      await tap(tester, find.text('Pictures'));
      await until(tester, () => shared.isNotEmpty && shows('Recent documents'));
      expect({for (final (name, _) in shared) name}, {'Rent 1.jpg', 'Rent 2.jpg', 'Rent 1 (2).jpg'});
      expect(Directory('${root.path}/cache/exports').listSync(), isEmpty);
    });

    testWidgets('an ad is for one export, once it was really saved or shared', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1});
      bool clean() => store.byId(docs.first.id)!.watermarkRemoved;
      Future<void> share(Finder what) async {
        shared.clear();
        await tap(tester, tool('Share'));
        await tap(tester, what);
        // Selecting ends by itself, unless they changed their mind.
        await until(tester, () => shared.isNotEmpty && (shareResult.isEmpty || shows('Recent documents')));
      }

      await finish(tester, () => store.removeWatermark(docs.first.id));
      await hold(tester, 'Rent');
      shareResult = '';
      await share(find.text('PDF').last);
      expect(clean(), isTrue, reason: 'they changed their mind');

      shareResult = 'com.example.mail';
      await share(find.text('Pictures'));
      expect(clean(), isTrue, reason: 'pictures never have the watermark');

      await hold(tester, 'Rent');
      await share(find.text('PDF').last);
      await until(tester, () => !clean());

      await finish(tester, () => store.removeWatermark(docs.first.id));
      await hold(tester, 'Rent');
      await tap(tester, tool('Save'));
      await tap(tester, find.text('PDF').last);
      await until(tester, () => downloads.isNotEmpty && !clean());
    });

    testWidgets('merges them in the order someone chooses, for free', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 2, 'Diploma': 3});
      List<String> order() {
        final names = [for (final doc in docs) doc.name];
        return names..sort((a, b) => tester.getTopLeft(find.text(a)).dy.compareTo(tester.getTopLeft(find.text(b)).dy));
      }

      await tap(tester, find.text('Select'));
      await tap(tester, find.text('Select all'));
      await tap(tester, tool('Merge'));
      expect(find.text('Merge 3 documents'), findsOneWidget);
      expect(order(), ['Rent', 'Contract', 'Diploma'], reason: 'in the order they were made');
      await tap(tester, find.byTooltip('Turn the order around'));
      expect(order(), ['Diploma', 'Contract', 'Rent']);

      // Drags the last one to the top.
      final drag = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_handle).last));
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 20; i++) {
        await drag.moveBy(const Offset(0, -12));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await drag.up();
      await settle(tester);
      expect(order(), ['Rent', 'Diploma', 'Contract']);

      expect(find.text('They stay in your list'), findsOneWidget);
      await tap(tester, find.byType(Switch));
      expect(find.text('They go to the trash after merging'), findsOneWidget);
      await tap(tester, find.text('Merge into one with 6 pages'));
      await until(tester, () => shows(find.byType(DocumentScreen)));
      final merged = store.documents.single;
      expect(find.text(merged.name), findsWidgets);
      expect(
        [for (final p in merged.pages) p.file],
        [for (final doc in [docs[0], docs[2], docs[1]]) for (final p in doc.pages) p.file],
      );
      expect(readable(), hasLength(6));
      await tester.pageBack();
      await until(tester, () => shows('Recent documents'));
      expect(find.text('Profile'), findsOneWidget);
    });

    testWidgets('asks for the password of every locked document first', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1, 'Diploma': 1}, premium: true);
      await tester.runAsync(() async {
        await store.use(docs[1].id, () => store.lock(docs[1].id, 'Tama 123'));
        await store.use(docs[2].id, () => store.lock(docs[2].id, 'Iba 1234'));
      });
      await tester.pump();
      bool closed() => store.documents.where((d) => d.lock != null).every(store.isClosed) && readable().length == 1;
      Future<void> enter(String name, String password) async {
        await until(tester, () => shows('“$name” is locked.'));
        await tester.enterText(find.byType(PasswordField), password);
        await tester.pump();
        await tap(tester, find.widgetWithText(TextButton, 'Open'));
      }

      await hold(tester, 'Rent');
      await tap(tester, find.text('Contract'));
      await tap(tester, find.text('Diploma'));
      await tap(tester, tool('Share'));
      await tap(tester, find.text('PDF').last);
      await enter('Contract', 'Tama 123');
      await until(tester, () => shows('“Diploma” is locked.'));
      await tap(tester, find.text('Cancel'));
      await until(tester, closed);
      expect(shared, isEmpty);
      expect(find.text('3 selected'), findsOneWidget);

      await tap(tester, tool('Share'));
      await tap(tester, find.text('PDF').last);
      await enter('Contract', 'Tama 123');
      await enter('Diploma', 'Iba 1234');
      await until(tester, () => shared.length == 3 && closed());
      expect(
        [for (final (name, pdf) in shared) (name, latin1.decode(pdf).contains('/CFM/AESV3'))],
        [('Rent.pdf', false), ('Contract.pdf', true), ('Diploma.pdf', true)],
      );

      // Pictures can't have a password.
      shared.clear();
      await hold(tester, 'Rent');
      await tap(tester, find.text('Contract'));
      await tap(tester, tool('Share'));
      await tap(tester, find.text('Pictures'));
      await enter('Contract', 'Tama 123');
      await until(tester, () => shows('Without the password'));
      expect(find.textContaining('and “Contract” is locked'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      await until(tester, closed);
      expect(shared, isEmpty);

      // Together they get the password of the one that has one.
      await tap(tester, tool('Merge'));
      await enter('Contract', 'Tama 123');
      await until(tester, () => shows(find.byType(MergeScreen)));
      expect(find.textContaining('gets the password of “Contract”'), findsOneWidget);
      await tap(tester, find.text('Merge into one with 2 pages'));
      await until(tester, () => shows('2 pages, locked again when you leave'));
      await tester.pageBack();
      await until(tester, closed);
      expect(store.documents, hasLength(4));
      expect((store.documents.first.pageCount, store.documents.first.lock != null), (2, true));

      // They can be deleted without.
      await hold(tester, 'Contract');
      await tap(tester, find.text('Diploma'));
      await tap(tester, tool('Delete'));
      await tap(tester, find.widgetWithText(TextButton, 'Delete'));
      await until(tester, () => shows('Recent documents') && closed());
      expect(store.documents, hasLength(2));
      final merged = store.documents.first.name;
      await tap(tester, find.text(merged));
      await enter(merged, 'Tama 123');
      await until(tester, () => shows('2 pages, locked again when you leave'));
      await tester.pageBack();
      await until(tester, closed);
    });

    testWidgets('packs a PDF of each in one ZIP file', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 2});
      await hold(tester, 'Rent');
      await tap(tester, find.text('Contract'));
      await tap(tester, tool('Save'));
      await tap(tester, find.text('ZIP file'));
      await until(tester, () => shows('ZIP file saved in Downloads > ScanDoc'));
      final (name, bytes) = downloads.single;
      expect(name, allOf(startsWith('ScanDoc 20'), endsWith('.zip')));
      List<String> inside(Uint8List zip) => [for (final file in ZipDecoder().decodeBytes(zip)) file.name];
      expect(inside(bytes), ['Rent.pdf', 'Contract.pdf']);
      expect(latin1.decode(ZipDecoder().decodeBytes(bytes).first.content), startsWith('%PDF'));

      await hold(tester, 'Contract');
      await tap(tester, tool('Share'));
      await tap(tester, find.text('ZIP file'));
      await until(tester, () => shared.isNotEmpty);
      expect(shared.single.$1, 'Contract.zip');
      expect(inside(shared.single.$2), ['Contract.pdf']);
      expect(Directory('${root.path}/cache/exports').listSync(), isEmpty);
    });

    testWidgets('saves a Word or PowerPoint file of each, with Premium', (tester) async {
      await pump(tester, {'Rent': 1});
      await hold(tester, 'Rent');
      await tap(tester, tool('Save'));
      await tap(tester, find.text('Word'));
      expect(find.text('Premium feature'), findsOneWidget);
      await tap(tester, find.text('Not now'));
      expect(downloads, isEmpty);
      await tester.pumpWidget(const SizedBox());

      await pump(tester, {'Rent': 1, 'Photo': 1, 'Contract': 2}, premium: true);
      File('${root.path}/${textFileFor(docs[1].pages.single.file)}').writeAsStringSync('[]');
      await hold(tester, 'Rent');
      await tap(tester, find.text('Select all'));
      await tap(tester, tool('Save'));
      await tap(tester, find.text('Word'));
      await until(tester, () => shows('No text found'));
      expect(find.textContaining('any text in “Photo”'), findsOneWidget);
      expect([for (final (name, _) in downloads) name], ['Rent.docx', 'Contract.docx']);
      await tap(tester, find.text('OK'));
      expect(find.text('1 selected'), findsOneWidget);

      downloads.clear();
      await tap(tester, tool('Save'));
      await tap(tester, find.text('PowerPoint'));
      await until(tester, () => downloads.isNotEmpty && shows('Recent documents'));
      expect(downloads.single.$1, 'Photo.pptx');
    });

    testWidgets('prints all pages together', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 2});
      await tester.runAsync(() => store.use(docs[1].id, () => store.lock(docs[1].id, 'Tama 123')));
      await tester.pump();
      await hold(tester, 'Rent');
      await tap(tester, find.text('Contract'));
      await tap(tester, tool('More'));
      await tap(tester, find.text('Print'));
      await until(tester, () => shows('“Contract” is locked.'));
      await tester.enterText(find.byType(PasswordField), 'Tama 123');
      await tester.pump();
      await tap(tester, find.widgetWithText(TextButton, 'Open'));
      await until(tester, () => printed.isNotEmpty);
      final (name, pages, pdf) = printed.single;
      expect((name, pages), ('ScanDoc, 2 documents', 3));
      // The print window can't open a PDF with a password.
      expect(latin1.decode(pdf), allOf(startsWith('%PDF'), isNot(contains('/Encrypt'))));
      expect(find.text('2 selected'), findsOneWidget);
    });

    testWidgets('gives them one name, with numbers', (tester) async {
      await pump(tester, {'Rent': 1, 'Diploma': 1, 'Letter': 1, 'Passport': 1});
      await hold(tester, 'Letter');
      for (final name in ['Rent', 'Diploma', 'Passport']) {
        await tap(tester, find.text(name));
      }
      await tap(tester, tool('More'));
      await tap(tester, find.text('Rename'));
      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Rename')).onPressed, isNull);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), ' Contract ');
      await tester.enterText(find.widgetWithText(TextField, 'First number'), '3');
      await tester.pump();
      expect(find.text('Contract 3'), findsOneWidget);
      expect(find.text('Now “Letter”'), findsOneWidget);
      expect(find.text('… up to Contract 6'), findsOneWidget);
      await tap(tester, find.widgetWithText(TextButton, 'Rename'));
      await until(tester, () => shows('4 documents renamed'));
      expect([for (final doc in docs) store.byId(doc.id)!.name], ['Contract 4', 'Contract 5', 'Contract 3', 'Contract 6']);
      expect(find.text('Recent documents'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      await until(tester, () => shows('Letter'));
      expect([for (final doc in docs) store.byId(doc.id)!.name], ['Rent', 'Diploma', 'Letter', 'Passport']);
      expect([for (final doc in docs) store.byId(doc.id)!.updatedAt], [for (final doc in docs) doc.updatedAt]);
    });

    testWidgets('locks them with one password', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1, 'Diploma': 1});
      await tester.runAsync(() => store.use(docs[2].id, () => store.lock(docs[2].id, 'Iba 1234')));
      await tester.pump();
      final before = store.byId(docs[2].id)!.lock!.id;
      await hold(tester, 'Rent');
      await tap(tester, find.text('Select all'));
      await tap(tester, tool('More'));
      await tap(tester, find.text('Lock with a password'));
      expect(find.text('Lock 2 documents'), findsOneWidget);
      expect(find.textContaining('1 document with a password already keeps it.'), findsOneWidget);
      await tester.enterText(find.byType(PasswordField).first, 'Tama 123');
      await tester.enterText(find.byType(PasswordField).last, 'Tama 123');
      await tester.pump();
      await tap(tester, find.widgetWithText(TextButton, 'Lock'));
      await until(tester, () => shows('2 documents locked'));
      expect(store.documents.every(store.isClosed), isTrue);
      expect(readable(), isEmpty);
      expect(store.byId(docs[2].id)!.lock!.id, before);
      expect({for (final doc in store.documents) doc.lock!.id}, hasLength(3));
      // The message at the bottom goes away.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      for (final name in ['Rent', 'Contract']) {
        await tap(tester, find.text(name));
        await until(tester, () => shows('“$name” is locked.'));
        await tester.enterText(find.byType(PasswordField), 'Tama 123');
        await tester.pump();
        await tap(tester, find.widgetWithText(TextButton, 'Open'));
        await until(tester, () => shows('1 page, locked again when you leave'));
        await tester.pageBack();
        await until(tester, () => store.documents.every(store.isClosed) && readable().isEmpty);
      }
    });

    testWidgets('gives them all the same filter, watermark and page numbers', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 2});
      await tester.runAsync(() => store.editPages(
            docs[1].id,
            [docs[1].pages.last.id],
            (page) => page.edits.withFilter(PageFilter.lighten),
          ));
      await tester.pump();
      await hold(tester, 'Rent');
      await tap(tester, find.text('Contract'));
      await tap(tester, tool('More'));
      await tap(tester, find.text('Filter'));
      expect(find.text('Filter 2 documents, 3 pages'), findsOneWidget);
      // One picture of the first page for each of them.
      final pictures = find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage);
      await until(tester, () => pictures.evaluate().length == PageFilter.values.length);
      await tap(tester, find.text('B&W'));
      await until(tester, () => shows('B&W on 3 pages'));
      Iterable<ScanDocument> now() => docs.map((doc) => store.byId(doc.id)!);
      List<PageFilter> filters() => [for (final doc in now()) for (final p in doc.pages) p.edits.filter];
      expect(filters(), everyElement(PageFilter.blackWhite));
      await tap(tester, find.text('Undo'));
      await until(tester, () => filters().last == PageFilter.lighten && !shows(find.byType(AlertDialog)));
      expect(filters(), [PageFilter.original, PageFilter.original, PageFilter.lighten]);

      await hold(tester, 'Rent');
      await tap(tester, find.text('Contract'));
      await tap(tester, tool('More'));
      await tap(tester, find.text('Watermark and page numbers'));
      await until(tester, () => shows('For 2 documents'));
      await tap(tester, find.widgetWithText(TextButton, 'Save'));
      await until(tester, () => shows('Saved for 2 documents'));
      expect([for (final doc in now()) doc.stamps.watermark?.text], ['COPY', 'COPY']);
      expect(find.text('Recent documents'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      await until(tester, () => now().every((doc) => doc.stamps.isNone));
    });

    testWidgets('puts documents back in their own folders when moving is undone', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1, 'Diploma': 1});
      await tester.runAsync(() => store.setFolders({docs[0].id: 'Home', docs[1].id: 'Work'}));
      await settle(tester);
      List<String?> folders() => [for (final doc in docs) store.byId(doc.id)!.folder];
      await hold(tester, 'Rent');
      await tap(tester, find.text('Select all'));
      await tap(tester, tool('Folder'));
      await tap(tester, find.widgetWithText(ListTile, 'Work'));
      await until(tester, () => shows('3 documents moved to “Work”'));
      expect(folders(), ['Work', 'Work', 'Work']);
      await tap(tester, find.text('Undo'));
      await until(tester, () => shows(find.widgetWithText(ChoiceChip, 'Home  1')));
      expect(folders(), ['Home', 'Work', null]);
    });

    testWidgets('copies go in a folder while the documents stay, also locked ones', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 2});
      final rent = docs[0].id, contract = docs[1].id;
      await tester.runAsync(() async {
        await store.setFolders({rent: 'Home', contract: 'Work'});
        await store.use(contract, () => store.lock(contract, 'Tama 123'));
      });
      await settle(tester);
      await hold(tester, 'Rent');
      await tap(tester, find.text('Select all'));
      await tap(tester, tool('Folder'));
      await tap(tester, find.text('Copy'));
      expect(find.textContaining('the folder gets a copy of each'), findsOneWidget);
      await tap(tester, find.widgetWithText(ListTile, 'Work'));
      await until(tester, () => shows('2 documents copied to “Work”'));
      List<String> inFolder(String folder) =>
          [for (final d in store.documents) if (d.folder == folder) d.name]..sort();
      expect(inFolder('Home'), ['Rent']);
      expect(inFolder('Work'), ['Contract', 'Contract (copy)', 'Rent']);

      // Each opens on its own, and changing one leaves the other alone.
      final copy = store.documents.firstWhere((d) => d.name == 'Contract (copy)').id;
      await finish(tester, () => store.use(copy, () async {
            expectSync(await store.open(copy, 'Tama 123'), isTrue);
            expectSync(store.isClosed(store.byId(contract)!), isTrue);
            await store.removePages(copy, {store.byId(copy)!.pages.first.id});
          }));
      await finish(tester, () => store.use(contract, () async {
            expectSync(await store.open(contract, 'Tama 123'), isTrue);
            expectSync(store.byId(contract)!.pages, hasLength(2));
          }));
      expect(store.byId(copy)!.pageCount, 1);

      // Deleting the first keeps the pages of its copy.
      final rentCopy = store.documents.firstWhere((d) => d.name == 'Rent' && d.folder == 'Work');
      await finish(tester, () => store.deleteDocument(rent));
      expect(File('${root.path}/${rentCopy.pages.single.file}').existsSync(), isTrue);
    });

    testWidgets('copying can be undone', (tester) async {
      await pump(tester, {'Rent': 1});
      await hold(tester, 'Rent');
      await tap(tester, tool('Folder'));
      await tap(tester, find.text('Copy'));
      await tap(tester, find.text('No folder'));
      await until(tester, () => shows('Rent (copy)') && shows('Undo'));
      await tap(tester, find.text('Undo'));
      await until(tester, () => !shows('Rent (copy)'));
      expect(store.documents.single.name, 'Rent');
      expect(File('${root.path}/${docs.single.pages.single.file}').existsSync(), isTrue);
    });

    testWidgets('folders keep documents together', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1, 'Diploma': 1});
      expect(find.byType(FolderRow), findsNothing, reason: 'there is nothing to choose yet');
      await hold(tester, 'Rent');
      await tap(tester, find.text('Contract'));
      await tap(tester, tool('Folder'));
      expect(find.text('Move or copy 2 documents to'), findsOneWidget);
      expect(find.text('No folder'), findsNothing);
      await tap(tester, find.text('New folder'));
      await tester.enterText(find.byType(TextField), 'Bahay');
      await tap(tester, find.widgetWithText(TextButton, 'Save'));
      await until(tester, () => shows('2 documents moved to “Bahay”'));

      await tap(tester, find.widgetWithText(ChoiceChip, 'Bahay  2'));
      expect(find.text('Diploma'), findsNothing);
      expect(find.text('Rent'), findsOneWidget);
      await tap(tester, find.text('Select'));
      await tap(tester, find.text('Select all'));
      expect(find.text('2 selected'), findsOneWidget, reason: 'not the documents out of sight');
      await tap(tester, find.byTooltip('Stop selecting'));

      // The other one goes in the same folder, whatever its capitals.
      await tap(tester, find.widgetWithText(ChoiceChip, 'All'));
      expect(find.textContaining('Bahay · 1 page'), findsNWidgets(2));
      await hold(tester, 'Diploma');
      await tap(tester, tool('Folder'));
      await tap(tester, find.text('New folder'));
      await tester.enterText(find.byType(TextField), ' bahay');
      await tap(tester, find.widgetWithText(TextButton, 'Save'));
      await until(tester, () => shows('Moved to “Bahay”'));
      await tap(tester, find.widgetWithText(ChoiceChip, 'Bahay  3'));
      await tap(tester, find.byTooltip('Rename or remove the folder'));
      await tap(tester, find.text('Rename the folder'));
      await tester.enterText(find.byType(TextField), 'Home');
      await tap(tester, find.widgetWithText(TextButton, 'Save'));
      await until(tester, () => shows(find.widgetWithText(ChoiceChip, 'Home  3')));
      expect(store.folders, ['Home']);
      await tap(tester, find.byTooltip('Rename or remove the folder'));
      await tap(tester, find.text('Remove the folder'));
      await until(tester, () => shows('Recent documents'));
      expect(find.byType(FolderRow), findsNothing);
      expect(store.documents, hasLength(3));
    });

    testWidgets('the trash gives them back, or deletes them for good', (tester) async {
      await pump(tester, {'Rent': 1, 'Contract': 1, 'Diploma': 1});
      await tester.runAsync(() => store.moveToTrash({for (final doc in docs) doc.id}));
      await settle(tester);
      expect(find.text('No documents yet'), findsOneWidget);
      await tap(tester, find.text('Open the trash'));
      expect(find.text('1 page, 30 days left'), findsNWidgets(3));
      final rent = find.ancestor(of: find.text('Rent'), matching: find.byType(Card));
      await tap(tester, find.descendant(of: rent, matching: find.text('Put back')));
      await until(tester, () => shows('“Rent” is back in your list'));
      expect(store.documents.single.name, 'Rent');

      await tap(tester, find.text('Contract'));
      expect(find.text('In your list'), findsOneWidget);
      await tap(tester, find.text('Delete forever'));
      expect(find.text('“Contract” can’t be put back after this.'), findsOneWidget);
      await tap(tester, find.widgetWithText(TextButton, 'Delete forever'));
      await until(tester, () => store.trash.length == 1 && readable().length == 2);
      await tap(tester, find.text('Empty the trash'));
      await tap(tester, find.widgetWithText(TextButton, 'Delete forever'));
      await until(tester, () => shows(find.textContaining('The trash is empty')) && readable().length == 1);
      await tester.pageBack();
      await settle(tester);
      expect(find.text('Rent'), findsOneWidget);
      expect(find.byTooltip('Trash, 1 document'), findsNothing);

      // Beside the title of the list, while something is in it.
      await hold(tester, 'Rent');
      await tap(tester, tool('Delete'));
      await tap(tester, find.widgetWithText(TextButton, 'Delete'));
      await until(tester, () => shows('Moved to the trash'));
      await tap(tester, find.text('Undo'));
      await until(tester, () => shows('Recent documents'));
      expect(find.byTooltip('Trash, 1 document'), findsNothing);
    });

    /// The letters of tests are much wider than real ones.
    Future<void> realLetters(WidgetTester tester) => tester.runAsync(() async {
          final file = File('assets/fonts/Figtree.ttf').readAsBytes();
          await (FontLoader('Figtree')..addFont(file.then(ByteData.sublistView))).load();
        });

    testWidgets('the trash fits on phones and tablets, also with large text', (tester) async {
      await realLetters(tester);
      for (final size in const [Size(320, 568), Size(360, 780), Size(800, 1280)]) {
        for (final text in const [1.0, 2.0]) {
          final reason = '$size, text $text';
          await pump(tester, {'Whiteboard 2026-12-26 08.05': 1, 'Rent': 2}, size: size, text: text);
          await tester.runAsync(() => store.moveToTrash({for (final doc in docs) doc.id}));
          await settle(tester);
          await tester.ensureVisible(find.text('Open the trash'));
          await settle(tester);
          await tap(tester, find.text('Open the trash'));
          for (final button in ['Empty the trash', 'Put all back', 'Put back']) {
            expect(find.text(button).hitTestable(), findsWidgets, reason: '$reason, $button');
          }
          await tap(tester, find.text('Rent'));
          expect(find.text('Delete forever').hitTestable(), findsOneWidget, reason: reason);
          expect(tester.takeException(), isNull, reason: reason);
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('fits on phones and tablets, also with large text', (tester) async {
      await realLetters(tester);
      for (final size in const [Size(320, 568), Size(360, 780), Size(740, 360), Size(800, 1280)]) {
        for (final text in const [1.0, 1.5, 2.0]) {
          final reason = '$size, text $text';
          await pump(
            tester,
            {'A contract with a name that is much too long for one line on a phone': 1, 'Rent': 12},
            premium: true,
            size: size,
            text: text,
            dark: text == 1.5,
          );
          await hold(tester, 'Rent');
          expect(find.text('1 selected').hitTestable(), findsOneWidget, reason: reason);
          await tap(tester, find.text('Select all'));
          expect(find.text('Unselect all').hitTestable(), findsOneWidget, reason: reason);
          for (final label in ['Save', 'Share', 'Merge', 'Folder', 'More', 'Delete']) {
            expect(find.text(label).hitTestable(), findsOneWidget, reason: reason);
          }
          await tap(tester, tool('More'));
          await tester.ensureVisible(find.text('Filter'));
          await settle(tester);
          await tap(tester, find.text('Filter'));
          expect(find.byType(FilterPicker), findsOneWidget, reason: reason);
          expect(tester.takeException(), isNull, reason: reason);
          await tester.tapAt(const Offset(10, 10));
          await settle(tester);
          await tap(tester, tool('Merge'));
          expect(find.text('Merge into one with 13 pages').hitTestable(), findsOneWidget, reason: reason);
          expect(tester.takeException(), isNull, reason: reason);
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  });
}
