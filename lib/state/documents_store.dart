import 'package:flutter/foundation.dart';

import '../models.dart';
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
    final inUse = {for (final d in _docs) for (final p in d.pages) p.file};
    for (final p in removed) {
      if (!inUse.contains(p.file)) await storage.deletePageFile(p.file);
    }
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

  Future<void> rotatePages(String docId, Set<String> pageIds) => _update(
        docId,
        (d) => d.copyWith(
          pages: [for (final p in d.pages) pageIds.contains(p.id) ? p.copyWith(rotation: (p.rotation + 90) % 360) : p],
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

  Future<void> setLayout(String docId, {PageSizeKey? pageSize, MarginKey? margin}) =>
      _update(docId, (d) => d.copyWith(pageSize: pageSize, margin: margin));

  Future<void> deleteDocument(String docId) async {
    final doc = byId(docId);
    await _commit(_docs.where((d) => d.id != docId).toList());
    if (doc != null) await _deleteOrphans(doc.pages);
  }
}
