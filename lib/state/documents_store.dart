import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../services/image_ops.dart';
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
  Future<int> autoCrop(String docId, Iterable<String> pageIds, {void Function(int done)? onProgress}) async {
    var found = 0, done = 0;
    for (final id in pageIds.toList()) {
      final page = _page(docId, id);
      final corners = page == null ? null : await detectCorners(page);
      if (page != null && corners != null) {
        await _editPage(docId, page, page.edits.withCorners(corners));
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

  // Static, so the isolates don't try to copy the whole store.
  static Future<List<double>?> _detect(String path) => Isolate.run(() => detectDocumentFile(path));
  static Future<Rendered> _render(String path, PageEdits edits) => Isolate.run(() => renderEditsFile(path, edits));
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
      file = await storage.storeEdited(result.bytes);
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

  static String _defaultName() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'Scan ${n.year}-${two(n.month)}-${two(n.day)} ${two(n.hour)}.${two(n.minute)}';
  }

  Future<ScanDocument> createFromScan(List<String> imagePaths) async {
    final pages = [for (final path in imagePaths) await storage.storePageImage(path)];
    final now = DateTime.now();
    final doc = ScanDocument(id: newId(), name: _defaultName(), createdAt: now, updatedAt: now, pages: pages);
    await _commit([doc, ..._docs]);
    return doc;
  }

  Future<void> appendScans(String docId, List<String> imagePaths) async {
    final pages = [for (final path in imagePaths) await storage.storePageImage(path)];
    await _update(docId, (d) => d.copyWith(pages: [...d.pages, ...pages]));
  }

  Future<void> appendRenderedPages(String docId, List<Uint8List> pngPages) async {
    final pages = [for (final png in pngPages) await storage.storePageBytes(png, 'png')];
    await _update(docId, (d) => d.copyWith(pages: [...d.pages, ...pages]));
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

  Future<void> deleteDocument(String docId) async {
    final doc = byId(docId);
    await _commit(_docs.where((d) => d.id != docId).toList());
    if (doc != null) await _deleteOrphans(doc.pages);
  }
}
