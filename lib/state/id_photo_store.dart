import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../services/attire.dart';
import '../services/id_photo.dart';
import '../services/storage.dart';

/// What is below the face: nothing, a card with a name, or an empty card.
enum TagKind { none, filled, empty }

/// Everything someone chose for an ID photo, to go on with later.
class PhotoPlan {
  const PhotoPlan({
    this.size = PhotoSize.twoInch,
    this.background,
    this.attire,
    this.fit,
    this.tag = TagKind.none,
    this.name = '',
    this.signature,
    this.view,
  });

  final PhotoSize size;

  /// As in [PhotoLook].
  final ui.Color? background;
  final Attire? attire;

  /// Null while the clothes fit by themselves.
  final ClothesFit? fit;
  final TagKind tag;
  final String name;
  final Signature? signature;

  /// Null while ScanDoc places the photo.
  final PhotoView? view;

  Map<String, dynamic> toJson() => {
        'size': size.name,
        'background': ?background?.toARGB32(),
        'attire': ?attire?.name,
        if (fit case final f?) 'fit': [f.size, f.wide, f.x, f.y],
        'tag': tag.name,
        'name': name,
        'signature': ?signature?.toJson(),
        if (view case final v?) 'view': [v.x, v.y, v.high],
      };

  factory PhotoPlan.fromJson(Map<String, dynamic> j) => PhotoPlan(
        size: PhotoSize.values.asNameMap()[j['size']] ?? PhotoSize.twoInch,
        background: switch (j['background']) { final int color => ui.Color(color), _ => null },
        attire: Attire.values.asNameMap()[j['attire']],
        fit: switch (_numbers(j['fit'])) {
          [final size, final wide, final x, final y] => (size: size, wide: wide, x: x, y: y),
          _ => null,
        },
        tag: TagKind.values.asNameMap()[j['tag']] ?? TagKind.none,
        name: j['name'] as String? ?? '',
        signature: j['signature'] == null ? null : Signature.fromJson(j['signature']),
        view: switch (_numbers(j['view'])) {
          [final x, final y, final high] => (x: x, y: y, high: high),
          _ => null,
        },
      );
}

List<double> _numbers(dynamic json) => [for (final v in json as List? ?? const []) (v as num).toDouble()];

/// An ID photo that stays in ScanDoc.
class KeptIdPhoto {
  const KeptIdPhoto({
    required this.id,
    required this.file,
    required this.madeAt,
    required this.width,
    required this.aspect,
    this.plan,
    this.facts,
  });

  final String id;

  /// How it looks now: a JPEG, or a PNG if it has no background. Every change
  /// makes a new file, or Flutter would go on showing the old one.
  final File file;
  final DateTime madeAt;

  /// How wide it is on paper, in points.
  final double width;

  /// How wide it is for its height.
  final double aspect;

  /// Null for photos from before version 0.11. Of those only the finished photo was
  /// kept, so they can't be changed.
  final PhotoPlan? plan;
  final PortraitFacts? facts;

  bool get canEdit => plan != null;
  bool get isSeeThrough => plan?.background == seeThrough;

  /// The photo as it was taken.
  File get taken => canEdit ? File('${file.parent.path}/${_Names.taken}') : file;

  /// Everything that belongs to it.
  FileSystemEntity get _all => canEdit ? file.parent : file;
}

abstract final class _Names {
  static const taken = 'photo.jpg', notes = 'photo.json';
  static const person = 'person.png', bare = 'bare.png';
  static const automaticPerson = 'person_first.png', automaticBare = 'bare_first.png';

  /// Behind the name of what was deleted, for as long as it can be undone.
  static const deleted = '.deleted';
}

/// The ID photos on this phone. Each has a folder with the photo as it was taken,
/// what was cut out of it, what was chosen, and how it looks now. They are only
/// looked for when someone wants to see them.
class IdPhotoStore extends ChangeNotifier {
  IdPhotoStore(Storage storage) : _folder = Directory('${storage.root.path}/id_photos');

  final Directory _folder;

  /// The newest first. Null until [load] is done.
  List<KeptIdPhoto>? get photos => _photos;
  List<KeptIdPhoto>? _photos;

  Future<void>? _loading;

  Future<List<KeptIdPhoto>> load() async {
    await (_loading ??= _load());
    return _photos ?? const [];
  }

  Future<void> _load() async {
    final found = <KeptIdPhoto>[];
    try {
      if (await _folder.exists()) {
        await for (final entry in _folder.list()) {
          try {
            // Nobody wanted it back the last time ScanDoc was open.
            if (entry.path.endsWith(_Names.deleted)) {
              await entry.delete(recursive: true);
            } else if (await _read(entry) case final photo?) {
              found.add(photo);
            }
          } catch (_) {
            // The others can still be used.
          }
        }
      }
    } on FileSystemException {
      // What was found is better than nothing.
    }
    _show(found);
  }

  static Future<KeptIdPhoto?> _read(FileSystemEntity entry) async {
    final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    if (entry is File) {
      final size = RegExp(r'_(\d+)x(\d+)\.jpg$').firstMatch(name);
      if (size == null) return null;
      final width = double.parse(size[1]!);
      return KeptIdPhoto(
        id: name,
        file: entry,
        madeAt: await entry.lastModified(),
        width: width,
        aspect: width / double.parse(size[2]!),
      );
    }
    final notes = File('${entry.path}/${_Names.notes}'), taken = File('${entry.path}/${_Names.taken}');
    if (!await notes.exists()) {
      // ScanDoc was stopped right after the photo was taken.
      if (!await taken.exists()) return null;
      const plan = PhotoPlan();
      return KeptIdPhoto(
        id: name,
        file: taken,
        madeAt: await taken.lastModified(),
        width: plan.size.width,
        aspect: plan.size.aspect,
        plan: plan,
      );
    }
    final json = jsonDecode(await notes.readAsString()) as Map<String, dynamic>;
    final finished = File('${entry.path}/${json['finished']}');
    final plan = PhotoPlan.fromJson(json['plan'] as Map<String, dynamic>);
    return KeptIdPhoto(
      id: name,
      file: await finished.exists() ? finished : taken,
      madeAt: DateTime.parse(json['madeAt'] as String),
      width: plan.size.single.width,
      aspect: plan.size.single.aspect,
      plan: plan,
      facts: _factsFrom(json),
    );
  }

  static PortraitFacts? _factsFrom(Map<String, dynamic> json) => switch (_numbers(json['head'])) {
        [final x, final y, final size, final lean] => (
            head: (chinX: x, chinY: y, size: size, lean: lean),
            top: (json['top'] as num).toDouble(),
            body: switch (_numbers(json['body'])) {
              [final neck, final shoulders, final neckline] => (neck: neck, shoulders: shoulders, neckline: neckline),
              _ => null,
            },
          ),
        _ => null,
      };

  /// Adds [photos], in the place of older ones with the same ID.
  void _show(Iterable<KeptIdPhoto> photos) {
    final ids = {for (final p in photos) p.id};
    // IDs start with the time.
    _photos = [...photos, ...?_photos?.where((p) => !ids.contains(p.id))]..sort((a, b) => b.id.compareTo(a.id));
    notifyListeners();
  }

  /// Opens one to go on with, and its clothes if it has other ones.
  Future<(Portrait, AttirePictures?)> open(KeptIdPhoto photo) async {
    Future<ui.Image?> picture(String name) async {
      final file = File('${photo.file.parent.path}/$name');
      try {
        return await file.exists() ? await openPhoto(await file.readAsBytes()) : null;
      } catch (_) {
        // It is cut out again.
        return null;
      }
    }

    final taken = await openPhoto(await photo.taken.readAsBytes());
    final person = await picture(_Names.person);
    // The head is cut out of the person.
    final bare = person == null ? null : await picture(_Names.bare);
    final portrait = Portrait.again(taken, photo.facts, (
      person: person,
      bare: bare,
      automaticPerson: person == null ? null : await picture(_Names.automaticPerson),
      automaticBare: bare == null ? null : await picture(_Names.automaticBare),
    ));
    try {
      return (portrait, bare == null ? null : await photo.plan?.attire?.open());
    } catch (_) {
      portrait.dispose();
      rethrow;
    }
  }

  /// Keeps [portrait] while someone works on it: as [photo], or as a new one.
  IdPhotoKeeper keep(Portrait portrait, [KeptIdPhoto? photo]) => IdPhotoKeeper._(this, portrait, photo);

  Future<void> _last = Future.value();

  Future<void> _inTurn(Future<void> Function() work) {
    final next = _last.then((_) => work());
    _last = next.catchError((_) {});
    return next;
  }

  /// Takes a photo off the list. Until ScanDoc is opened again, [putBack] undoes it.
  Future<void> remove(KeptIdPhoto photo) {
    _photos = [...?_photos?.where((p) => p.id != photo.id)];
    notifyListeners();
    return _inTurn(() => photo._all.rename('${photo._all.path}${_Names.deleted}'));
  }

  Future<void> putBack(KeptIdPhoto photo) {
    final all = photo._all, path = '${all.path}${_Names.deleted}';
    return _inTurn(() async {
      await (all is Directory ? Directory(path) : File(path)).rename(all.path);
      _show([photo]);
    });
  }
}

/// Keeps one ID photo while someone works on it. The large pictures are written as
/// soon as they are there, so that leaving takes no time.
class IdPhotoKeeper {
  IdPhotoKeeper._(this._store, this._portrait, KeptIdPhoto? photo)
      : id = photo?.id ?? newId(),
        _madeAt = photo?.madeAt ?? DateTime.now(),
        _kept = photo {
    if (photo == null) return;
    _written.addAll(_pictures);
    _made = _madeOf(photo.plan!);
  }

  final IdPhotoStore _store;
  final Portrait _portrait;
  final String id;
  final DateTime _madeAt;
  KeptIdPhoto? _kept;

  /// The pictures as they are in the folder, only to see if they were replaced.
  final _written = <String, ui.Image?>{};

  /// What the finished photo was made from.
  (String notes, ui.Image? person)? _made;

  Future<void> _last = Future.value();

  Directory get _folder => Directory('${_store._folder.path}/$id');

  Map<String, ui.Image?> get _pictures {
    final (:person, :bare, :automaticPerson, :automaticBare) = _portrait.pictures;
    return {
      _Names.taken: _portrait.photo,
      _Names.person: person,
      _Names.bare: bare,
      _Names.automaticPerson: automaticPerson,
      _Names.automaticBare: automaticBare,
    };
  }

  /// One after the other. Nothing is left to do when the portrait is gone.
  Future<void> _inTurn(Future<void> Function() work) {
    final next = _last.then((_) async {
      if (!_portrait.isClosed) await work();
    });
    _last = next.catchError((_) {});
    return next;
  }

  /// Writes what was cut out since the last time.
  Future<void> pictures() => _inTurn(_writePictures);

  Future<void> _writePictures() async {
    final now = _pictures;
    // Copies, because someone can replace one while another is written.
    final changed = {
      for (final MapEntry(key: name, value: image) in now.entries)
        if (!identical(image, _written[name])) name: image?.clone(),
    };
    try {
      for (final MapEntry(key: name, value: image) in changed.entries) {
        if (image == null) {
          final file = File('${_folder.path}/$name');
          if (await file.exists()) await file.delete();
        } else if (name == _Names.taken) {
          final pixels = (await image.toByteData())!;
          await _write(name, await Storage.encodeJpeg(pixels, image.width, image.height));
        } else {
          await _write(name, (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        }
        _written[name] = now[name];
      }
    } finally {
      for (final image in changed.values) {
        image?.dispose();
      }
    }
  }

  Map<String, dynamic> _notesOf(PhotoPlan plan) {
    final (:head, :top, :body) = _portrait.facts;
    return {
      'madeAt': _madeAt.toIso8601String(),
      'plan': plan.toJson(),
      'head': [head.chinX, head.chinY, head.size, head.lean],
      'top': top,
      if (body != null) 'body': [body.neck, body.shoulders, body.neckline],
    };
  }

  (String, ui.Image?) _madeOf(PhotoPlan plan) {
    final (:person, :bare, automaticPerson: _, automaticBare: _) = _portrait.pictures;
    return (jsonEncode(_notesOf(plan)), plan.attire == null ? person : bare);
  }

  /// Keeps what was chosen, and the finished photo that [make] makes. Does nothing
  /// if it is all as it was.
  Future<void> finish(PhotoPlan plan, Future<Uint8List> Function(PhotoFormat format) make) => _inTurn(() async {
        await _writePictures();
        final made = _madeOf(plan), notes = _notesOf(plan), facts = _portrait.facts;
        if (_made == made) return;

        final format = plan.background == seeThrough ? PhotoFormat.png : PhotoFormat.jpg;
        final file = File('${_folder.path}/${newId()}.${format.extension}'), old = _kept?.file;
        await _write(file.uri.pathSegments.last, await make(format));
        await _write(_Names.notes, utf8.encode(jsonEncode({...notes, 'finished': file.uri.pathSegments.last})));
        _made = made;
        _kept = KeptIdPhoto(
          id: id,
          file: file,
          madeAt: _madeAt,
          width: plan.size.single.width,
          aspect: plan.size.single.aspect,
          plan: plan,
          facts: facts,
        );
        await _store.load();
        _store._show([_kept!]);
        if (old == null || old.path.endsWith(_Names.taken)) return;
        try {
          await old.delete();
        } on FileSystemException {
          // It goes when the photo is deleted.
        }
      });

  /// Never leaves half a file behind under its own name.
  Future<void> _write(String name, List<int> bytes) async {
    final half = File('${_folder.path}/$name.half');
    await half.parent.create(recursive: true);
    await half.writeAsBytes(bytes, flush: true);
    await half.rename('${_folder.path}/$name');
  }
}
