import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pointycastle/export.dart' hide Mac, Padding, State;
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/document_screen.dart';
import 'package:scandoc/screens/documents_tab.dart';
import 'package:scandoc/services/aes.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/document_lock.dart';
import 'package:scandoc/services/page_text.dart';
import 'package:scandoc/services/password_key.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/theme.dart';
import 'package:scandoc/widgets/common.dart';
import 'package:scandoc/widgets/document_selection.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _hex(String s) =>
    Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

String _toHex(List<int> bytes) => [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

/// A phone that can be full.
class _Storage extends Storage {
  _Storage(super.root);

  /// How many more saves work.
  int? savesLeft;

  @override
  Future<void> saveDocuments(List<ScanDocument> docs) async {
    if (savesLeft == 0) throw const FileSystemException('No space left on device');
    if (savesLeft != null) savesLeft = savesLeft! - 1;
    return super.saveDocuments(docs);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  DocumentLock.usualRounds = 1000;

  group('the encryption', () {
    final random = math.Random(3);
    Uint8List bytes(int n) => Uint8List.fromList(List.generate(n, (_) => random.nextInt(256)));

    test('makes the same key from a password as the standard', () {
      String key(List<int> password, List<int> salt, int rounds) =>
          _toHex(passwordKey(Uint8List.fromList(password), Uint8List.fromList(salt), rounds));
      // RFC 7914, section 11; and Python's hashlib.
      expect(key(utf8.encode('passwd'), utf8.encode('salt'), 1),
          '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc');
      expect(key(utf8.encode('Password'), utf8.encode('NaCl'), 80000),
          '4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56');
      expect(key(utf8.encode('my secret'), List.generate(16, (i) => i), 1000),
          '09e5568914d9772e00ea1ea8d679198540fc98667a13fe480c59963c71a3079f');
      expect(key(List.filled(70, 0x78), utf8.encode('salt'), 3),
          '75d3c8eeeaf9bf7d620bab57e32523a702951da287193fcffe56e49247571819');
      for (var i = 0; i < 20; i++) {
        final password = bytes(1 + i * 4), salt = bytes(16), rounds = 1 + i * 7;
        final other = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))..init(Pbkdf2Parameters(salt, rounds, 32));
        expect(passwordKey(password, salt, rounds), other.process(password));
      }
    });

    test('is AES-256 in counter mode', () {
      // NIST SP 800-38A, F.5.5.
      final key = _hex('603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4');
      final iv = _hex('f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff');
      final text = _hex('6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51'
          '30c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710');
      expect(
        _toHex(aesCtr(key, iv, text)),
        '601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5'
        '2b0930daa23de94ce87017ba2d84988ddfc9c58db67aada613c2dd08457941a6',
      );
      for (var i = 0; i < 40; i++) {
        final key = bytes(32), data = bytes(i * 5);
        // The counter goes past the end of one, two and all of its words.
        final iv = Uint8List.fromList([...bytes(16 - 4 * (i % 5)), ...List.filled(4 * (i % 5), 255)]);
        final other = CTRStreamCipher(AESEngine())..init(true, ParametersWithIV(KeyParameter(key), iv));
        final expected = other.process(data);
        expect(aesCtr(key, iv, data), expected);
        expect(aesCtr(key, iv, expected), data);
      }
    });

    test('opens only with the same key and name, and finds every change', () {
      final key = bytes(32), data = bytes(100);
      final sealed = seal(key, 'pages/a.jpg', data);
      expect(unseal(key, 'pages/a.jpg', sealed), data);
      expect(seal(key, 'pages/a.jpg', data), isNot(sealed), reason: 'the same data never looks the same');
      expect(unseal(bytes(32), 'pages/a.jpg', sealed), isNull);
      expect(unseal(key, 'pages/b.jpg', sealed), isNull);
      for (var i = 0; i < sealed.length; i++) {
        expect(unseal(key, 'pages/a.jpg', Uint8List.fromList(sealed)..[i] ^= 1), isNull, reason: 'byte $i');
      }
      expect(unseal(key, 'pages/a.jpg', Uint8List.sublistView(sealed, 0, sealed.length - 1)), isNull);
      expect(unseal(key, 'pages/a.jpg', Uint8List(0)), isNull);
      expect(unseal(key, 'empty', seal(key, 'empty', Uint8List(0))), isEmpty);
    });

    test('gives the document’s own key only for the password', () async {
      final (lock, key) = await DocumentLock.create('Tama ito 1');
      final again = DocumentLock.fromJson(jsonDecode(jsonEncode(lock.toJson())) as Map<String, dynamic>);
      expect(await again.open('Tama ito 1'), key);
      expect(await again.open('Tama ito 2'), isNull);
      expect(await again.open(''), isNull);
      final (other, otherKey) = await DocumentLock.create('Tama ito 1');
      expect(otherKey, isNot(key));
      expect(other.salt, isNot(lock.salt));
    });
  });

  group('a locked document', () {
    late Directory root;
    late _Storage storage;
    late DocumentsStore store;
    const password = 'Tama ito 1';

    setUp(() async {
      root = await Directory.systemTemp.createTemp('scandoc_lock');
      storage = _Storage(root);
      store = await DocumentsStore.load(storage);
    });
    tearDown(() => root.delete(recursive: true));

    var shade = 0;
    /// A photo that is different every time.
    String photo([int width = 60, int height = 80]) {
      shade += 7;
      final image = img.Image(width: width, height: height)..clear(img.ColorRgb8(shade % 256, 120, 90));
      final file = File('${root.path}/incoming-$shade.jpg')..writeAsBytesSync(img.encodeJpg(image));
      return file.path;
    }

    Future<ScanDocument> scan(int pages) async {
      final photos = [for (var i = 0; i < pages; i++) photo()];
      final doc = await store.createFromScan(photos);
      for (final path in photos) {
        File(path).deleteSync();
      }
      return doc;
    }

    /// The files under pages/ and edited/, without the part of their lock.
    List<String> files() => [
          for (final folder in ['pages', 'edited'])
            if (Directory('${root.path}/$folder').existsSync())
              for (final f in Directory('${root.path}/$folder').listSync()) '$folder/${f.uri.pathSegments.last}',
        ]..sort();
    List<String> readable() => [for (final f in files()) if (!f.endsWith('.lock')) f];
    List<String> sealed() => [for (final f in files()) if (f.endsWith('.lock')) f];
    Uint8List bytes(String file) => storage.resolve(file).readAsBytesSync();

    /// The app, started again.
    Future<void> restart() async => store = await DocumentsStore.load(storage = _Storage(root));

    /// Opens it, does something and closes it again.
    Future<T> inside<T>(String id, Future<T> Function(ScanDocument doc) action, [String word = password]) =>
        store.use(id, () async {
          expect(await store.open(id, word), isTrue);
          return action(store.byId(id)!);
        });

    test('leaves nothing readable on the phone', () async {
      final doc = await scan(2);
      await store.setStamps({doc.id: const Stamps(watermark: OwnWatermark(text: 'Very secret deal'))});
      await store.editPages(doc.id, [doc.pages.first.id], (p) => p.edits.withFilter(PageFilter.grayscale));
      final page = store.byId(doc.id)!.pages.first;
      expect(page.original, isNot(page.file));
      storage.resolve(textFileFor(page.file)).writeAsStringSync('[["Pay one million",0,0,1,0,0,1]]');
      final before = {for (final f in files()) f: bytes(f)};
      expect(before, hasLength(4));

      await store.use(doc.id, () async {
        await store.lock(doc.id, password);
        expect(store.isClosed(store.byId(doc.id)!), isFalse, reason: 'it stays open for who is using it');
        expect(readable(), before.keys);
        expect(store.passwordOf(doc.id), password);
      });

      final closed = store.byId(doc.id)!;
      expect((closed.pages.length, closed.pageCount, closed.stamps.isNone), (0, 2, true));
      expect((store.isClosed(closed), store.passwordOf(doc.id)), (true, null));
      expect(closed.name, doc.name);
      expect(readable(), isEmpty);
      expect(sealed(), hasLength(4));
      for (final f in root.listSync(recursive: true).whereType<File>()) {
        final text = latin1.decode(f.readAsBytesSync());
        for (final secret in ['Very secret', 'million', 'JFIF', 'grayscale', password]) {
          expect(text, isNot(contains(secret)), reason: f.path);
        }
      }
      expect(File('${root.path}/documents.json.bak').existsSync(), isTrue);

      // Exactly as it was, also after starting again.
      await restart();
      await inside(doc.id, (doc) async {
        expect({for (final f in readable()) f: bytes(f)}, before);
        expect(doc.stamps.watermark!.text, 'Very secret deal');
        expect(doc.pages.first.edits.filter, PageFilter.grayscale);
        expect(doc.pages.first.file, page.file);
      });
      expect(readable(), isEmpty);
    });

    test('opens with its password only', () async {
      final doc = await scan(1);
      await store.use(doc.id, () => store.lock(doc.id, password));
      await store.use(doc.id, () async {
        for (final wrong in ['tama ito 1', 'Tama ito 1 ', '']) {
          expect(await store.open(doc.id, wrong), isFalse);
        }
        expect(store.isClosed(store.byId(doc.id)!), isTrue);
        expect(readable(), isEmpty);
        expect(await store.open(doc.id, password), isTrue);
        expect(store.byId(doc.id)!.pages, hasLength(1));
      });
    });

    test('keeps what was changed and added while it was open', () async {
      final doc = await scan(3);
      await store.use(doc.id, () => store.lock(doc.id, password));
      late Map<String, Uint8List> before;
      late List<String> ids;
      await inside(doc.id, (doc) async {
        await store.editPages(doc.id, [doc.pages[0].id], (p) => p.edits.withFilter(PageFilter.blackWhite));
        await store.editPages(doc.id, [doc.pages[0].id], (p) => p.edits.withFilter(PageFilter.vivid));
        await store.removePages(doc.id, {doc.pages[1].id});
        await store.appendScans(doc.id, [photo()]);
        await store.insertRenderedPages(doc.id, Stream.value(img.encodePng(img.Image(width: 9, height: 9))), at: 0);
        await store.rename(doc.id, 'Contract');
        final now = store.byId(doc.id)!;
        storage.resolve(textFileFor(now.pages.last.file)).writeAsStringSync('[]');
        ids = [for (final p in now.pages) p.id];
        before = {for (final f in readable()) f: bytes(f)};
        // 4 pages, one of them edited, and one text.
        expect(before, hasLength(6));
        expect(sealed(), hasLength(5), reason: 'the text is only sealed at the end, and nothing old is left');
      });
      expect(sealed(), hasLength(6));

      await restart();
      expect((store.byId(doc.id)!.name, store.byId(doc.id)!.pageCount), ('Contract', 4));
      await store.rename(doc.id, 'Contract 2');
      await inside(doc.id, (doc) async {
        expect(doc.name, 'Contract 2');
        expect([for (final p in doc.pages) p.id], ids);
        expect({for (final f in readable()) f: bytes(f)}, before);
      });
    });

    test('is closed again after ScanDoc was stopped while it was open', () async {
      final doc = await scan(2);
      await store.use(doc.id, () => store.lock(doc.id, password));
      final other = await scan(1);
      await store.use(doc.id, () async {
        await store.open(doc.id, password);
        await store.appendScans(doc.id, [photo()]);
        storage.resolve(textFileFor(store.byId(doc.id)!.pages.first.file)).writeAsStringSync('["secret"]');
        expect(readable(), hasLength(5));

        await restart();
        final again = store;
        expect(await store.use(doc.id, () => again.open(doc.id, 'wrong password')), isFalse);
        expect(readable(), [other.pages.single.file]);
        await inside(doc.id, (doc) async => expect(doc.pages, hasLength(3)));
      });
    });

    test('shares a photo with a document that has another password', () async {
      final spread = photo(400, 300);
      final book = await store.createFromBook([spread]);
      expect(book.pages[0].original, book.pages[1].original);
      final part = await store.cutPages(book.id, {book.pages[1].id});
      final original = bytes(book.pages[0].original);

      // One is locked: the other still needs the photo.
      await store.use(book.id, () => store.lock(book.id, password));
      expect(readable(), unorderedEquals([book.pages[1].file, book.pages[1].original]));
      await restart();
      await inside(book.id, (_) async {});
      expect(bytes(part.pages.single.original), original);

      // Both are locked, with different passwords.
      await store.use(part.id, () => store.lock(part.id, 'Something else'));
      expect(readable(), isEmpty);
      await inside(book.id, (doc) async => expect(bytes(doc.pages.single.original), original));
      await inside(part.id, (doc) async => expect(bytes(doc.pages.single.original), original), 'Something else');

      // One gets its password off, and then the other goes.
      await inside(book.id, (_) => store.removeLock(book.id));
      expect(store.byId(book.id)!.lock, isNull);
      expect(readable(), unorderedEquals([book.pages[0].file, book.pages[0].original]));
      expect(sealed(), hasLength(2));
      await store.deleteDocument(part.id);
      expect(sealed(), isEmpty);
      await restart();
      expect(bytes(store.byId(book.id)!.pages.single.original), original);
      await store.deleteDocument(book.id);
      expect(files(), isEmpty);
    });

    test('gives cut pages the same password', () async {
      final book = await store.createFromBook([photo(400, 300)]);
      await store.use(book.id, () => store.lock(book.id, password));
      late ScanDocument part;
      await inside(book.id, (doc) async {
        part = await store.cutPages(doc.id, {doc.pages.last.id});
        await store.use(part.id, () async {});
        expect(store.isClosed(store.byId(part.id)!), isTrue);
        expect(storage.resolve(doc.pages.first.original).existsSync(), isTrue, reason: 'the open one needs it');
        expect(readable(), hasLength(2));
      });
      expect(readable(), isEmpty);
      await restart();
      for (final id in [book.id, part.id]) {
        await inside(id, (doc) async {
          expect(doc.pages, hasLength(1));
          expect(readable(), unorderedEquals(doc.files));
        });
      }
      await store.deleteDocument(book.id);
      await inside(part.id, (doc) async => expect(readable(), unorderedEquals(doc.files)));
    });

    test('changes nothing when it can’t be locked', () async {
      final doc = await scan(2);
      final before = {for (final f in files()) f: bytes(f)};
      for (final saves in [0, 1]) {
        storage.savesLeft = saves;
        await expectLater(
          store.use(doc.id, () => store.lock(doc.id, password)),
          throwsA(isA<FileSystemException>()),
        );
        storage.savesLeft = null;
        expect({for (final f in files()) f: bytes(f)}, before);
        expect((store.byId(doc.id)!.lock, store.byId(doc.id)!.pages.length), (null, 2));
      }
      await store.use(doc.id, () => store.lock(doc.id, password));
      await inside(doc.id, (_) async => expect({for (final f in readable()) f: bytes(f)}, before));
    });

    test('loses nothing when the phone is full', () async {
      final doc = await scan(1);
      await store.use(doc.id, () => store.lock(doc.id, password));
      await expectLater(
        inside(doc.id, (doc) async {
          storage.savesLeft = 0;
          await store.appendScans(doc.id, [photo()]);
        }),
        throwsA(isA<FileSystemException>()),
      );
      storage.savesLeft = null;
      await inside(doc.id, (doc) async {
        expect(doc.pages, hasLength(2));
        for (final p in doc.pages) {
          expect(bytes(p.file), isNotEmpty);
        }
      });
      await restart();
      await inside(doc.id, (doc) async => expect(doc.pages, hasLength(2)));

      // Its password stays when it can't be taken off.
      await store.use(doc.id, () async {
        await store.open(doc.id, password);
        storage.savesLeft = 0;
        await expectLater(store.removeLock(doc.id), throwsA(isA<FileSystemException>()));
        storage.savesLeft = null;
        expect(store.isClosed(store.byId(doc.id)!), isFalse);
      });
      expect(readable(), isEmpty);
      await inside(doc.id, (doc) async => expect(doc.pages, hasLength(2)));
    });

    test('waits for work that isn’t finished', () async {
      final doc = await scan(1);
      await store.use(doc.id, () => store.lock(doc.id, password));
      late Future<void> editing;
      await inside(doc.id, (doc) async {
        editing = store.editPages(doc.id, [doc.pages.single.id], (p) => p.edits.withFilter(PageFilter.grayscale));
      });
      expect(store.isClosed(store.byId(doc.id)!), isFalse);
      await editing;
      expect(store.isClosed(store.byId(doc.id)!), isTrue);
      expect(readable(), isEmpty);
      await inside(doc.id, (doc) async => expect(doc.pages.single.edits.filter, PageFilter.grayscale));
      await expectLater(store.removeLock(doc.id), throwsStateError);
      await expectLater(store.appendScans(doc.id, [photo()]), throwsStateError);
      expect(store.byId(doc.id)!.pageCount, 1);
    });

    test('can lose its password again', () async {
      final doc = await scan(2);
      final before = {for (final f in files()) f: bytes(f)};
      await store.use(doc.id, () => store.lock(doc.id, password));
      await inside(doc.id, (_) => store.removeLock(doc.id));
      expect({for (final f in files()) f: bytes(f)}, before);
      // The backup of the list has no lock either, whose files are gone.
      File('${root.path}/documents.json').writeAsStringSync('damaged');
      await restart();
      expect((store.byId(doc.id)!.lock, store.byId(doc.id)!.pages.length), (null, 2));
    });
  });

  group('in the app', () {
    late Directory root;
    late DocumentsStore store;
    late ScanDocument doc;

    /// What the share sheet got: name and contents.
    late List<(String, Uint8List)> shared;

    ScanDocument now() => store.byId(doc.id)!;
    int readable() => Directory('${root.path}/pages').listSync().where((f) => !f.path.endsWith('.lock')).length;

    /// Lets real files and isolates work until something is so.
    Future<void> until(WidgetTester tester, bool Function() done, {String? reason}) async {
      for (var i = 0; i < 300 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(done(), isTrue, reason: reason);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> tap(WidgetTester tester, Finder what) async {
      await tester.ensureVisible(what);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(what);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> menu(WidgetTester tester, String action) async {
      await tap(tester, find.byTooltip('Download, share and more'));
      await tap(tester, find.text(action));
    }

    Future<void> enter(WidgetTester tester, String password) async {
      await tester.enterText(find.byType(PasswordField), password);
      await tester.pump();
      await tap(tester, find.widgetWithText(TextButton, 'Open'));
    }

    Future<void> pump(WidgetTester tester, {Size size = const Size(360, 780), double text = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('scandoc_lock_app');
        store = await DocumentsStore.load(Storage(root));
        final photos = [
          for (var i = 0; i < 2; i++)
            (File('${root.path}/photo$i.jpg')
                  ..writeAsBytesSync(img.encodeJpg(img.Image(width: 60, height: 80)..clear(img.ColorRgb8(200, 99, i)))))
                .path,
        ];
        doc = await store.createFromScan(photos);
        await store.rename(doc.id, 'Contract');
        for (final p in now().pages) {
          File('${root.path}/${textFileFor(p.file)}').writeAsStringSync('[["Pay one million",5,5,50,5,5,15]]');
        }
      });
      shared = [];
      final messenger = tester.binding.defaultBinaryMessenger;
      const folders = MethodChannel('plugins.flutter.io/path_provider');
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      messenger.setMockMethodCallHandler(folders, (_) async => '${root.path}/cache');
      messenger.setMockMethodCallHandler(share, (call) async {
        for (final path in (call.arguments as Map)['paths'] as List) {
          final file = File(path as String);
          shared.add((file.uri.pathSegments.last, file.readAsBytesSync()));
        }
        return 'shared';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(folders, null);
        messenger.setMockMethodCallHandler(share, null);
        try {
          root.deleteSync(recursive: true);
        } on FileSystemException {
          // Windows keeps pictures that are still loading.
        }
      });
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider(create: (_) => MembershipStore(Api(), prefs, null, null, null)),
          ChangeNotifierProvider(create: (c) => NewsStore(c.read<MembershipStore>(), prefs)),
        ],
        child: MaterialApp(
          theme: lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text), disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(body: DocumentsTab(selection: DocumentSelection())),
        ),
      ));
      await tester.pump();
      // The documents are below what someone can scan.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> lock(WidgetTester tester) async {
      await menu(tester, 'Lock with a password');
      expect(find.textContaining('nobody can open this document again'), findsOneWidget);
      final boxes = find.byType(PasswordField);
      TextButton button() => tester.widget(find.widgetWithText(TextButton, 'Lock'));
      await tester.enterText(boxes.first, 'Tama 1');
      await tester.enterText(boxes.last, 'Tama 2');
      await tester.pump();
      expect(find.text('This is not the same password.'), findsOneWidget);
      expect(button().onPressed, isNull);
      await tester.enterText(boxes.last, 'Tama 1');
      await tester.pump();
      expect(find.text('This is not the same password.'), findsNothing);
      await tap(tester, find.widgetWithText(TextButton, 'Lock'));
      await until(tester, () => now().lock != null && store.isClosed(now()) && readable() == 0);
    }

    testWidgets('a locked document only opens with its password, and gives it to its PDFs', (tester) async {
      await pump(tester);
      expect(find.bySemanticsLabel(RegExp('Locked with a password')), findsNothing);
      await lock(tester);
      expect(find.bySemanticsLabel(RegExp('Locked with a password')), findsOneWidget);
      expect(find.textContaining('2 pages'), findsOneWidget);

      await tap(tester, find.text('Contract'));
      expect(find.text('Enter the password'), findsOneWidget);
      expect(find.byType(DocumentScreen), findsNothing);
      await enter(tester, 'Tama 2');
      await until(tester, () => find.text('This is not the password.').evaluate().isNotEmpty);
      await enter(tester, 'Tama 1');
      await until(tester, () => find.byType(DocumentScreen).evaluate().isNotEmpty);
      expect(find.text('2 pages, locked again when you leave'), findsOneWidget);
      expect(find.text('Enter the password'), findsNothing);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Share'));
      await until(tester, () => shared.isNotEmpty);
      final (name, pdf) = shared.single;
      expect(name, 'Contract.pdf');
      expect(latin1.decode(pdf), contains('/CFM/AESV3'));
      expect(latin1.decode(pdf), isNot(contains('JFIF')));

      await tap(tester, find.byTooltip('More'));
      expect(find.text('PDF with a password'), findsNothing);
      expect(find.text('Lock with a password'), findsNothing);
      await tap(tester, find.text('Copy text'));
      expect(find.text('Without the password'), findsNothing);
      await until(tester, () => find.textContaining('Pay one million').evaluate().isNotEmpty);
      await tap(tester, find.text('Close'));

      // Leaving is enough to lock it again.
      await tester.pageBack();
      await until(tester, () => store.isClosed(now()) && readable() == 0);
      expect(find.byType(DocumentScreen), findsNothing);
      await tap(tester, find.text('Contract'));
      expect(find.text('Enter the password'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect(find.byType(DocumentScreen), findsNothing);
    });

    testWidgets('the menu of a locked document asks for its password too', (tester) async {
      await pump(tester);
      await lock(tester);
      await menu(tester, 'Share PDF');
      await enter(tester, 'Tama 1');
      await until(tester, () => shared.isNotEmpty && store.isClosed(now()) && readable() == 0);
      expect(latin1.decode(shared.single.$2), contains('/CFM/AESV3'));

      // Pictures can't have one.
      shared.clear();
      await menu(tester, 'Share as pictures');
      await enter(tester, 'Tama 1');
      await until(tester, () => find.text('Without the password').evaluate().isNotEmpty);
      await tap(tester, find.text('Cancel'));
      await until(tester, () => store.isClosed(now()) && readable() == 0);
      expect(shared, isEmpty);

      // Its name can be changed without.
      await menu(tester, 'Rename');
      await tester.enterText(find.byType(TextField), 'Agreement');
      await tap(tester, find.text('Save'));
      await until(tester, () => now().name == 'Agreement');
      expect(store.isClosed(now()), isTrue);

      await menu(tester, 'Remove the password');
      await enter(tester, 'Tama 1');
      await until(tester, () => find.text('Remove the password?').evaluate().isNotEmpty);
      await tap(tester, find.text('Remove'));
      await until(tester, () => now().lock == null && find.text('Removing the password…').evaluate().isEmpty);
      expect(now().pages, hasLength(2));
      await tap(tester, find.text('Agreement'));
      expect(find.byType(DocumentScreen), findsOneWidget);

      // It can be locked while it is open, and closes when someone leaves.
      await tap(tester, find.byTooltip('More'));
      await tap(tester, find.text('Lock with a password'));
      await tester.enterText(find.byType(PasswordField).first, 'Tama 1');
      await tester.enterText(find.byType(PasswordField).last, 'Tama 1');
      await tester.pump();
      await tap(tester, find.widgetWithText(TextButton, 'Lock'));
      await until(tester, () => now().lock != null && find.byType(AlertDialog).evaluate().isEmpty);
      expect(find.text('2 pages, locked again when you leave'), findsOneWidget);
      await tester.pageBack();
      await until(tester, () => store.isClosed(now()) && readable() == 0);

      // The message at the bottom goes away.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }

      // Deleting it doesn't need the password.
      await menu(tester, 'Delete');
      await tap(tester, find.widgetWithText(TextButton, 'Delete'));
      await until(tester, () => store.documents.isEmpty);
      // It stays locked in the trash.
      expect(store.trash.single.lock, isNotNull);
      expect(readable(), 0);
    });

    testWidgets('the questions fit on a small phone with large text', (tester) async {
      await pump(tester, size: const Size(320, 568), text: 1.6);
      await lock(tester);
      // The message at the bottom goes away.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tap(tester, find.text('Contract'));
      await enter(tester, 'wrong one');
      await until(tester, () => find.text('This is not the password.').evaluate().isNotEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
