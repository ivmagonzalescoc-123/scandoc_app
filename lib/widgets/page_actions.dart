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
import 'glass.dart';

// What can be done with several pages of a document at once.

const filterLabels = <PageFilter, String>{
  PageFilter.original: 'Original',
  PageFilter.blackWhite: 'B&W',
  PageFilter.enhance: 'Magic color',
  PageFilter.vivid: 'Vivid',
  PageFilter.lighten: 'Lighten',
  PageFilter.grayscale: 'Grayscale',
};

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

Future<void> filterPages(BuildContext context, ScanDocument doc, Set<String> ids) async {
  final store = context.read<DocumentsStore>();
  final fullAccess = context.read<MembershipStore>().hasFullAccess;
  final filter = await showGlassSheet<PageFilter>(
    context,
    title: 'Filter ${countPages(ids.length)}',
    builder: (sheet) => [
      for (final f in PageFilter.values)
        ListTile(
          title: Text(filterLabels[f]!),
          trailing: fullAccess || f.isFree ? null : const PremiumLock(),
          onTap: () => Navigator.pop(sheet, f),
        ),
    ],
  );
  if (filter == null || !context.mounted) return;
  if (!filter.isFree) {
    if (!fullAccess) return requirePremium(context, 'The ${filterLabels[filter]} filter', () {});
    context.read<MembershipStore>().notePremiumUse();
  }
  try {
    await withProgress(
      context,
      'Applying ${filterLabels[filter]} to ${countPages(ids.length)}…',
      () => store.editPages(doc.id, ids, (p) => p.edits.withFilter(filter)),
    );
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not apply the filter', '$e');
  }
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
