import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/models.dart';
import 'package:scandoc/services/page_text.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';

final _png = img.encodePng(img.Image(width: 20, height: 10));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Storage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('scandoc_storage');
    storage = Storage(root);
  });
  tearDown(() => root.delete(recursive: true));

  ScanDocument doc(String name, [List<ScanPage> pages = const []]) =>
      ScanDocument(id: name, name: name, createdAt: DateTime(2026), updatedAt: DateTime(2026), pages: pages);
  File file(String name) => File('${root.path}/$name');

  test('first launch has no documents and nothing to recover', () async {
    expect(await storage.loadDocuments(), isEmpty);
    expect(storage.recovered, isFalse);
  });

  test('overlapping saves all finish and the last one wins', () async {
    await Future.wait([for (var i = 0; i < 40; i++) storage.saveDocuments([doc('v$i')])]);
    expect((await Storage(root).loadDocuments()).single.name, 'v39');
  });

  test('rapid rotations are all saved', () async {
    final page = await storage.storePageBytes(_png, 'png');
    final store = DocumentsStore(storage, [doc('a', [page])]);
    await Future.wait([for (var i = 0; i < 7; i++) store.rotatePages('a', {page.id})]);
    expect((await Storage(root).loadDocuments()).single.pages.single.rotation, 270);
  });

  test('PDF pages go where they were asked to, or nowhere if one fails', () async {
    final first = await storage.storePageBytes(_png, 'png');
    final last = await storage.storePageBytes(_png, 'png');
    final store = DocumentsStore(storage, [doc('a', [first, last])]);
    List<String> ids() => [for (final p in store.byId('a')!.pages) p.id];

    expect(await store.insertRenderedPages('a', Stream.fromIterable([_png, _png]), at: 1), 2);
    expect((ids().first, ids().last, ids().length), (first.id, last.id, 4));
    await store.insertRenderedPages('a', Stream.value(_png), at: 0);
    expect(ids().indexOf(first.id), 1);
    await store.insertRenderedPages('a', Stream.value(_png), at: 99);
    expect(ids().indexOf(last.id), 4);
    expect((await Storage(root).loadDocuments()).single.pages, hasLength(6));

    Stream<Uint8List> broken() async* {
      yield _png;
      throw const FormatException();
    }

    await expectLater(store.insertRenderedPages('a', broken(), at: 0), throwsFormatException);
    await expectLater(store.createFromPdf(const Stream.empty()), throwsFormatException);
    expect(store.documents.single.pages, hasLength(6));
    expect(Directory('${root.path}/pages').listSync(), hasLength(6));
  });

  test('ID cards and books become ready-made pages', () async {
    String save(String name, img.Image i) => (file(name)..writeAsBytesSync(img.encodeJpg(i))).path;
    final card = save('card.jpg', img.Image(width: 300, height: 190));
    final store = DocumentsStore(storage, []);
    final id = await store.createFromCard([card, card]);
    expect((id.pages.length, id.pageSize), (1, PageSizeKey.a4));
    expect(id.name, startsWith('ID card'));

    final spread = save('spread.jpg', img.Image(width: 400, height: 300)..clear(img.ColorRgb8(220, 220, 220)));
    final single = save('single.jpg', img.Image(width: 300, height: 400));
    final book = await store.createFromBook([spread, single]);
    expect([for (final p in book.pages) (p.width, p.height)], [(200, 299), (200, 299), (300, 400)]);
    final [left, right, _] = book.pages;
    expect(left.original, right.original);

    // Deleting one half keeps the photo the other half needs.
    await store.removePages(book.id, {left.id});
    expect(storage.resolve(right.original).existsSync(), isTrue);
    await store.removePages(book.id, {right.id});
    expect(storage.resolve(right.original).existsSync(), isFalse);
  });

  test('a failed save does not block later saves', () async {
    final blocker = Directory('${root.path}/documents.json.tmp')..createSync();
    await expectLater(storage.saveDocuments([doc('a')]), throwsA(isA<FileSystemException>()));
    blocker.deleteSync();
    await storage.saveDocuments([doc('b')]);
    expect((await Storage(root).loadDocuments()).single.name, 'b');
  });

  test('a damaged list falls back to the backup, without pages deleted since', () async {
    final kept = await storage.storePageBytes(_png, 'png');
    final deleted = await storage.storePageBytes(_png, 'png');
    await storage.saveDocuments([doc('good', [kept, deleted])]);
    await storage.saveDocuments([doc('newer', [kept])]);
    await storage.deletePageFile(deleted.file);
    await file('documents.json').writeAsBytes([0x5b, 0xff, 0x00]);

    final reopened = Storage(root);
    final docs = await reopened.loadDocuments();
    expect(docs.single.name, 'good');
    expect(docs.single.pages.single.id, kept.id);
    expect(reopened.recovered, isTrue);

    // The next save must leave a list that loads normally.
    await reopened.saveDocuments(docs);
    final again = Storage(root);
    expect((await again.loadDocuments()).single.name, 'good');
    expect(again.recovered, isFalse);
  });

  test('a save interrupted between renames uses the newest complete list', () async {
    await storage.saveDocuments([doc('old')]);
    await storage.saveDocuments([doc('new')]);
    await file('documents.json').rename(file('documents.json.tmp').path);
    expect((await Storage(root).loadDocuments()).single.name, 'new');
  });

  test('deleting a page also deletes its recognized text', () async {
    final page = await storage.storePageBytes(_png, 'png');
    final text = file(textFileFor(page.file))..writeAsStringSync('[]');
    await storage.deletePageFile(page.file);
    expect(text.existsSync(), isFalse);
    expect(file(page.file).existsSync(), isFalse);
  });

  test('edits keep the original, clean up after themselves and can be undone', () async {
    final photo = img.encodeJpg(img.Image(width: 200, height: 300)..clear(img.ColorRgb8(180, 170, 150)));
    final page = await storage.storePageBytes(photo, 'jpg');
    final store = DocumentsStore(storage, [doc('a', [page])]);
    ScanPage now() => store.byId('a')!.pages.single;
    int edited() => Directory('${root.path}/edited').listSync().length;

    await store.editPages('a', [page.id], (p) => p.edits.withFilter(PageFilter.blackWhite));
    await store.editPages('a', [page.id], (p) => p.edits.withCorners([0, 0, 0.5, 0, 0.5, 1, 0, 1]));
    expect(now().edits.filter, PageFilter.blackWhite);
    expect((now().width, now().height), (100, 299));
    expect(now().original, page.file);
    expect(edited(), 1);

    final saved = (await Storage(root).loadDocuments()).single.pages.single;
    expect((saved.file, saved.original), (now().file, page.file));
    expect(saved.edits.corners, now().edits.corners);

    await store.editPages('a', [page.id], (_) => const PageEdits());
    expect((now().file, now().width, now().height), (page.file, 200, 300));
    expect(edited(), 0);

    await store.editPages('a', [page.id], (p) => p.edits.withFilter(PageFilter.enhance));
    await store.deleteDocument('a');
    expect(edited(), 0);
    expect(file(page.file).existsSync(), isFalse);
  });

  test('sideways phone photos are stored upright', () async {
    final photo = img.Image(width: 40, height: 20)..exif.imageIfd.orientation = 6;
    final source = File('${root.path}/photo.jpg')..writeAsBytesSync(img.encodeJpg(photo));
    final page = await storage.storePageImage(source.path);
    expect((page.width, page.height), (20, 40));
  });

  test('without any readable list, scans are recovered from the page images', () async {
    final a = await storage.storePageBytes(_png, 'png');
    final b = await storage.storePageBytes(_png, 'png');
    await file('pages/broken.jpg').writeAsString('not an image');
    await file('documents.json').writeAsString('{');

    final docs = await storage.loadDocuments();
    expect(docs.single.name, 'Recovered scans');
    expect(docs.single.pages.map((p) => p.id), unorderedEquals([a.id, b.id]));
    expect(docs.single.pages.first.width, 20);
  });
}
