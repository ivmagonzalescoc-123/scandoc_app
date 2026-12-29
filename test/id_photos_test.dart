import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scandoc/services/attire.dart';
import 'package:scandoc/services/id_photo.dart';
import 'package:scandoc/services/pixels.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/id_photo_store.dart';

/// The ID photos that stay in ScanDoc, and photos without a background.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Storage storage;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('scandoc_id_photos');
    storage = Storage(root);
  });
  tearDown(() => root.delete(recursive: true));

  Future<ui.Image> box(int color, [double from = 0, double to = 80]) => drawPicture(
        80,
        100,
        (canvas, _) => canvas.drawRect(Rect.fromLTRB(from, from, to, 100), Paint()..color = Color(color)),
      );

  Future<Portrait> portrait({bool dressed = false}) async => Portrait.again(
        await box(0xFF20A040),
        (
          head: (chinX: 40, chinY: 60, size: 50, lean: 0.125),
          top: -1.125,
          body: dressed ? (neck: 0.5, shoulders: 1.75, neckline: 0.25) : null,
        ),
        (
          person: await box(0xFF2040A0, 20, 60),
          bare: dressed ? await box(0xFFA04020, 30, 50) : null,
          automaticPerson: null,
          automaticBare: null,
        ),
      );

  Future<int> alphaAt(ui.Image image, int x, int y) async =>
      (await image.toByteData())!.getUint8((y * image.width + x) * 4 + 3);

  List<String> filesOf(KeptIdPhoto photo) =>
      [for (final f in photo.file.parent.listSync()) f.uri.pathSegments.last]..sort();

  test('a photo stays with everything that was chosen, and can be opened again', () async {
    final store = IdPhotoStore(storage), person = await portrait();
    final keeper = store.keep(person);
    const plan = PhotoPlan(
      size: PhotoSize.passport,
      background: seeThrough,
      tag: TagKind.filled,
      name: 'Juan P. Dela Cruz',
      fit: (size: 0.8, wide: 1.1, x: 0.05, y: -0.1),
      view: (x: 0.1, y: -0.2, high: 1.6),
    );
    final asked = <PhotoFormat>[];
    Future<Uint8List> make(PhotoFormat format) async {
      asked.add(format);
      return Uint8List.fromList([1, 2, 3]);
    }

    await keeper.finish(plan, make);
    expect(asked, [PhotoFormat.png], reason: 'only a PNG can be see-through');
    final kept = store.photos!.single;
    expect(await kept.file.readAsBytes(), [1, 2, 3]);
    expect(kept.isSeeThrough, isTrue);
    await keeper.finish(plan, make);
    expect(asked, hasLength(1), reason: 'nothing was changed');

    // ScanDoc starts again.
    final later = IdPhotoStore(storage);
    expect(later.photos, isNull);
    final again = (await later.load()).single;
    expect((again.id, again.madeAt, again.width), (kept.id, kept.madeAt, PhotoSize.passport.width));
    expect(jsonEncode(again.plan!.toJson()), jsonEncode(plan.toJson()));
    expect(again.facts, person.facts);

    final (opened, clothes) = await later.open(again);
    expect(opened.size, person.size);
    expect(opened.head, person.head);
    expect(clothes, isNull);
    expect(opened.bare, isNull);
    expect(await alphaAt(opened.person!, 5, 5), 0);
    expect(await alphaAt(opened.person!, 40, 60), 255);
    // It is not looked for again, which only works on a phone.
    expect(await opened.cutOut(), isTrue);

    // Leaving without a change writes nothing.
    await later.keep(opened, again).finish(again.plan!, make);
    expect(asked, hasLength(1));
    person.dispose();
    opened.dispose();
  });

  test('other clothes are there again too', () async {
    final store = IdPhotoStore(storage), person = await portrait(dressed: true);
    await store.keep(person).finish(const PhotoPlan(attire: Attire.suitNavy), (_) async => Uint8List(1));
    final (opened, clothes) = await store.open(store.photos!.single);
    expect(opened.bare, isNotNull);
    expect(opened.body, person.body);
    expect(clothes!.front.width, greaterThan(0));
    clothes.front.dispose();
    clothes.behind?.dispose();
    person.dispose();
    opened.dispose();
  });

  test('a change replaces the finished photo, and never the one that was taken', () async {
    final store = IdPhotoStore(storage), person = await portrait();
    final keeper = store.keep(person);
    await keeper.finish(const PhotoPlan(), (_) async => Uint8List.fromList([1]));
    final first = store.photos!.single, taken = await first.taken.readAsBytes();

    // Corrected by hand: how ScanDoc cut it out stays too, to start again from.
    person.correct(await box(0xFF2040A0, 40, 60), bare: false);
    await keeper.finish(const PhotoPlan(background: Color(0xFFFFFFFF)), (_) async => Uint8List.fromList([2]));
    final second = store.photos!.single;
    expect(second.id, first.id);
    expect(second.file.path, isNot(first.file.path), reason: 'Flutter would show the old one');
    expect(await second.file.readAsBytes(), [2]);
    expect(await second.taken.readAsBytes(), taken);
    expect(
      filesOf(second),
      [second.file.uri.pathSegments.last, 'person.png', 'person_first.png', 'photo.jpg', 'photo.json']..sort(),
    );

    final (opened, _) = await store.open(second);
    expect(await alphaAt(opened.person!, 30, 60), 0);
    expect(await alphaAt(opened.automatic(bare: false)!, 30, 60), 255);
    person.dispose();
    opened.dispose();
  });

  test('deleting can be undone until ScanDoc starts again', () async {
    final store = IdPhotoStore(storage), person = await portrait();
    await store.keep(person).finish(const PhotoPlan(), (_) async => Uint8List(1));
    person.dispose();
    final photo = store.photos!.single;
    await store.remove(photo);
    expect(store.photos, isEmpty);
    expect(await photo.file.exists(), isFalse);
    await store.putBack(photo);
    expect(store.photos, [photo]);
    expect(await photo.file.exists(), isTrue);

    await store.remove(photo);
    expect(await IdPhotoStore(storage).load(), isEmpty);
    expect(Directory('${root.path}/id_photos').listSync(), isEmpty);
  });

  test('nothing is lost: older photos, and one that was only just taken', () async {
    final folder = Directory('${root.path}/id_photos');
    await Directory('${folder.path}/b').create(recursive: true);
    await File('${folder.path}/a_99x128.jpg').writeAsBytes([1]);
    await File('${folder.path}/b/photo.jpg').writeAsBytes([2]);
    await File('${folder.path}/something.txt').writeAsBytes([3]);
    final [taken, old] = await IdPhotoStore(storage).load();
    expect((old.width, old.canEdit), (99, false));
    expect((taken.canEdit, taken.file.path), (true, taken.taken.path));
  });

  test('without a background, only a PNG stays see-through', () async {
    // Something in the middle, and nothing around it.
    void middle(Canvas canvas, Rect place) =>
        canvas.drawRect(place.deflate(place.width / 4), Paint()..color = const Color(0xFF2040A0));
    final png = img.decodePng(await singlePhoto(PhotoSize.twoInch, middle, format: PhotoFormat.png))!;
    expect((png.numChannels, png.getPixel(2, 2).a, png.getPixel(300, 300).a), (4, 0, 255));
    final jpg = img.decodeJpg(await singlePhoto(PhotoSize.twoInch, middle))!;
    expect(jpg.getPixel(2, 2).r, greaterThan(250));
    // Some websites refuse pictures that could be see-through.
    void whole(Canvas canvas, Rect place) => canvas.drawRect(place, Paint()..color = const Color(0xFF2040A0));
    expect(img.decodePng(await singlePhoto(PhotoSize.twoInch, whole, format: PhotoFormat.png))!.numChannels, 3);
  });
}
