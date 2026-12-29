import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../screens/document_screen.dart';
import '../screens/merge_screen.dart';
import '../screens/stamp_screen.dart';
import '../services/exporter.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import 'common.dart';
import 'document_actions.dart';
import 'document_lock_dialogs.dart';
import 'folders.dart';
import 'glass.dart';
import 'nav_bar.dart';
import 'office_icon.dart';
import 'page_actions.dart';
import 'rename_dialog.dart';
import 'tool_button.dart';

// Selecting documents in the list, and what can be done with several at once.

/// The IDs of the selected documents, in the order they were tapped. Null while
/// nobody is selecting.
class DocumentSelection extends ValueNotifier<Set<String>?> {
  DocumentSelection() : super(null);

  /// Selects a document, or takes it out again. The first one starts it.
  void toggle(String id) {
    final ids = {...?value};
    if (!ids.remove(id)) ids.add(id);
    value = ids;
  }

  /// Adds the others from old to new, the order they were made in. The list
  /// starts with the newest.
  void addAll(List<ScanDocument> docs) => value = {...?value, for (final doc in docs.reversed) doc.id};

  void close() => value = null;
}

/// How many documents are selected, above the list.
class SelectionBar extends StatelessWidget {
  const SelectionBar({super.key, required this.selection, required this.docs});

  final DocumentSelection selection;

  /// All documents in the list.
  final List<ScanDocument> docs;

  @override
  Widget build(BuildContext context) {
    final ids = selection.value ?? const {};
    final count = docs.where((doc) => ids.contains(doc.id)).length;
    final every = count == docs.length;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: NavBar.colorOf(context),
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x330B1E4A), blurRadius: 14, offset: Offset(0, 4))],
      ),
      child: Theme(
        data: darkTheme,
        child: Material(
          type: MaterialType.transparency,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(
                children: [
                  IconButton(
                    onPressed: selection.close,
                    icon: const Icon(Icons.close, color: Colors.white),
                    tooltip: 'Stop selecting',
                  ),
                  Expanded(
                    flex: 2,
                    child: Semantics(
                      liveRegion: true,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          count == 0 ? 'None selected' : '$count selected',
                          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => every ? selection.value = {} : selection.addAll(docs),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(every ? 'Unselect all' : 'Select all'),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Puts tools for the selected documents in the place of the tab bar, for as
/// long as someone is selecting. The back button stops that too.
class SelectionTools extends StatelessWidget {
  const SelectionTools({super.key, required this.selection, required this.child});

  final DocumentSelection selection;

  /// The tab bar.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<DocumentsStore>();
    return ValueListenableBuilder(
      valueListenable: selection,
      builder: (_, ids, _) => PopScope(
        canPop: ids == null,
        onPopInvokedWithResult: (popped, _) => popped ? null : selection.close(),
        child: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 240),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, shown) => SlideTransition(
            position: shown.drive(Tween(begin: const Offset(0, 1), end: Offset.zero)),
            child: child,
          ),
          layoutBuilder: (now, before) => Stack(alignment: Alignment.bottomCenter, children: [...before, ?now]),
          child: ids == null ? child : _tools(context, [for (final id in ids) ?store.byId(id)]),
        ),
      ),
    );
  }

  Widget _tools(BuildContext context, List<ScanDocument> docs) {
    // A document can be empty, after deleting its pages.
    final full = [for (final doc in docs) if (doc.pageCount > 0) doc];
    return Container(
      // As high as the tab bar, so that nothing in the list moves.
      height: NavBar.height + MediaQuery.paddingOf(context).bottom,
      alignment: Alignment.bottomCenter,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: NavBar.colorOf(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: const [BoxShadow(color: Color(0x260B1E4A), blurRadius: 8, offset: Offset(0, -2))],
        ),
        child: Theme(
          data: darkTheme,
          child: Material(
            type: MaterialType.transparency,
            child: SafeArea(
              top: false,
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: NavBar.height, maxWidth: 480),
                    child: Row(
                      children: [
                        ToolButton(
                          Icons.download_outlined,
                          'Save',
                          full.isEmpty ? null : () => _save(context, selection, full),
                        ),
                        ToolButton(
                          Icons.ios_share,
                          'Share',
                          full.isEmpty ? null : () => _share(context, selection, full),
                        ),
                        ToolButton(
                          Icons.merge,
                          'Merge',
                          full.length < 2 ? null : () => _merge(context, selection, full),
                        ),
                        ToolButton(
                          Icons.drive_file_move_outlined,
                          'Folder',
                          docs.isEmpty ? null : () => _move(context, selection, docs),
                        ),
                        ToolButton(
                          Icons.more_horiz,
                          'More',
                          docs.isEmpty ? null : () => _more(context, selection, docs, full),
                        ),
                        ToolButton(
                          Icons.delete_outline,
                          'Delete',
                          docs.isEmpty ? null : () => _delete(context, selection, docs),
                          danger: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What several documents can be saved or shared as.
enum _As {
  pdf(Icons.picture_as_pdf_outlined, 'PDF', ExportFormat.pdf),
  zip(Icons.folder_zip_outlined, 'ZIP file', ExportFormat.pdf),
  pictures(Icons.image_outlined, 'Pictures', null),
  word(null, 'Word', ExportFormat.word),
  powerPoint(null, 'PowerPoint', ExportFormat.powerPoint);

  const _As(this.icon, this.label, this.format);

  /// Null for Word and PowerPoint, which have their own.
  final IconData? icon;
  final String label;

  /// Of the files. Null for pictures.
  final ExportFormat? format;

  bool get isFree => this != word && this != powerPoint;

  /// Only a PDF can have a password.
  bool get canLock => this == pdf || this == zip;
}

/// Asks what to make of the documents. Null if cancelled, or if it needs Premium.
Future<_As?> _askAs(BuildContext context, List<ScanDocument> docs, {required bool share}) async {
  final fullAccess = context.read<MembershipStore>().hasFullAccess;
  final place = share ? '' : ', in $downloadsFolder';
  final notes = {
    _As.pdf: 'One file each$place',
    _As.zip: 'All PDFs in one file$place',
    _As.pictures: share ? 'Every page' : 'Every page, in your photo gallery',
    _As.word: 'Text you can edit, laid out like the scan',
    _As.powerPoint: 'Every page on its own slide, one file each',
  };
  final how = await showGlassSheet<_As>(
    context,
    title: '${share ? 'Share' : 'Save'} ${countDocuments(docs.length)} as',
    builder: (sheet) => [
      for (final as in _As.values)
        if (share || canDownload || as == _As.pictures)
          ListTile(
            leading: as.icon == null ? OfficeIcon(as.format!) : Icon(as.icon),
            title: Text(as.label),
            subtitle: Text(notes[as]!),
            trailing: fullAccess || as.isFree ? null : const PremiumLock(),
            onTap: () => Navigator.pop(sheet, as),
          ),
    ],
  );
  if (how == null || how.isFree || !context.mounted) return how;
  var may = false;
  await requirePremium(context, 'Exporting to Word and PowerPoint', () => may = true);
  return may ? how : null;
}

/// Says which of several documents something is about.
void Function(String label) _about(int i, List<ScanDocument> docs, void Function(String label) say) =>
    docs.length == 1 ? say : (label) => say('${i + 1} of ${docs.length}: $label');

/// Makes the file of one document. Null if it has no text for Word.
Future<File?> _build(
  BuildContext context,
  ScanDocument doc,
  ExportFormat format,
  void Function(String label) say, {
  bool another = false,
}) {
  final store = context.read<DocumentsStore>(), membership = context.read<MembershipStore>();
  final label = 'Building ${format == ExportFormat.pdf ? 'PDF' : 'the ${format.label} file'}…';
  say(label);
  return format == ExportFormat.pdf
      ? buildPdf(store, membership, doc, say, another: another)
      : createOffice(
          doc,
          store.storage,
          format,
          another: another,
          onPages: reading(say, then: label),
          onLayouts: rebuilding(say, then: label),
        );
}

/// One ZIP file with a PDF of each document.
Future<File> _zip(BuildContext context, List<ScanDocument> docs, void Function(String label) say) async {
  final files = <File>[];
  for (final (i, doc) in docs.indexed) {
    if (!context.mounted) throw const Stopped();
    files.add((await _build(context, doc, ExportFormat.pdf, _about(i, docs, say), another: i > 0))!);
  }
  say('Packing the ZIP file…');
  return createZip(files, docs.length == 1 ? docs.single.name : DocumentsStore.nameNow('ScanDoc'));
}

/// Says for which documents there is no Word file.
void _sayNoText(BuildContext context, List<ScanDocument> docs) => showMessage(
      context,
      'No text found',
      'ScanDoc could not read any text in ${nameDocuments(docs)}, so there is no Word file. '
          'Try PowerPoint or PDF, which keep the pages as pictures.',
    );

/// Saves one document after the other. If someone stops it, or one can't be
/// saved, those that are left stay selected.
Future<void> _save(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) async {
  final how = await _askAs(context, docs, share: false);
  if (how == null || !context.mounted) return;
  await withDocuments(context, docs, (docs) async {
    if (!how.canLock && !await confirmUnprotected(context, docs)) return;
    if (!context.mounted || !await askToSave(context) || !context.mounted) return;
    final store = context.read<DocumentsStore>(), membership = context.read<MembershipStore>();
    final left = {for (final doc in docs) doc.id};
    final empty = <ScanDocument>[];
    var saved = 0, pages = 0;
    Object? problem;
    try {
      await withSteps(context, 'Saving…', canStop: true, (say) async {
        if (how == _As.zip) {
          final zip = await _zip(context, docs, say);
          await downloadFile(zip, zip.uri.pathSegments.last, zipMimeType);
          await countExport(store, membership, docs);
          saved = docs.length;
          return left.clear();
        }
        for (final (i, doc) in docs.indexed) {
          final tell = _about(i, docs, say);
          if (how.format case final format?) {
            if (!context.mounted) return;
            final file = await _build(context, doc, format, tell);
            if (file == null) {
              empty.add(doc);
              continue;
            }
            await downloadFile(file, format.fileName(doc), format.mimeType);
            if (how == _As.pdf) await countExport(store, membership, [doc]);
          } else {
            await saveImages(
              doc,
              doc.pages,
              store.storage,
              onPages: (done, total) => tell('Saving page ${done + 1} of $total…'),
            );
            pages += doc.pages.length;
          }
          saved++;
          left.remove(doc.id);
        }
      });
    } catch (e) {
      problem = e;
    }
    selection.value = left.isEmpty ? null : left;
    if (!context.mounted) return;

    final files = how != _As.pictures;
    final what = switch (how) {
      _As.zip => 'ZIP file',
      _As.pictures => countPictures(pages),
      _ => '${saved == 1 ? '' : '$saved '}${how.label}${how != _As.pdf ? saved == 1 ? ' file' : ' files' : saved == 1 ? '' : 's'}',
    };
    final result = '$what saved ${files ? 'in $downloadsFolder' : 'to your gallery'}';
    if (problem != null && problem is! Stopped) {
      final failed = docs.where((doc) => left.contains(doc.id) && !empty.contains(doc)).first;
      return showMessage(
        context,
        how == _As.zip ? 'Could not save the ZIP file' : 'Could not save “${failed.name}”',
        [if (saved > 0) '$result. The others are still selected.', '$problem'].join('\n\n'),
      );
    }
    if (saved > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(left.isEmpty ? result : '$result. The others are still selected.'),
        persist: false,
        duration: Duration(seconds: files ? 8 : 4),
        action: files ? SnackBarAction(label: 'Show', onPressed: () => _openDownloads(context)) : null,
      ));
    }
    if (empty.isNotEmpty) _sayNoText(context, empty);
  });
}

Future<void> _openDownloads(BuildContext context) async {
  if (await showDownloads() || !context.mounted) return;
  showMessage(context, 'Could not open the folder', 'Open the Files app of your phone. The files are in $downloadsFolder.');
}

/// Shares them together.
Future<void> _share(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) async {
  final how = await _askAs(context, docs, share: true);
  if (how == null || !context.mounted) return;
  await withDocuments(context, docs, (docs) async {
    if (!how.canLock && !await confirmUnprotected(context, docs) || !context.mounted) return;
    final store = context.read<DocumentsStore>(), membership = context.read<MembershipStore>();
    final empty = <ScanDocument>[];
    try {
      final files = await withSteps(context, 'Preparing…', canStop: true, (say) async {
        if (how == _As.zip) return [await _zip(context, docs, say)];
        final format = how.format;
        if (format == null) {
          return createImages(
            docs,
            store.storage,
            onPages: (done, total) => say('Preparing picture ${done + 1} of $total…'),
          );
        }
        final files = <File>[];
        for (final (i, doc) in docs.indexed) {
          if (!context.mounted) throw const Stopped();
          final file = await _build(context, doc, format, _about(i, docs, say), another: files.isNotEmpty);
          file == null ? empty.add(doc) : files.add(file);
        }
        return files;
      });
      var shared = false;
      if (files.isNotEmpty) {
        shared = await shareFiles(
          files,
          how == _As.zip ? zipMimeType : how.format?.mimeType ?? 'image/jpeg',
          title: docs.length == 1 ? docs.single.name : countDocuments(docs.length),
        );
      }
      if (shared && how.canLock) await countExport(store, membership, docs);
      if (shared) selection.value = empty.isEmpty ? null : {for (final doc in empty) doc.id};
      if (empty.isNotEmpty && context.mounted) _sayNoText(context, empty);
    } on Stopped {
      // Nothing was shared, and all of them are still selected.
    } catch (e) {
      if (context.mounted) showMessage(context, 'Could not share the documents', '$e');
    }
  });
}

/// Puts all pages in a new document, and opens it.
Future<void> _merge(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) =>
    withDocuments(context, docs, (docs) async {
      final order = await Navigator.of(context).push(
        MaterialPageRoute<MergeOrder>(builder: (_) => MergeScreen(docs: docs)),
      );
      if (order == null || !context.mounted) return;
      final store = context.read<DocumentsStore>();
      try {
        final created = await withProgress(
          context,
          'Merging the documents…',
          () => store.merge(order.ids, keep: order.keep),
        );
        selection.close();
        await store.use(created.id, () async {
          if (context.mounted) await openPage<void>(context, DocumentScreen(docId: created.id));
        });
      } catch (e) {
        if (context.mounted) showMessage(context, 'Could not merge the documents', '$e');
      }
    });

Future<void> _move(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) async {
  if (await moveDocuments(context, docs)) selection.close();
}

Future<void> _delete(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) async {
  if (await deleteDocuments(context, docs)) selection.close();
}

/// What else can be done with them. [full] has those with pages.
Future<void> _more(
  BuildContext context,
  DocumentSelection selection,
  List<ScanDocument> docs,
  List<ScanDocument> full,
) async {
  final action = await showGlassSheet<Future<void> Function(BuildContext, DocumentSelection, List<ScanDocument>)>(
    context,
    title: countDocuments(docs.length),
    builder: (sheet) => [
      for (final (icon, title, note, action, needsPages) in [
        (Icons.print_outlined, 'Print', 'All pages, one after the other', _print, true),
        (Icons.edit_outlined, 'Rename', 'One name for all, with numbers', _rename, false),
        (Icons.lock_outline, 'Lock with a password', 'The same password for all', _lock, true),
        (
          Icons.branding_watermark_outlined,
          'Watermark and page numbers',
          'The same for all, each with its own numbers',
          _stamp,
          true,
        ),
        (Icons.auto_fix_high, 'Filter', 'The same on every page', _filter, true),
      ])
        ListTile(
          enabled: !needsPages || full.isNotEmpty,
          leading: Icon(icon),
          title: Text(title),
          subtitle: docs.length == 1 ? null : Text(note),
          onTap: () => Navigator.pop(sheet, action),
        ),
    ],
  );
  if (action != null && context.mounted) await action(context, selection, action == _rename ? docs : full);
}

Future<void> _print(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) =>
    withDocuments(context, docs, (docs) => printPages(context, docs));

Future<void> _rename(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) async {
  if (docs.length == 1) {
    await renameDocument(context, docs.single);
    return selection.close();
  }
  final store = context.read<DocumentsStore>(), messenger = ScaffoldMessenger.of(context);
  final names = await askNames(context, docs);
  if (names == null) return;
  await store.renameAll(names);
  selection.close();
  showUndo(
    messenger,
    '${countDocuments(names.length)} renamed',
    () => store.renameAll({for (final doc in docs) doc.id: doc.name}),
  );
}

Future<void> _lock(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) async {
  final left = await lockDocuments(context, docs);
  if (left != null) selection.value = left.isEmpty ? null : left;
}

Future<void> _stamp(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) =>
    withDocuments(context, docs, (docs) async {
      final store = context.read<DocumentsStore>();
      final saved = await openPage<bool>(context, StampScreen(docIds: [for (final doc in docs) doc.id]));
      if (saved != true || !context.mounted) return;
      selection.close();
      showUndo(ScaffoldMessenger.of(context), 'Saved for ${countDocuments(docs.length)}', () {
        // Those with a password are locked again by now.
        if (!context.mounted) return;
        withDocuments(context, docs, (_) => store.setStamps({for (final doc in docs) doc.id: doc.stamps}));
      });
    });

Future<void> _filter(BuildContext context, DocumentSelection selection, List<ScanDocument> docs) =>
    withDocuments(context, docs, (docs) async {
      if (await filterDocuments(context, docs)) selection.close();
    });
