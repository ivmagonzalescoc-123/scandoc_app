import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../screens/add_pages_screen.dart';
import '../screens/document_screen.dart';
import '../screens/documents_tab.dart';
import '../services/scanner.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import 'common.dart';
import 'document_actions.dart';
import 'document_lock_dialogs.dart';
import 'filter_picker.dart';
import 'glass.dart';

// What can be done with several pages at once, also of several documents.

Future<void> deletePages(BuildContext context, ScanDocument doc, Set<String> ids) async {
  final store = context.read<DocumentsStore>();
  final ok = await confirm(
    context,
    title: 'Delete ${countPages(ids.length)}?',
    body: ids.length == doc.pages.length
        ? 'This removes every page. The empty document stays so you can add pages.'
        : null,
    action: 'Delete',
    destructive: true,
  );
  if (ok) await store.removePages(doc.id, ids);
}

Future<void> cutPages(BuildContext context, ScanDocument doc, Set<String> ids) async {
  if (ids.length == doc.pages.length) {
    showMessage(context, 'Select fewer pages',
        'Cut moves pages into a new document, so at least one page has to stay here.');
    return;
  }
  final store = context.read<DocumentsStore>();
  final created = await store.cutPages(doc.id, ids);
  await store.use(created.id, () async {
    if (!context.mounted) return;
    final open = await confirm(
      context,
      title: 'Pages cut',
      body: '${ids.length} ${ids.length == 1 ? 'page was' : 'pages were'} moved to "${created.name}".'
          '${created.lock == null ? '' : ' It has the same password.'}',
      action: 'Open',
      cancel: 'Stay here',
    );
    if (open && context.mounted) await openPage<void>(context, DocumentScreen(docId: created.id));
  });
}

/// Asks for a filter, and shows what each of them does to the first page. Null
/// if cancelled, or if it needs Premium.
Future<PageFilter?> _chooseFilter(BuildContext context, String title, List<ScanPage> pages) async {
  if (pages.isEmpty) return null;
  final fullAccess = context.read<MembershipStore>().hasFullAccess;
  final now = {for (final page in pages) page.edits.filter};
  final filter = await showGlassSheet<PageFilter>(
    context,
    title: title,
    builder: (sheet) => [
      FilterPicker(
        page: pages.first,
        selected: now.length == 1 ? now.single : null,
        fullAccess: fullAccess,
        large: true,
        onPick: (filter) => Navigator.pop(sheet, filter),
      ),
    ],
  );
  if (filter == null || !context.mounted) return null;
  if (!filter.isFree) {
    if (!fullAccess) {
      await requirePremium(context, 'The ${filterLabels[filter]} filter', () {});
      return null;
    }
    context.read<MembershipStore>().notePremiumUse();
  }
  return filter;
}

/// Puts [filters], by the ID of the page, on pages of these documents. Returns
/// how many pages have theirs, also if someone stopped it on the way, or null if
/// it failed.
Future<int?> _putFilters(BuildContext context, List<ScanDocument> docs, Map<String, PageFilter> filters) async {
  final store = context.read<DocumentsStore>(), total = filters.length;
  var done = 0;
  try {
    await withSteps(context, total == 1 ? 'Changing the page…' : 'Page 1 of $total…', canStop: true, (say) async {
      for (final doc in docs) {
        final pages = [for (final page in doc.pages) if (filters.containsKey(page.id)) page];
        // Only those that look different after it, because each takes a while.
        final change = [for (final page in pages) if (page.edits.filter != filters[page.id]) page.id];
        done += pages.length - change.length;
        await store.editPages(
          doc.id,
          change,
          (page) => page.edits.withFilter(filters[page.id]!),
          onProgress: (_) {
            if (++done < total) say('Page ${done + 1} of $total…');
          },
        );
      }
    });
  } on Stopped {
    // The pages that have the filter keep it.
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not apply the filter', '$e');
    return null;
  }
  return done;
}

/// Puts one filter on every page of several documents. Returns whether it did,
/// also if someone stopped it on the way.
Future<bool> filterDocuments(BuildContext context, List<ScanDocument> docs) async {
  final pages = [for (final doc in docs) ...doc.pages], all = countPages(pages.length);
  final filter = await _chooseFilter(context, 'Filter ${countDocuments(docs.length)}, $all', pages);
  if (filter == null || !context.mounted) return false;
  final done = await _putFilters(context, docs, {for (final page in pages) page.id: filter});
  if (done == null) return false;
  if (context.mounted) {
    final where = done == pages.length ? all : '$done of $all';
    showUndo(ScaffoldMessenger.of(context), '${filterLabels[filter]} on $where', () {
      if (!context.mounted) return;
      final before = {for (final page in pages) page.id: page.edits.filter};
      withDocuments(context, docs, (docs) => _putFilters(context, docs, before));
    });
  }
  return true;
}

Future<void> filterPages(BuildContext context, ScanDocument doc, Set<String> ids) async {
  final pages = [for (final page in doc.pages) if (ids.contains(page.id)) page];
  final filter = await _chooseFilter(context, 'Filter ${countPages(pages.length)}', pages);
  if (filter == null || !context.mounted) return;
  await _putFilters(context, [doc], {for (final page in pages) page.id: filter});
}

/// Scans more pages, or takes them from PDFs.
Future<void> addPages(BuildContext context, ScanDocument doc) async {
  final lock = context.read<MembershipStore>().hasFullAccess ? null : const PremiumLock();
  final scan = await showGlassSheet<bool>(
    context,
    title: 'Add pages',
    builder: (sheet) => [
      ListTile(
        leading: const Icon(Icons.document_scanner_outlined),
        title: const Text('Scan pages'),
        subtitle: const Text('Added at the end'),
        trailing: lock,
        onTap: () => Navigator.pop(sheet, true),
      ),
      ListTile(
        leading: const Icon(Icons.picture_as_pdf_outlined),
        title: const Text('Add PDFs'),
        subtitle: const Text('Choose the pages and where they go'),
        trailing: lock,
        onTap: () => Navigator.pop(sheet, false),
      ),
    ],
  );
  if (scan == null || !context.mounted) return;
  await (scan
      ? requirePremium(context, 'Adding pages', () => _addScans(context, doc))
      : requirePremium(context, 'Joining PDFs into one', () => _addPdfs(context, doc)));
}

void _added(BuildContext context, int pages) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${countPages(pages)} added')));

Future<void> _addScans(BuildContext context, ScanDocument doc) async {
  final store = context.read<DocumentsStore>();
  final images = await runScanner(context, ScanMode.batch);
  if (images.isEmpty || !context.mounted) return;
  try {
    await withPages(
      context,
      'Adding',
      images.length,
      (progress) => store.appendScans(doc.id, images, onProgress: progress),
    );
    await cleanScannerCache();
    if (context.mounted) _added(context, images.length);
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not add the pages', '$e');
  }
}

Future<void> _addPdfs(BuildContext context, ScanDocument doc) async {
  final store = context.read<DocumentsStore>();
  try {
    final pdfs = await pickPdfs(several: true);
    if (pdfs.isEmpty || !context.mounted) return;
    final add = await Navigator.of(context).push(
      MaterialPageRoute<PagesToAdd>(builder: (_) => AddPagesScreen(doc: doc, pdfs: pdfs)),
    );
    if (add == null || !context.mounted) return;
    Stream<Uint8List> render() async* {
      for (final (pdf, pages) in add.parts) {
        yield* renderPdf(pdf.bytes, pages: pages);
      }
    }

    final added = await withProgress(
      context,
      'Adding the pages…',
      () => store.insertRenderedPages(doc.id, render(), at: add.at),
    );
    if (context.mounted) _added(context, added);
  } catch (_) {
    if (context.mounted) {
      showMessage(context, 'Could not import PDF',
          'That file could not be read as a PDF. It may be damaged or password protected.');
    }
  }
}
