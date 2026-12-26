import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/models.dart';
import 'package:scandoc/services/document_lock.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  DocumentLock.usualRounds = 1000;

  late Directory root;
  late DocumentsStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('scandoc_trash');
    store = await DocumentsStore.load(Storage(root));
  });
  tearDown(() => root.delete(recursive: true));

  Future<ScanDocument> scan(String name) async {
    final photo = File('${root.path}/incoming.jpg')
      ..writeAsBytesSync(img.encodeJpg(img.Image(width: 30, height: 40)));
    final doc = await store.createFromScan([photo.path]);
    await store.rename(doc.id, name);
    return store.byId(doc.id)!;
  }

  Future<void> restart() async => store = await DocumentsStore.load(Storage(root));
  List<String> names(List<ScanDocument> docs) => [for (final doc in docs) doc.name];
  List<String> pageFiles() => [for (final f in Directory('${root.path}/pages').listSync()) f.uri.pathSegments.last];

  test('deleted documents wait in the trash, and come back as they were', () async {
    final a = await scan('A'), b = await scan('B');
    await store.moveToFolder({a.id}, 'School');
    final before = store.byId(a.id)!;
    await store.moveToTrash({a.id});
    await store.moveToTrash({b.id});
    expect(store.documents, isEmpty);
    expect(store.folders, isEmpty);
    expect(names(store.trash), ['B', 'A'], reason: 'the last one deleted comes first');

    await restart();
    expect(names(store.trash), ['B', 'A']);
    expect(pageFiles(), hasLength(2));
    await store.restore({a.id});
    final after = store.documents.single;
    expect((after.name, after.folder, after.updatedAt, after.deletedAt), ('A', 'School', before.updatedAt, null));
    expect(File('${root.path}/${after.pages.single.file}').existsSync(), isTrue);
  });

  test('after 30 days they are deleted for good, with their pages', () async {
    final old = await scan('Old'), recent = await scan('Recent'), kept = await scan('Kept');
    await store.moveToTrash({old.id, recent.id});
    // As if they were deleted earlier.
    final index = File('${root.path}/documents.json');
    final list = jsonDecode(index.readAsStringSync()) as List;
    String ago(int days) => DateTime.now().subtract(Duration(days: days, minutes: 5)).toIso8601String();
    for (final doc in list.cast<Map<String, dynamic>>()) {
      if (doc['id'] == old.id) doc['deletedAt'] = ago(30);
      if (doc['id'] == recent.id) doc['deletedAt'] = ago(29);
    }
    index.writeAsStringSync(jsonEncode(list));

    await restart();
    for (var i = 0; i < 100 && pageFiles().length == 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(names(store.trash), ['Recent']);
    expect(names(store.documents), ['Kept']);
    expect(pageFiles(), unorderedEquals([for (final d in [recent, kept]) d.pages.single.file.split('/').last]));
    await restart();
    expect(names(store.trash), ['Recent']);
  });

  test('folders exist while a document is in them', () async {
    final a = await scan('A'), b = await scan('B'), c = await scan('C');
    await store.moveToFolder({a.id, b.id}, 'work');
    await store.moveToFolder({c.id}, 'School');
    expect(store.folders, ['School', 'work']);
    expect(store.byId(a.id)!.updatedAt, a.updatedAt);

    await store.moveToTrash({b.id});
    await store.renameFolder('work', 'Office');
    await restart();
    expect(store.folders, ['Office', 'School']);
    await store.restore({b.id});
    expect(store.byId(b.id)!.folder, 'Office', reason: 'it was in the trash when the folder got its new name');

    await store.renameFolder('Office', null);
    expect(store.folders, ['School']);
    expect(store.documents, hasLength(3));
    await store.moveToFolder({c.id}, null);
    expect(store.folders, isEmpty);
  });

  test('locked documents can be moved, renamed and deleted without the password', () async {
    final doc = await scan('Secret'), other = await scan('Other');
    await store.use(doc.id, () => store.lock(doc.id, 'Tama 123'));
    await store.moveToFolder({doc.id}, 'Private');
    await store.renameAll({doc.id: 'File 1', other.id: 'File 2'});
    await store.moveToTrash({doc.id});
    await restart();
    final trashed = store.trash.single;
    expect((trashed.name, trashed.folder, trashed.pageCount, store.isClosed(trashed)), ('File 1', 'Private', 1, true));
    expect(names(store.documents), ['File 2']);

    await store.restore({doc.id});
    await store.use(doc.id, () async {
      expect(await store.open(doc.id, 'Tama 123'), isTrue);
      final opened = store.byId(doc.id)!;
      expect((opened.pages.length, opened.folder, opened.name), (1, 'Private', 'File 1'));
      // Someone can also delete it while it is open.
      await store.moveToTrash({doc.id});
    });
    expect(store.isClosed(store.trash.single), isTrue);
    expect(File('${root.path}/${doc.pages.single.file}').existsSync(), isFalse);
    await store.deleteDocuments({doc.id});
    expect(pageFiles(), hasLength(1));
  });
}
