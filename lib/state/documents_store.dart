import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../services/document_lock.dart';
import '../services/image_ops.dart';
import '../services/marks.dart';
import '../services/page_changes.dart';
import '../services/page_text.dart';
import '../services/storage.dart';

/// What it takes to change a locked document while it is open. This is only
/// kept in memory.
class _Opened {
  _Opened(this.key, this.password, Iterable<String> sealed) : sealed = {...sealed};

  /// The document's own key.
  final Uint8List key;
  final String password;

  /// The page files that are sealed already.
  final Set<String> sealed;
}

/// All documents on this device. Every change is saved to disk right away.
class DocumentsStore extends ChangeNotifier {
  DocumentsStore(this.storage, this._docs);

  final Storage storage;
  List<ScanDocument> _docs;

  List<ScanDocument> get documents => List.unmodifiable(_docs);

  ScanDocument? byId(String id) {
    for (final d in _docs) {
      if (d.id == id) return d;
    }
    return null;
  }

  static Future<DocumentsStore> load(Storage storage) async {
    final store = DocumentsStore(storage, await storage.loadDocuments());
    // ScanDoc may have been stopped while a locked document was open.
    store._inTurn(() async {
      for (final doc in store._docs) {
        if (doc.lock != null) await store._clean(doc.files, doc.lock);
      }
    }).ignore();
    return store;
  }

  Future<void> _commit(List<ScanDocument> next) async {
    _docs = [for (final d in next) identical(d, byId(d.id)) ? d : _sealed(d)];
    notifyListeners();
    // New pages of a locked document go first: the list must never name a page
    // that only exists readable.
    if (_opened.isNotEmpty) await _inTurn(_sealNew);
    await storage.saveDocuments(_docs);
  }

  Future<void> _update(String id, ScanDocument Function(ScanDocument d) change) =>
      _commit([for (final d in _docs) d.id == id ? change(d) : d]);

  /// Deletes page files no remaining document uses, also those sealed with [lock].
  Future<void> _deleteOrphans(Iterable<ScanPage> removed, [DocumentLock? lock]) =>
      _inTurn(() => _clean({for (final p in removed) ...[p.file, p.original]}, lock));

  Future<void> _clean(Set<String> files, DocumentLock? lock) async {
    final readable = {for (final d in _docs) if (!isClosed(d)) ...d.files};
    final locks = <String, List<DocumentLock>>{};
    for (final d in _docs) {
      if (d.lock case final lock?) {
        for (final file in lock.files) {
          (locks[file] ??= []).add(lock);
        }
      }
    }
    Future<bool> exists(String file) => storage.resolve(file).exists();

    for (final file in files) {
      final needed = readable.contains(file), sealed = locks[file] ?? const [];
      // Never the last copy of a page that is still needed.
      if (!needed && (await Future.wait([for (final l in sealed) exists(l.sealedFile(file))])).every((e) => e)) {
        await storage.deletePageFile(file);
      }
      if (lock != null && !sealed.any((l) => l.id == lock.id) && (!needed || await exists(file))) {
        await storage.deletePageFile(file, lock: lock);
      }
    }
  }

  // Documents with a password. On the phone they are only kept encrypted. When
  // one is opened, readable copies of its pages are made, so that everything
  // works as with other documents, and deleted again when nothing uses it.

  final _opened = <String, _Opened>{};

  /// How many things use a document now.
  final _users = <String, int>{};

  /// Opening, closing and deleting go one after another.
  Future<void> _last = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() work) {
    final result = _last.then((_) => work());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  static const _contents = 'contents';

  static List<String> _withText(Iterable<String> files) => [for (final f in files) ...[f, textFileFor(f)]];

  /// Whether a document is locked, and nobody entered its password.
  bool isClosed(ScanDocument doc) => doc.lock != null && !_opened.containsKey(doc.id);

  /// The password of a locked document while it is open, for its PDFs.
  String? passwordOf(String docId) => _opened[docId]?.password;

  /// Runs [action], which uses a document. If it is locked, it closes when the
  /// last of them is finished.
  Future<T> use<T>(String docId, Future<T> Function() action) async {
    _users[docId] = (_users[docId] ?? 0) + 1;
    try {
      return await action();
    } finally {
      final left = _users[docId]! - 1;
      left == 0 ? _users.remove(docId) : _users[docId] = left;
      if (left == 0 && _opened.containsKey(docId)) await _inTurn(() => _close(docId));
    }
  }

  /// Opens a locked document, inside [use]. Returns false if this is not its
  /// password.
  Future<bool> open(String docId, String password, {OnFiles? onFiles}) => _inTurn(() async {
        final lock = byId(docId)?.lock;
        if (lock == null || _opened.containsKey(docId)) return true;
        final key = await lock.open(password);
        if (key == null) return false;
        final sealed = unseal(key, _contents, lock.contents);
        if (sealed == null) throw const FormatException('The document is damaged');
        final contents = jsonDecode(utf8.decode(sealed)) as Map<String, dynamic>;
        try {
          await openFiles(storage.root.path, lock, key, _withText(lock.files), onFiles: onFiles);
        } catch (_) {
          await _clean({...lock.files}, lock);
          rethrow;
        }
        // Asked again, because it can have another name by now.
        final doc = byId(docId)?.opened(contents);
        if (doc == null) return true;
        final pages = [for (final p in doc.pages) ?await storage.existing(p)];
        _opened[docId] = _Opened(key, password, lock.files);
        _replace(doc.withPages(pages));
        return true;
      });

  /// Locks a document with a password, inside [use].
  Future<void> lock(String docId, String password, {OnFiles? onFiles}) => _inTurn(() async {
        if (byId(docId)!.lock != null) throw StateError('This document has a password already');
        final (lock, key) = await DocumentLock.create(password);
        final files = byId(docId)!.files;
        try {
          await sealFiles(storage.root.path, lock, key, _withText(files), onFiles: onFiles);
          final doc = byId(docId)!;
          _opened[docId] = _Opened(key, password, files);
          _replace(_sealed(doc.copyWith(lock: () => lock, updatedAt: doc.updatedAt)));
          await _sealNew();
          await _saveTwice();
        } catch (_) {
          _opened.remove(docId);
          if (byId(docId) case final doc? when doc.lock != null) {
            _replace(doc.copyWith(lock: () => null, updatedAt: doc.updatedAt));
            try {
              await storage.saveDocuments(_docs);
            } catch (_) {
              // Its pages stay, so in the worst case the new password opens it.
            }
          }
          for (final file in files) {
            await storage.deletePageFile(file, lock: lock);
          }
          rethrow;
        }
      });

  /// Takes the password off a document that is open.
  Future<void> removeLock(String docId) => _inTurn(() async {
        final doc = byId(docId)!, lock = doc.lock, opened = _opened[docId];
        if (lock == null) return;
        if (opened == null) throw StateError('A closed document has no pages to keep');
        await keepFiles(storage.root.path, _withText(doc.files));
        _opened.remove(docId);
        _replace(doc.copyWith(lock: () => null, updatedAt: doc.updatedAt));
        try {
          await _saveTwice();
        } catch (_) {
          _opened[docId] = opened;
          _replace(doc);
          rethrow;
        }
        await _clean(doc.files, lock);
      });

  Future<void> _close(String docId) async {
    final opened = _opened[docId], doc = byId(docId);
    if (opened == null || _users.containsKey(docId)) return;
    if (doc == null) {
      _opened.remove(docId);
      return;
    }
    // The text that was read since, and what an earlier error left out.
    await sealFiles(storage.root.path, doc.lock!, opened.key, _withText(doc.files));
    if (_users.containsKey(docId)) return;
    _opened.remove(docId);
    _replace(byId(docId)!.closed());
    await storage.saveDocuments(_docs);
    await _clean(doc.files, doc.lock);
  }

  /// Puts what is in an open, locked document in its lock. That is all of it
  /// that gets saved.
  ScanDocument _sealed(ScanDocument doc) {
    final lock = doc.lock, opened = _opened[doc.id];
    if (lock == null) return doc;
    if (opened == null) {
      if (doc.pages.isNotEmpty) throw StateError('A closed document can’t get pages');
      return doc;
    }
    final contents = seal(opened.key, _contents, utf8.encode(jsonEncode(doc.contents())));
    return doc.copyWith(
      lock: () => lock.around(contents, doc.pages.isEmpty ? const [] : [...doc.files], doc.pages.length),
      updatedAt: doc.updatedAt,
    );
  }

  Future<void> _sealNew() async {
    for (final MapEntry(key: id, value: opened) in _opened.entries.toList()) {
      final doc = byId(id);
      final files = doc?.files.difference(opened.sealed) ?? const {};
      if (files.isEmpty) continue;
      await sealFiles(storage.root.path, doc!.lock!, opened.key, files);
      opened.sealed.addAll(files);
    }
  }

  void _replace(ScanDocument doc) {
    _docs = [for (final d in _docs) d.id == doc.id ? doc : d];
    notifyListeners();
  }

  /// The backup is one save behind. After this it doesn't have the document
  /// from before anymore: readable, or with files that are gone.
  Future<void> _saveTwice() async {
    await storage.saveDocuments(_docs);
    await storage.saveDocuments(_docs);
  }

  /// Changes the edits of the given pages, one at a time, always starting from
  /// the untouched original. [onProgress] gets the number of finished pages.
  Future<void> editPages(
    String docId,
    Iterable<String> pageIds,
    PageEdits Function(ScanPage page) change, {
    void Function(int done)? onProgress,
  }) =>
      use(docId, () async {
        var done = 0;
        for (final id in pageIds.toList()) {
          final page = _page(docId, id);
          if (page != null) await _editPage(docId, page, change(page));
          onProgress?.call(++done);
        }
      });

  /// Finds the paper in each page and crops to it. Returns how many were found.
  /// Leaves pages alone that were drawn on, or that are one side of a book.
  Future<int> autoCrop(String docId, Iterable<String> pageIds, {void Function(int done)? onProgress}) async {
    var found = 0, done = 0;
    for (final id in pageIds.toList()) {
      final page = _page(docId, id);
      final leave = page == null ||
          page.edits.marks.isNotEmpty ||
          byId(docId)!.pages.any((p) => p.id != id && p.original == page.original);
      final corners = leave ? null : await detectCorners(page);
      if (corners != null) {
        await _editPage(docId, page!, page.edits.withCorners(corners));
        found++;
      }
      onProgress?.call(++done);
    }
    return found;
  }

  /// Corners of the paper on the page's original image, or null if unclear.
  Future<List<double>?> detectCorners(ScanPage page) => _detect(storage.resolve(page.original).path);

  Future<Map<PageFilter, Uint8List>> filterPreviews(ScanPage page) =>
      _previews(storage.resolve(page.original).path, page.edits);

  /// The page image with every edit except its marks, to draw on.
  Future<Uint8List> pageWithoutMarks(ScanPage page) async {
    final edits = page.edits.withMarks(const []);
    if (page.edits.marks.isEmpty) return storage.resolve(page.file).readAsBytes();
    if (edits.isNone) return storage.resolve(page.original).readAsBytes();
    return (await _render(storage.resolve(page.original).path, edits)).bytes;
  }

  /// The scan with nothing changed but its crop, so that it covers the page.
  Future<Uint8List> pageBefore(ScanPage page) async {
    final crop = PageEdits(corners: page.edits.corners);
    if (crop.isNone) return storage.resolve(page.original).readAsBytes();
    return (await _render(storage.resolve(page.original).path, crop)).bytes;
  }

  /// What is different between [before] and the page as it is now.
  Future<PageChanges> pageChanges(Uint8List before, ScanPage page) =>
      _findChanges(before, storage.resolve(page.file).path);

  // Static, so the isolates don't try to copy the whole store.
  static Future<PageChanges> _findChanges(Uint8List before, String path) =>
      Isolate.run(() => findChangesFile(before, path));
  static Future<List<double>?> _detect(String path) => Isolate.run(() => detectDocumentFile(path));
  static Future<Rendered> _render(String path, PageEdits edits) => Isolate.run(() => renderEditsFile(path, edits));
  static Future<Uint8List> _compose(List<String> paths) => Isolate.run(() => composeCardFiles(paths));
  static Future<double?> _fold(String path) => Isolate.run(() => findFoldFile(path));
  static Future<Map<PageFilter, Uint8List>> _previews(String path, PageEdits edits) =>
      Isolate.run(() => filterPreviewsFile(path, edits));

  ScanPage? _page(String docId, String pageId) => byId(docId)?.pages.where((p) => p.id == pageId).firstOrNull;

  Future<void> _editPage(String docId, ScanPage page, PageEdits edits) async {
    final String file;
    final int width, height;
    if (edits.isNone) {
      if (page.file == page.original) return;
      file = page.original;
      (width, height) = await storage.imageSize(file);
    } else {
      final result = await _render(storage.resolve(page.original).path, edits);
      file = await storage.storeEdited(
        edits.marks.isEmpty ? result.bytes : await burnMarks(result.bytes, edits.marks),
      );
      (width, height) = (result.width, result.height);
    }
    // Look the page up again: it may have been rotated or deleted meanwhile.
    final current = _page(docId, page.id);
    if (current == null) {
      if (file != page.original) await storage.deletePageFile(file);
      return;
    }
    await _update(
      docId,
      (d) => d.copyWith(
        pages: [for (final p in d.pages) p.id == page.id ? p.withImage(file, width, height, edits) : p],
      ),
    );
    await _deleteOrphans([current], byId(docId)?.lock);
  }

  static String _defaultName([String kind = 'Scan']) {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '$kind ${n.year}-${two(n.month)}-${two(n.day)} ${two(n.hour)}.${two(n.minute)}';
  }

  Future<ScanDocument> _create(List<ScanPage> pages, {String? kind, PageSizeKey pageSize = PageSizeKey.auto}) async {
    final now = DateTime.now();
    final doc = ScanDocument(
      id: newId(),
      name: _defaultName(kind ?? 'Scan'),
      createdAt: now,
      updatedAt: now,
      pages: pages,
      pageSize: pageSize,
    );
    await _commit([doc, ..._docs]);
    return doc;
  }

  Future<List<ScanPage>> _store(List<String> imagePaths, void Function(int done)? onProgress) async {
    final pages = <ScanPage>[];
    for (final path in imagePaths) {
      pages.add(await storage.storePageImage(path));
      onProgress?.call(pages.length);
    }
    return pages;
  }

  /// [kind] starts the name, for example "Receipt". [filter] goes on every page.
  /// [onProgress] gets the number of stored pages.
  Future<ScanDocument> createFromScan(
    List<String> imagePaths, {
    String? kind,
    PageFilter filter = PageFilter.original,
    void Function(int done)? onProgress,
  }) async {
    final doc = await _create(await _store(imagePaths, onProgress), kind: kind);
    if (filter != PageFilter.original) {
      await editPages(doc.id, [for (final p in doc.pages) p.id], (p) => p.edits.withFilter(filter));
    }
    return byId(doc.id)!;
  }

  /// One A4 page with both sides of a card at their real size.
  Future<ScanDocument> createFromCard(List<String> sides) async => _create(
        [await storage.storePageBytes(await _compose(sides), 'jpg')],
        kind: 'ID card',
        pageSize: PageSizeKey.a4,
      );

  /// One sheet of ID photos, on the paper it was made for.
  Future<ScanDocument> createFromPhotoSheet(Uint8List jpeg, PageSizeKey paper) async =>
      _create([await storage.storePageBytes(jpeg, 'jpg')], kind: 'ID photo', pageSize: paper);

  /// Cuts photos of an open book at the fold. Both pages keep the whole photo
  /// as their original, so the cut can be moved with the crop tool.
  Future<ScanDocument> createFromBook(List<String> imagePaths, {void Function(int done)? onProgress}) async {
    final pages = <ScanPage>[];
    for (final (i, path) in imagePaths.indexed) {
      onProgress?.call(i);
      final photo = await storage.storePageImage(path);
      final source = storage.resolve(photo.file).path;
      final fold = await _fold(source);
      if (fold == null) {
        pages.add(photo);
        continue;
      }
      for (final (left, right) in [(0.0, fold), (fold, 1.0)]) {
        final edits = PageEdits(corners: [left, 0, right, 0, right, 1, left, 1]);
        final half = await _render(source, edits);
        pages.add(ScanPage(
          id: newId(),
          file: await storage.storeEdited(half.bytes),
          original: photo.file,
          width: half.width,
          height: half.height,
          edits: edits,
        ));
      }
    }
    return _create(pages, kind: 'Book');
  }

  Future<void> appendScans(String docId, List<String> imagePaths, {void Function(int done)? onProgress}) =>
      use(docId, () async {
        final pages = await _store(imagePaths, onProgress);
        await _update(docId, (d) => d.copyWith(pages: [...d.pages, ...pages]));
      });

  Future<ScanDocument> createFromPdf(Stream<Uint8List> pngPages) async => _create(await _storeRendered(pngPages));

  /// Puts pages before the page at [at], where 0 is the first; past the last
  /// page they go at the end. Returns how many were added.
  Future<int> insertRenderedPages(String docId, Stream<Uint8List> pngPages, {required int at}) =>
      use(docId, () async {
        final pages = await _storeRendered(pngPages);
        await _update(docId, (d) {
          final i = at.clamp(0, d.pages.length);
          return d.copyWith(pages: [...d.pages.take(i), ...pages, ...d.pages.skip(i)]);
        });
        return pages.length;
      });

  /// Stores pages one by one as they arrive, so a long PDF is never in memory
  /// as a whole. Keeps nothing if one of them fails.
  Future<List<ScanPage>> _storeRendered(Stream<Uint8List> pngPages) async {
    final pages = <ScanPage>[];
    try {
      await for (final png in pngPages) {
        pages.add(await storage.storePageBytes(png, 'png'));
      }
      if (pages.isEmpty) throw const FormatException('No pages in this PDF');
    } catch (_) {
      await _deleteOrphans(pages);
      rethrow;
    }
    return pages;
  }

  Future<void> removePages(String docId, Set<String> pageIds) async {
    final doc = byId(docId);
    if (doc == null) return;
    final removed = doc.pages.where((p) => pageIds.contains(p.id)).toList();
    await _update(docId, (d) => d.copyWith(pages: d.pages.where((p) => !pageIds.contains(p.id)).toList()));
    await _deleteOrphans(removed, doc.lock);
  }

  /// Moves the selected pages into a new document and returns it. It has the
  /// same password, if there is one.
  Future<ScanDocument> cutPages(String docId, Set<String> pageIds) async {
    final source = byId(docId)!;
    final now = DateTime.now();
    final created = source.copyWith(
      id: newId(),
      name: '${source.name} (part)',
      createdAt: now,
      pages: source.pages.where((p) => pageIds.contains(p.id)).toList(),
    );
    if (_opened[docId] case final opened?) _opened[created.id] = opened;
    await _commit([
      created,
      for (final d in _docs)
        d.id == docId ? d.copyWith(pages: d.pages.where((p) => !pageIds.contains(p.id)).toList()) : d,
    ]);
    return created;
  }

  Future<void> rotatePages(String docId, Set<String> pageIds, {int degrees = 90}) => _update(
        docId,
        (d) => d.copyWith(
          pages: [for (final p in d.pages) pageIds.contains(p.id) ? p.copyWith(rotation: (p.rotation + degrees) % 360) : p],
        ),
      );

  /// Moves the selected pages one step earlier (-1) or later (+1), as a block.
  Future<void> movePages(String docId, Set<String> pageIds, int direction) => _update(docId, (d) {
        final pages = [...d.pages];
        final order = direction < 0
            ? List.generate(pages.length, (i) => i)
            : List.generate(pages.length, (i) => pages.length - 1 - i);
        for (final i in order) {
          final j = i + direction;
          if (!pageIds.contains(pages[i].id) || j < 0 || j >= pages.length || pageIds.contains(pages[j].id)) continue;
          final tmp = pages[i];
          pages[i] = pages[j];
          pages[j] = tmp;
        }
        return d.copyWith(pages: pages);
      });

  Future<void> rename(String docId, String name) =>
      _update(docId, (d) => d.copyWith(name: name.trim().isEmpty ? _defaultName() : name.trim()));

  Future<void> setLayout(String docId, {PageSizeKey? pageSize, PaperOrientation? orientation}) =>
      _update(docId, (d) => d.copyWith(pageSize: pageSize, orientation: orientation));

  /// Takes the watermark off this document for good.
  Future<void> removeWatermark(String docId) => _update(docId, (d) => d.copyWith(watermarkRemoved: true));

  /// Lets someone on the Free plan draw on and sign this document.
  Future<void> unlockMarkup(String docId) => _update(docId, (d) => d.copyWith(markupUnlocked: true));

  /// Lets someone on the Free plan translate this document.
  Future<void> unlockTranslate(String docId) => _update(docId, (d) => d.copyWith(translateUnlocked: true));

  /// The watermark and page numbers of this document.
  Future<void> setStamps(String docId, Stamps stamps) => _update(docId, (d) => d.copyWith(stamps: stamps));

  Future<void> deleteDocument(String docId) async {
    final doc = byId(docId);
    if (doc == null) return;
    await _commit(_docs.where((d) => d.id != docId).toList());
    _opened.remove(docId);
    await _inTurn(() => _clean(doc.files, doc.lock));
  }
}
