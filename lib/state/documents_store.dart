import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../services/image_ops.dart';
import '../services/marks.dart';
import '../services/storage.dart';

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

  static Future<DocumentsStore> load(Storage storage) async => DocumentsStore(storage, await storage.loadDocuments());

  Future<void> _commit(List<ScanDocument> next) async {
    _docs = next;
    notifyListeners();
    await storage.saveDocuments(_docs);
  }

  Future<void> _update(String id, ScanDocument Function(ScanDocument d) change) =>
      _commit([for (final d in _docs) d.id == id ? change(d) : d]);

  /// Deletes page files no remaining document uses.
  Future<void> _deleteOrphans(Iterable<ScanPage> removed) async {
    final inUse = {for (final d in _docs) for (final p in d.pages) ...[p.file, p.original]};
    for (final p in removed) {
      for (final file in {p.file, p.original}) {
        if (!inUse.contains(file)) await storage.deletePageFile(file);
      }
    }
  }

  /// Changes the edits of the given pages, one at a time, always starting from
  /// the untouched original. [onProgress] gets the number of finished pages.
  Future<void> editPages(
    String docId,
    Iterable<String> pageIds,
    PageEdits Function(ScanPage page) change, {
    void Function(int done)? onProgress,
  }) async {
    var done = 0;
    for (final id in pageIds.toList()) {
      final page = _page(docId, id);
      if (page != null) await _editPage(docId, page, change(page));
      onProgress?.call(++done);
    }
  }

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

  // Static, so the isolates don't try to copy the whole store.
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
    await _deleteOrphans([current]);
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

  Future<void> appendScans(String docId, List<String> imagePaths, {void Function(int done)? onProgress}) async {
    final pages = await _store(imagePaths, onProgress);
    await _update(docId, (d) => d.copyWith(pages: [...d.pages, ...pages]));
  }

  Future<ScanDocument> createFromPdf(Stream<Uint8List> pngPages) async => _create(await _storeRendered(pngPages));

  /// Puts pages before the page at [at], where 0 is the first; past the last
  /// page they go at the end. Returns how many were added.
  Future<int> insertRenderedPages(String docId, Stream<Uint8List> pngPages, {required int at}) async {
    final pages = await _storeRendered(pngPages);
    await _update(docId, (d) {
      final i = at.clamp(0, d.pages.length);
      return d.copyWith(pages: [...d.pages.take(i), ...pages, ...d.pages.skip(i)]);
    });
    return pages.length;
  }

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
    await _deleteOrphans(removed);
  }

  /// Moves the selected pages into a new document and returns it.
  Future<ScanDocument> cutPages(String docId, Set<String> pageIds) async {
    final source = byId(docId)!;
    final now = DateTime.now();
    final created = source.copyWith(
      id: newId(),
      name: '${source.name} (part)',
      createdAt: now,
      pages: source.pages.where((p) => pageIds.contains(p.id)).toList(),
    );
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

  Future<void> deleteDocument(String docId) async {
    final doc = byId(docId);
    await _commit(_docs.where((d) => d.id != docId).toList());
    if (doc != null) await _deleteOrphans(doc.pages);
  }
}
