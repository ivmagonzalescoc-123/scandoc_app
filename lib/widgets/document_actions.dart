import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../screens/markup_screen.dart';
import '../screens/page_editor_screen.dart';
import '../screens/stamp_screen.dart';
import '../screens/translate_screen.dart';
import '../services/ads.dart';
import '../services/exporter.dart';
import '../services/page_text.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../state/news_store.dart';
import 'common.dart';
import 'document_lock_dialogs.dart';
import 'folders.dart';
import 'glass.dart';
import 'office_icon.dart';
import 'paper_preview.dart';

// What can be done with a whole document, from its own screen or the list.

String countPages(int n) => '$n ${n == 1 ? 'page' : 'pages'}';

void _snack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Free exports have a watermark, unless an ad was watched for this one.
bool hasWatermark(MembershipStore membership, ScanDocument doc) => !membership.hasFullAccess && !doc.watermarkRemoved;

/// Call this after an export. An ad takes the watermark off only one of them.
Future<void> countExport(DocumentsStore store, MembershipStore membership, List<ScanDocument> docs) async {
  if (!membership.hasFullAccess) await store.restoreWatermark({for (final doc in docs) doc.id});
}

/// Makes a PDF by the rules of someone's plan. With [password], it only opens
/// with that. A locked document gives its PDFs its own.
Future<File> buildPdf(
  DocumentsStore store,
  MembershipStore membership,
  ScanDocument doc,
  void Function(String label) say, {
  String? password,
  bool another = false,
}) {
  final watermark = hasWatermark(membership, doc);
  if (!watermark && !doc.watermarkRemoved) membership.notePremiumUse();
  return createPdf(
    doc,
    store.storage,
    watermark: watermark,
    password: password ?? store.passwordOf(doc.id),
    another: another,
    onPages: reading(say, then: 'Building PDF…'),
  );
}

Future<void> exportPdf(BuildContext context, ScanDocument doc, {required bool share, String? password}) async {
  final store = context.read<DocumentsStore>(), membership = context.read<MembershipStore>();
  try {
    final file = await withSteps(
      context,
      'Building PDF…',
      (say) => buildPdf(store, membership, doc, say, password: password),
    );
    if (!context.mounted) return;
    if (await _deliver(context, doc, file, ExportFormat.pdf, share: share)) await countExport(store, membership, [doc]);
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not export PDF', '$e');
  }
}

/// Asks for a password, and saves or shares a PDF that only opens with it. The
/// password is not kept.
Future<void> exportLockedPdf(BuildContext context, ScanDocument doc) async {
  final choice = await showDialog<_LockedPdf>(
    context: context,
    builder: (_) => NewPasswordDialog<_LockedPdf>(
      title: 'PDF with a password',
      text: 'The PDF only opens with this password. ScanDoc doesn’t keep it and can’t get it back, so write it down.',
      actions: [
        ('Share', (password) => (password: password, share: true)),
        ('Save', (password) => (password: password, share: false)),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  await exportPdf(context, doc, share: choice.share, password: choice.password);
}

typedef _LockedPdf = ({String password, bool share});

/// The watermark and page numbers of this document. [page] is the one to show.
Future<void> editStamps(BuildContext context, ScanDocument doc, {int page = 0}) =>
    openPage(context, StampScreen(docIds: [doc.id], page: page));

/// Opens the phone's print window with all pages of these documents.
Future<void> printPages(BuildContext context, List<ScanDocument> docs) async {
  final store = context.read<DocumentsStore>(), membership = context.read<MembershipStore>();
  final parts = [for (final doc in docs) (doc: doc, watermark: hasWatermark(membership, doc))];
  if (parts.any((part) => !part.watermark && !part.doc.watermarkRemoved)) membership.notePremiumUse();
  try {
    await withProgress(context, 'Getting the pages ready…', () => printDocuments(parts, store.storage));
    // The phone doesn't tell if it was printed, or saved as a PDF from there.
    await countExport(store, membership, docs);
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not print', '$e');
  }
}

/// For Premium, or after an ad for this document.
Future<void> translateDocument(BuildContext context, ScanDocument doc, {int page = 0}) async {
  final membership = context.read<MembershipStore>(), store = context.read<DocumentsStore>();
  if (membership.hasFullAccess) {
    membership.notePremiumUse();
  } else if (!doc.translateUnlocked) {
    if (!await _watchAdOrUpgrade(
      context,
      AdKind.translate,
      title: 'Translate',
      premium: 'Translate any document without ads, plus every editing tool.',
    )) {
      return;
    }
    await store.unlockTranslate(doc.id);
  }
  if (context.mounted) await openPage<void>(context, TranslateScreen(docId: doc.id, page: page));
}

/// Tells which page is being read. That is the slow part, and only needed once.
OnPages reading(void Function(String label) say, {required String then}) => (done, total) {
      say(done < total && total > 1 ? 'Reading the text of page ${done + 1} of $total…' : then);
    };

/// The same while the pages are made again in Word.
OnPages rebuilding(void Function(String label) say, {required String then}) => (done, total) {
      say(done < total && total > 1 ? 'Rebuilding page ${done + 1} of $total…' : then);
    };

/// Saves or shares a file. Returns false if the user changed their mind.
Future<bool> _deliver(
  BuildContext context,
  ScanDocument doc,
  File file,
  ExportFormat format, {
  required bool share,
}) async {
  if (share) return shareFiles([file], format.mimeType, title: doc.name);
  final saved = await withProgress(context, 'Saving…', () => saveFile(doc, file, format));
  if (saved && context.mounted) _snack(context, 'Saved ${format.fileName(doc)}');
  return saved;
}

/// What a Word or PowerPoint file is like.
String officeNote(ExportFormat format) => format == ExportFormat.word
    ? 'Text you can edit, laid out like the scan'
    : 'Every page as a picture on its own slide';

/// A Word or PowerPoint file, for Premium.
Future<void> exportToOffice(BuildContext context, ScanDocument doc, ExportFormat format) =>
    requirePremium(context, 'Exporting to Word and PowerPoint', () => _exportOffice(context, doc, format));

Future<void> _exportOffice(BuildContext context, ScanDocument doc, ExportFormat format) async {
  if (!await confirmUnprotected(context, [doc]) || !context.mounted) return;
  final share = await showGlassSheet<bool>(
    context,
    title: format.label,
    builder: (sheet) => [
      ListTile(
        leading: const Icon(Icons.download),
        title: Text('Save as ${format.label}'),
        subtitle: Text(officeNote(format)),
        onTap: () => Navigator.pop(sheet, false),
      ),
      ListTile(
        leading: const Icon(Icons.share),
        title: Text('Share as ${format.label}'),
        subtitle: Text('Send it, or open it in Google ${format == ExportFormat.word ? 'Docs' : 'Slides'}'),
        onTap: () => Navigator.pop(sheet, true),
      ),
    ],
  );
  if (share == null || !context.mounted) return;
  final storage = context.read<DocumentsStore>().storage;
  try {
    final label = 'Building the ${format.label} file…';
    final file = await withSteps(
      context,
      label,
      (say) => createOffice(
        doc,
        storage,
        format,
        onPages: reading(say, then: label),
        onLayouts: rebuilding(say, then: label),
      ),
    );
    if (!context.mounted) return;
    if (file == null) {
      return showMessage(context, 'No text found', 'ScanDoc could not read any text on these pages. Try PowerPoint or PDF, which keep them as pictures.');
    }
    await _deliver(context, doc, file, format, share: share);
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not export to ${format.label}', '$e');
  }
}

/// Saves [pages], or the whole document, to the phone's photo gallery.
Future<void> downloadImages(BuildContext context, ScanDocument doc, [List<ScanPage>? pages]) async {
  if (!await confirmUnprotected(context, [doc]) || !context.mounted) return;
  final chosen = pages ?? doc.pages;
  final storage = context.read<DocumentsStore>().storage;
  try {
    if (!await askToSave(context) || !context.mounted) return;
    await withProgress(
      context,
      'Saving ${countPages(chosen.length)} as ${chosen.length == 1 ? 'a picture' : 'pictures'}…',
      () => saveImages(doc, chosen, storage),
    );
    if (context.mounted) _snack(context, '${countPictures(chosen.length)} saved to your gallery');
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not save the pictures', '$e');
  }
}

String countPictures(int n) => n == 1 ? 'Picture' : '$n pictures';

/// Whether pictures and downloads may be saved. Says how to allow it if not.
Future<bool> askToSave(BuildContext context) async {
  final may = await maySave();
  if (!may && context.mounted) {
    showMessage(context, 'Storage access needed', 'Allow ScanDoc to use the storage in your phone’s Settings, then try again.');
  }
  return may;
}

Future<void> sharePictures(BuildContext context, ScanDocument doc) async {
  if (!await confirmUnprotected(context, [doc]) || !context.mounted) return;
  final storage = context.read<DocumentsStore>().storage;
  try {
    final files = await withProgress(context, 'Preparing pictures…', () => createImages([doc], storage));
    await shareFiles(files, 'image/jpeg', title: doc.name);
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not share pictures', '$e');
  }
}

Future<void> showDocumentText(BuildContext context, ScanDocument doc) async {
  final storage = context.read<DocumentsStore>().storage;
  try {
    final text = await withSteps(
      context,
      'Reading text…',
      (say) => documentText(doc, storage, onPages: reading(say, then: 'Reading text…')),
    );
    if (!context.mounted) return;
    if (text.isEmpty) return showMessage(context, 'No text found', 'ScanDoc could not read any text on these pages.');
    final copy = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Text in this document'),
        content: SingleChildScrollView(child: SelectableText(text)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Copy all')),
        ],
      ),
    );
    if (copy != true) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) _snack(context, 'Text copied');
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not read the text', '$e');
  }
}

Future<void> renameDocument(BuildContext context, ScanDocument doc) async {
  final store = context.read<DocumentsStore>();
  final name = await promptText(context, title: 'Rename document', initial: doc.name);
  if (name != null) await store.rename(doc.id, name);
}

/// Asks first, and puts the documents in the trash. Returns whether it did.
Future<bool> deleteDocuments(BuildContext context, List<ScanDocument> docs) async {
  final store = context.read<DocumentsStore>(), messenger = ScaffoldMessenger.of(context);
  final one = docs.length == 1;
  final ok = await confirm(
    context,
    title: one ? 'Delete document?' : 'Delete ${docs.length} documents?',
    body: '${nameDocuments(docs)} will go to the trash. You can put ${one ? 'it' : 'them'} back for '
        '${DocumentsStore.trashDays} days.',
    action: 'Delete',
    destructive: true,
  );
  if (!ok) return false;
  final ids = {for (final doc in docs) doc.id};
  await store.moveToTrash(ids);
  showUndo(
    messenger,
    one ? 'Moved to the trash' : '${docs.length} documents moved to the trash',
    () => store.restore(ids),
  );
  return true;
}

String countDocuments(int n) => '$n ${n == 1 ? 'document' : 'documents'}';

/// Names a few documents, and counts the others.
String nameDocuments(List<ScanDocument> docs) {
  const most = 3;
  final others = docs.length <= most ? 0 : docs.length - most + 1;
  final names = [
    for (final doc in docs.take(docs.length - others)) '“${doc.name}”',
    if (others > 0) '$others others',
  ];
  return names.length == 1 ? names.single : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// Offers the ways to get this document without the watermark: an ad for one
/// export, or Premium for all of them.
Future<void> offerCleanPdf(BuildContext context, ScanDocument doc) async {
  final store = context.read<DocumentsStore>();
  if (!await _watchAdOrUpgrade(
    context,
    AdKind.watermark,
    title: 'Remove the ScanDoc watermark',
    premium: 'No ScanDoc watermark or ads on any document, plus every editing tool.',
  )) {
    return;
  }
  await store.removeWatermark(doc.id);
  if (context.mounted) _snack(context, 'The next PDF of this document has no ScanDoc watermark');
}

/// Whether this document may be drawn on and signed. On the Free plan it offers
/// to watch an ad for it first.
Future<bool> unlockMarkup(BuildContext context, ScanDocument doc) async {
  if (doc.markupUnlocked) return true;
  if (context.read<MembershipStore>().hasFullAccess) {
    context.read<MembershipStore>().notePremiumUse();
    return true;
  }
  final store = context.read<DocumentsStore>();
  if (!await _watchAdOrUpgrade(
    context,
    AdKind.markup,
    title: 'Draw and sign',
    premium: 'Draw on and sign any document without ads, plus every editing tool.',
  )) {
    return false;
  }
  await store.unlockMarkup(doc.id);
  return true;
}

/// Puts a signature on one page. Returns the ID of that page, or null if
/// nothing was signed.
Future<String?> signDocument(BuildContext context, ScanDocument doc) =>
    _markPage(context, doc, MarkupStart.sign, 'Which page to sign?');

/// Puts an ID photo, a scanned ID card or any other picture on one page, for
/// Premium. Returns the ID of that page, or null if nothing was added.
Future<String?> attachImage(BuildContext context, ScanDocument doc) async {
  String? page;
  await requirePremium(context, 'Attaching images', () async {
    page = await _markPage(context, doc, MarkupStart.image, 'On which page?');
  });
  return page;
}

Future<String?> _markPage(BuildContext context, ScanDocument doc, MarkupStart start, String question) async {
  final store = context.read<DocumentsStore>();
  final page = doc.pages.length == 1 ? doc.pages.single : await _choosePage(context, doc, question);
  if (page == null || !context.mounted) return null;
  if (!await unlockMarkup(context, doc) || !context.mounted) return null;
  final marks = await Navigator.of(context).push(
    MaterialPageRoute<List<Mark>>(fullscreenDialog: true, builder: (_) => MarkupScreen(page: page, start: start)),
  );
  if (marks == null || !context.mounted) return null;
  try {
    await withProgress(
      context,
      'Saving the page…',
      () => store.editPages(doc.id, [page.id], (p) => p.edits.withMarks(marks)),
    );
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not save the page', '$e');
    return null;
  }
  if (context.mounted) _snack(context, 'Page ${doc.pages.indexOf(page) + 1} saved');
  return page.id;
}

Future<ScanPage?> _choosePage(BuildContext context, ScanDocument doc, String question) => showGlassSheet<ScanPage>(
      context,
      title: question,
      builder: (sheet) {
        final width = (MediaQuery.sizeOf(sheet).width - 40 - 24) / 3;
        return [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (i, page) in doc.pages.indexed)
                  Semantics(
                    button: true,
                    label: 'Page ${i + 1}',
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => Navigator.pop(sheet, page),
                      child: SizedBox(
                        width: width,
                        child: Column(
                          children: [
                            SizedBox(
                              height: width * 1.3,
                              child: Center(
                                child: PaperPreview(
                                  page: page,
                                  pageSize: doc.pageSize,
                                  orientation: doc.orientation,
                                  width: width,
                                  maxHeight: width * 1.3,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text('${i + 1}'),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ];
      },
    );

Future<void> _editPages(BuildContext context, ScanDocument doc) =>
    openPage(context, PageEditorScreen(docId: doc.id));

/// Lets someone on the Free plan choose between an ad and Premium, or only shows
/// Premium while that ad is turned off. Returns whether an ad was watched to the
/// end.
Future<bool> _watchAdOrUpgrade(
  BuildContext context,
  AdKind ad, {
  required String title,
  required String premium,
}) async {
  final offered = RewardedAds.offered && context.read<NewsStore>().showsAd(ad);
  final watch = await showGlassSheet<bool>(
    context,
    title: title,
    builder: (sheet) => [
      if (offered)
        ListTile(
          leading: const Icon(Icons.play_circle_outline),
          title: const Text('Watch a short ad'),
          subtitle: Text(
            ad == AdKind.watermark
                ? 'For one PDF of this document. No account needed.'
                : 'Once, for this document. No account needed.',
          ),
          onTap: () => Navigator.pop(sheet, true),
        ),
      ListTile(
        leading: Icon(Icons.workspace_premium, color: premiumText(sheet)),
        title: const Text('Get Premium'),
        subtitle: Text(premium),
        onTap: () => Navigator.pop(sheet, false),
      ),
    ],
  );
  if (watch == null || !context.mounted) return false;
  if (!watch) {
    openUpgradeOrLogin(context);
    return false;
  }
  try {
    final earned = await withProgress(context, 'Loading the ad…', RewardedAds.watch);
    if (!earned && context.mounted) _snack(context, 'Watch the ad to the end to unlock this');
    return earned;
  } catch (e) {
    if (context.mounted) showMessage(context, 'The ad could not be shown', '$e');
    return false;
  }
}

/// Everything that can be done with a document in the list. What needs the pages
/// of a locked one asks for its password first.
Future<void> showDocumentMenu(BuildContext context, ScanDocument doc) async {
  Future<void> delete(BuildContext context, ScanDocument doc) => deleteDocuments(context, [doc]);
  Future<void> move(BuildContext context, ScanDocument doc) => moveDocuments(context, [doc]);
  final hasPages = doc.pageCount > 0, locked = doc.lock != null;
  final error = Theme.of(context).colorScheme.error;
  final action = await showGlassSheet<Future<void> Function(BuildContext, ScanDocument)>(
    context,
    title: doc.name,
    builder: (sheet) => [
      if (hasPages) ...[
        ListTile(
          leading: const Icon(Icons.picture_as_pdf_outlined),
          title: const Text('Save PDF'),
          onTap: () => Navigator.pop(sheet, (BuildContext c, ScanDocument d) => exportPdf(c, d, share: false)),
        ),
        ListTile(
          leading: const Icon(Icons.ios_share),
          title: const Text('Share PDF'),
          onTap: () => Navigator.pop(sheet, (BuildContext c, ScanDocument d) => exportPdf(c, d, share: true)),
        ),
        for (final format in const [ExportFormat.word, ExportFormat.powerPoint])
          ListTile(
            leading: OfficeIcon(format),
            title: Text(format.label),
            subtitle: Text(officeNote(format)),
            trailing: context.read<MembershipStore>().hasFullAccess ? null : const PremiumLock(),
            onTap: () => Navigator.pop(sheet, (BuildContext c, ScanDocument d) => exportToOffice(c, d, format)),
          ),
        ListTile(
          leading: const Icon(Icons.print_outlined),
          title: const Text('Print'),
          onTap: () => Navigator.pop(sheet, (BuildContext c, ScanDocument d) => printPages(c, [d])),
        ),
        if (!locked)
          ListTile(
            leading: const Icon(Icons.password),
            title: const Text('PDF with a password'),
            onTap: () => Navigator.pop(sheet, exportLockedPdf),
          ),
        ListTile(
          leading: const Icon(Icons.draw_outlined),
          title: const Text('Sign'),
          subtitle: const Text('Add your signature to a page'),
          onTap: () => Navigator.pop(sheet, signDocument),
        ),
        ListTile(
          leading: const Icon(Icons.add_photo_alternate_outlined),
          title: const Text('Attach an image'),
          subtitle: const Text('An ID photo, a scanned ID card, or a picture'),
          trailing: context.read<MembershipStore>().hasFullAccess ? null : const PremiumLock(),
          onTap: () => Navigator.pop(sheet, attachImage),
        ),
        ListTile(
          leading: const Icon(Icons.tune),
          title: const Text('Edit pages'),
          subtitle: const Text('Filter, crop, rotate or delete them'),
          onTap: () => Navigator.pop(sheet, _editPages),
        ),
        ListTile(
          leading: const Icon(Icons.branding_watermark_outlined),
          title: const Text('Watermark and page numbers'),
          onTap: () => Navigator.pop(sheet, (BuildContext c, ScanDocument d) => editStamps(c, d)),
        ),
        ListTile(
          leading: const Icon(Icons.translate),
          title: const Text('Translate'),
          subtitle: const Text('Read the text in another language'),
          trailing:
              context.read<MembershipStore>().hasFullAccess || doc.translateUnlocked ? null : const PremiumLock(),
          onTap: () => Navigator.pop(sheet, (BuildContext c, ScanDocument d) => translateDocument(c, d)),
        ),
        ListTile(
          leading: const Icon(Icons.image_outlined),
          title: const Text('Download as pictures'),
          subtitle: const Text('Saved to your photo gallery'),
          onTap: () => Navigator.pop(sheet, (BuildContext c, ScanDocument d) => downloadImages(c, d)),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: const Text('Share as pictures'),
          onTap: () => Navigator.pop(sheet, sharePictures),
        ),
        ListTile(
          leading: const Icon(Icons.text_snippet_outlined),
          title: const Text('Copy text'),
          onTap: () => Navigator.pop(sheet, showDocumentText),
        ),
        const Divider(),
        locked
            ? ListTile(
                leading: const Icon(Icons.lock_open),
                title: const Text('Remove the password'),
                onTap: () => Navigator.pop(sheet, removeDocumentLock),
              )
            : ListTile(
                leading: const Icon(Icons.lock_outline),
                title: const Text('Lock with a password'),
                subtitle: const Text('For confidential documents'),
                onTap: () => Navigator.pop(sheet, lockDocument),
              ),
      ],
      ListTile(
        leading: const Icon(Icons.edit_outlined),
        title: const Text('Rename'),
        onTap: () => Navigator.pop(sheet, renameDocument),
      ),
      ListTile(
        leading: const Icon(Icons.drive_file_move_outlined),
        title: const Text('Move or copy to a folder'),
        subtitle: doc.folder == null ? null : Text('Now in “${doc.folder}”'),
        onTap: () => Navigator.pop(sheet, move),
      ),
      ListTile(
        leading: Icon(Icons.delete_outline, color: error),
        title: Text('Delete', style: TextStyle(color: error)),
        onTap: () => Navigator.pop(sheet, delete),
      ),
    ],
  );
  if (action == null || !context.mounted) return;
  if (action == renameDocument || action == move || action == delete) return action(context, doc);
  await withDocument(context, doc, (doc) => action(context, doc));
}
