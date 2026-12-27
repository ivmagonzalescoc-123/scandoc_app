import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../models.dart';
import '../services/code_scanner.dart';
import '../services/id_photo.dart';
import '../services/scanner.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/document_actions.dart';
import '../widgets/document_lock_dialogs.dart';
import '../widgets/document_selection.dart';
import '../widgets/folders.dart';
import '../widgets/glass.dart';
import '../widgets/home_clip.dart';
import '../widgets/news.dart';
import '../widgets/paper_preview.dart';
import '../widgets/wordmark.dart';
import 'document_screen.dart';
import 'id_photo_screen.dart';
import 'page_editor_screen.dart';
import 'trash_screen.dart';

/// Runs the scanner and reports problems. Returns image paths, or [] if cancelled.
Future<List<String>> runScanner(BuildContext context, ScanMode mode, {bool enhance = true}) async {
  final limited = context.read<MembershipStore>().limitsPages;
  try {
    return await scanDocuments(mode, enhance: enhance, limited: limited);
  } on CameraDeniedException {
    if (context.mounted) {
      showMessage(
        context,
        'Camera access needed',
        'ScanDoc uses the camera to scan your documents. Turn on camera access for ScanDoc in your phone’s Settings, then try again.',
      );
    }
  } catch (e) {
    if (context.mounted) showMessage(context, 'Scan failed', '$e');
  }
  return [];
}

/// Scans that are set up for one kind of thing.
enum CaptureMode {
  idCard('ID card', Icons.badge_outlined),
  receipt('Receipt', Icons.receipt_long_outlined),
  code('QR code', Icons.qr_code_scanner),
  book('Book', Icons.auto_stories_outlined, isFree: false),
  whiteboard('Whiteboard', Icons.co_present_outlined, isFree: false),
  idPhoto('ID photo', Icons.portrait, isFree: false);

  const CaptureMode(this.label, this.icon, {this.isFree = true});

  final String label;
  final IconData icon;
  final bool isFree;
}

class DocumentsTab extends StatefulWidget {
  const DocumentsTab({super.key, required this.selection});

  final DocumentSelection selection;

  @override
  State<DocumentsTab> createState() => _DocumentsTabState();
}

class _DocumentsTabState extends State<DocumentsTab> {
  bool _busy = false;

  /// The folder that was chosen last. It can be gone by now.
  String? _chosen;

  /// The folder that is open, or null for all documents.
  String? _folderIn(DocumentsStore store) => store.folders.contains(_chosen) ? _chosen : null;

  Future<void> _scan(ScanMode mode) => _capture(
        () => runScanner(context, mode),
        (store, images, progress) => store.createFromScan(images, onProgress: progress),
      );

  void _start(CaptureMode mode) {
    void run() => switch (mode) {
          CaptureMode.code => _scanCode(),
          CaptureMode.idCard => _scanCard(),
          CaptureMode.idPhoto => _makeIdPhoto(),
          CaptureMode.book => _capture(
              () => runScanner(context, ScanMode.batch),
              (store, images, progress) => store.createFromBook(images, onProgress: progress),
            ),
          CaptureMode.receipt => _capture(
              () => runScanner(context, ScanMode.batch),
              (store, images, progress) => store.createFromScan(
                images,
                kind: 'Receipt',
                filter: PageFilter.blackWhite,
                onProgress: progress,
              ),
            ),
          CaptureMode.whiteboard => _capture(
              () => runScanner(context, ScanMode.batch),
              (store, images, progress) => store.createFromScan(
                images,
                kind: 'Whiteboard',
                filter: PageFilter.vivid,
                onProgress: progress,
              ),
            ),
        };
    final name = mode == CaptureMode.idPhoto ? 'The ID photo maker' : '${mode.label} scanning';
    mode.isFree ? run() : requirePremium(context, name, run);
  }

  /// ID photos to print, from one photo of a person.
  Future<void> _makeIdPhoto() async {
    final camera = await showGlassSheet<bool>(
      context,
      title: 'Make ID photos',
      builder: (sheet) => [
        for (final (camera, icon, title, note) in const [
          (true, Icons.photo_camera_outlined, 'Take a photo', 'Ask someone to take it, from the chest up'),
          (false, Icons.photo_library_outlined, 'Choose a photo', 'From this phone'),
        ])
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(note),
            onTap: () => Navigator.pop(sheet, camera),
          ),
      ],
    );
    if (camera == null || !mounted) return;
    try {
      final picked = camera ? await takePhoto() : await pickPhoto();
      if (picked == null) return;
      final photo = await openPhoto(picked);
      if (!mounted) return photo.dispose();
      final id = await Navigator.of(context).push(
        MaterialPageRoute<String>(builder: (_) => IdPhotoScreen(photo: photo)),
      );
      if (id == null || !mounted) return;
      final doc = context.read<DocumentsStore>().byId(id);
      if (doc != null) _openNew(doc);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not open the photo', '$e');
    }
  }

  /// One side of a card, or the front and then the back. Always makes one page.
  Future<void> _scanCard() async {
    final both = await showGlassSheet<bool>(
      context,
      title: 'Scan an ID card',
      builder: (sheet) => [
        for (final (title, note, both) in const [
          ('One side', 'One scan, on one page', false),
          ('Front and back', 'Two scans, together on one page', true),
        ])
          ListTile(
            leading: _CardPage(both: both),
            title: Text(title),
            subtitle: Text(note),
            onTap: () => Navigator.pop(sheet, both),
          ),
      ],
    );
    if (both == null || !mounted) return;
    await _capture(() => _cardSides(both), (store, sides, _) => store.createFromCard(sides));
  }

  Future<List<String>> _cardSides(bool both) async {
    // A card should look like the real one.
    final front = await runScanner(context, ScanMode.single, enhance: false);
    var title = 'Front scanned';
    while (both && front.isNotEmpty) {
      if (!mounted) break;
      final scan = await confirm(
        context,
        title: title,
        body: 'Turn the card over, then scan the back. Both sides go on one page.',
        action: 'Scan the back',
        cancel: 'Use front only',
        dismissible: false,
      );
      if (!scan || !mounted) break;
      final back = await runScanner(context, ScanMode.single, enhance: false);
      if (back.isNotEmpty) return [...front, ...back];
      title = 'The back isn’t scanned yet';
    }
    return front;
  }

  Future<void> _scanCode() async {
    final String? code;
    try {
      code = await scanCode();
    } on PlatformException catch (e) {
      if (mounted) {
        showMessage(
          context,
          'The code scanner could not start',
          'Google Play services may still be downloading it. Check your internet connection and try again in a '
              'minute.${e.message == null ? '' : '\n\n${e.message}'}',
        );
      }
      return;
    }
    if (code == null || !mounted) return;
    if (code.isEmpty) return showMessage(context, 'Could not read this code', 'It holds data that is not text.');
    final text = code;
    final link = webLink(text);
    await showGlassSheet<void>(
      context,
      title: link == null ? 'Code scanned' : 'Link scanned',
      builder: (sheet) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(child: Padding(padding: const EdgeInsets.all(16), child: SelectableText(text))),
              const SizedBox(height: 12),
              if (link != null) ...[
                Text(
                  'Goes to ${link.host}. Only open it if you trust where the code came from.',
                  style: TextStyle(color: Theme.of(sheet).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(sheet);
                    launchUrl(link, mode: LaunchMode.externalApplication);
                  },
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open link'),
                ),
                const SizedBox(height: 8),
              ],
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(sheet);
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copy'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _capture(
    Future<List<String>> Function() scan,
    Future<ScanDocument> Function(DocumentsStore store, List<String> images, void Function(int done) progress) save,
  ) async {
    setState(() => _busy = true);
    try {
      final images = await scan();
      if (images.isEmpty || !mounted) return;
      final store = context.read<DocumentsStore>();
      // A few pages are saved before anyone could read the progress.
      final doc = images.length < 5
          ? await save(store, images, (_) {})
          : await withPages(context, 'Saving', images.length, (progress) => save(store, images, progress));
      await cleanScannerCache();
      if (mounted) _openNew(doc, edit: true);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not save scan', '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importPhotos() async {
    try {
      final photos = await pickPhotos();
      if (photos.isEmpty || !mounted) return;
      final store = context.read<DocumentsStore>();
      final doc = await withProgress(context, 'Finding the paper in ${photos.length == 1 ? 'your photo' : 'your photos'}…',
          () async {
        final doc = await store.createFromScan(photos);
        await store.autoCrop(doc.id, [for (final p in doc.pages) p.id]);
        return doc;
      });
      if (mounted) _openNew(doc, edit: true);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not import photos', '$e');
    }
  }

  Future<void> _importPdf() async {
    try {
      final picked = await pickPdfs();
      if (picked.isEmpty || !mounted) return;
      final store = context.read<DocumentsStore>();
      final doc = await withProgress(
        context,
        'Importing the PDF…',
        () => store.createFromPdf(renderPdf(picked.single.bytes)),
      );
      if (mounted) _openNew(doc);
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Could not import PDF',
            'That file could not be read as a PDF. It may be damaged or password protected.');
      }
    }
  }

  /// Opens a document that was just made. It goes in the folder that is open.
  Future<void> _openNew(ScanDocument doc, {bool edit = false}) async {
    final store = context.read<DocumentsStore>();
    if (_folderIn(store) case final folder?) await store.moveToFolder({doc.id}, folder);
    if (mounted) await _open(doc, edit: edit);
  }

  void _openTrash() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TrashScreen()));

  Future<void> _changeFolder(String folder) => changeFolder(context, folder, (now) {
        if (mounted) setState(() => _chosen = now);
      });

  /// Opens a document, with the page editor on top for pages just added.
  Future<void> _open(ScanDocument doc, {bool edit = false}) => withDocument(context, doc, (doc) async {
        final left = openPage<void>(context, DocumentScreen(docId: doc.id));
        if (edit) openPage<void>(context, PageEditorScreen(docId: doc.id));
        await left;
      });

  @override
  Widget build(BuildContext context) {
    final store = context.watch<DocumentsStore>();
    final folder = _folderIn(store);
    final docs = [for (final doc in store.documents) if (folder == null || doc.folder == folder) doc];
    final trash = store.trash;
    final membership = context.watch<MembershipStore>();

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            sliver: SliverList.list(
              children: [
                Row(
                  children: [
                    const Expanded(child: Wordmark()),
                    if (membership.isPremium && !freeForAll)
                      const PremiumBadge()
                    else if (!membership.hasFullAccess)
                      TextButton(
                        onPressed: () => openUpgradeOrLogin(context),
                        style: TextButton.styleFrom(foregroundColor: premiumText(context)),
                        child: const Text('Upgrade', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    if (membership.user != null) const InboxBell(),
                  ],
                ),
                const SizedBox(height: 16),
                const PromoBanners(),
                _ScanBed(
                  onSingle: _busy ? null : () => _scan(ScanMode.single),
                  onBatch: _busy ? null : () => _scan(ScanMode.batch),
                ),
                const SizedBox(height: 12),
                Row(
                  spacing: 12,
                  children: [
                    for (final (icon, label, import) in [
                      (Icons.photo_library_outlined, 'Import photos', _importPhotos),
                      (Icons.picture_as_pdf_outlined, 'Import PDF', _importPdf),
                    ])
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : import,
                          // Little room beside it, so it stays on one line on a small phone.
                          style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6))),
                          icon: Icon(icon),
                          label: Text(label),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, box) {
                    final modes = [
                      for (final mode in CaptureMode.values)
                        if (mode != CaptureMode.code || canScanCodes) mode,
                    ];
                    // Two rows on a phone, so the names stay readable.
                    final columns = box.maxWidth / modes.length < 72 ? (modes.length / 2).ceil() : modes.length;
                    return Wrap(
                      runSpacing: 8,
                      children: [
                        for (final mode in modes)
                          SizedBox(
                            width: box.maxWidth / columns,
                            child: _ModeButton(
                              mode,
                              locked: !mode.isFree && !membership.hasFullAccess,
                              onTap: _busy ? null : () => _start(mode),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Row(
                      children: [
                        SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        SizedBox(width: 12),
                        Expanded(child: Text('Working on your scan…')),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (store.folders.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.only(top: 16),
              sliver: SliverToBoxAdapter(
                child: ValueListenableBuilder(
                  valueListenable: widget.selection,
                  // Not while selecting: some of the selected ones would be out of sight.
                  builder: (_, selected, row) => IgnorePointer(
                    ignoring: selected != null,
                    child: Opacity(opacity: selected == null ? 1 : 0.4, child: row),
                  ),
                  child: FolderRow(folder: folder, onChanged: (name) => setState(() => _chosen = name)),
                ),
              ),
            ),
          if (docs.isEmpty)
            SliverFillRemaining(hasScrollBody: false, child: _EmptyState(onTrash: trash.isEmpty ? null : _openTrash))
          else ...[
            ValueListenableBuilder(
              valueListenable: widget.selection,
              builder: (_, selected, _) => _listTitle(docs, folder, selecting: selected != null, trash: trash.length),
            ),
            ValueListenableBuilder(
              valueListenable: widget.selection,
              builder: (_, selected, _) => SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
                sliver: SliverList.separated(
                  itemCount: docs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _document(docs[i], selected?.contains(docs[i].id), showFolder: folder == null),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The title of the list. While selecting, a bar that stays on the screen is
  /// in its place, and just as high, so that nothing moves away from the finger.
  Widget _listTitle(List<ScanDocument> docs, String? folder, {required bool selecting, required int trash}) {
    if (selecting) {
      return PinnedHeaderSliver(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: SelectionBar(selection: widget.selection, docs: docs),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      sliver: SliverToBoxAdapter(
        child: Row(
          children: [
            Expanded(
              child: Text(
                folder ?? 'Recent documents',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (trash > 0)
              IconButton(
                onPressed: _openTrash,
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Trash, ${countDocuments(trash)}',
              ),
            TextButton(onPressed: () => widget.selection.value = {}, child: const Text('Select')),
            if (folder != null)
              IconButton(
                onPressed: () => _changeFolder(folder),
                icon: const Icon(Icons.more_vert),
                tooltip: 'Rename or remove the folder',
              ),
          ],
        ),
      ),
    );
  }

  /// One document in the list. [on] is null while nobody is selecting.
  Widget _document(ScanDocument doc, bool? on, {required bool showFolder}) {
    final scheme = Theme.of(context).colorScheme;
    void toggle() => widget.selection.toggle(doc.id);
    return Card(
      color: on ?? false ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.16), GlassStyle.of(context).fill) : null,
      shape: on ?? false
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: scheme.primary, width: 1.5),
            )
          : null,
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
        selected: on ?? false,
        selectedColor: scheme.onSurface,
        leading: DocumentPicture(doc),
        title: Text(
          doc.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          [
            if (showFolder) ?doc.folder,
            '${countPages(doc.pageCount)}, ${MaterialLocalizations.of(context).formatShortDate(doc.updatedAt)}',
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        trailing: on == null
            ? IconButton(
                onPressed: () => showDocumentMenu(context, doc),
                icon: const Icon(Icons.more_vert),
                tooltip: 'Download, share and more',
              )
            : Padding(
                padding: const EdgeInsets.all(12),
                child: Icon(
                  on ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: on ? scheme.primary : scheme.outline,
                ),
              ),
        onTap: on == null ? () => _open(doc) : toggle,
        onLongPress: toggle,
      ),
    );
  }
}

/// The scanner's glass bed: a clip of someone who scans, and the two buttons to
/// do the same.
class _ScanBed extends StatelessWidget {
  const _ScanBed({required this.onSingle, required this.onBatch});

  final VoidCallback? onSingle, onBatch;

  static const _title = 'Put a page in view', _text = 'ScanDoc finds the edges and straightens it.';

  @override
  Widget build(BuildContext context) {
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: Colors.white)),
        const SizedBox(height: 6),
        const Text(_text, style: TextStyle(color: Color(0xE6FFFFFF), height: 1.35)),
      ],
    );
    final buttons = Row(
      children: [
        Expanded(
          child: _BedButton(Icons.document_scanner, 'Single scan', onSingle, filled: true),
        ),
        const SizedBox(width: 10),
        Expanded(child: _BedButton(Icons.library_add_outlined, 'Batch scan', onBatch)),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: Brand.bed,
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [BoxShadow(color: Color(0x4D0A6C96), blurRadius: 28, offset: Offset(0, 12))],
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= 560) {
            return Row(
              children: [
                SizedBox(width: math.min(box.maxWidth * 0.52, 440), child: const HomeClip(heading: false)),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 24, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [heading, const SizedBox(height: 18), buttons],
                    ),
                  ),
                ),
              ],
            );
          }
          // There is no room for large text beside the picture.
          final large = MediaQuery.textScalerOf(context).scale(10) > 13;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(label: large ? null : '$_title. $_text', child: HomeClip(heading: !large)),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (large) ...[heading, const SizedBox(height: 18)],
                    buttons,
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _BedButton extends StatelessWidget {
  const _BedButton(this.icon, this.label, this.onTap, {this.filled = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final color = filled ? Brand.navy : Colors.white;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: filled ? Colors.white : const Color(0x2EFFFFFF),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: filled ? Colors.white : const Color(0x66FFFFFF)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 54,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 21, color: color),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: color, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small page with one or both sides of a card on it.
class _CardPage extends StatelessWidget {
  const _CardPage({required this.both});

  final bool both;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Container(
      width: 36,
      height: 48,
      padding: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Column(
        children: [
          for (var i = 0; i < (both ? 2 : 1); i++)
            Container(
              width: 20,
              height: 12,
              margin: const EdgeInsets.only(bottom: 4),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
            ),
        ],
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton(this.mode, {required this.locked, required this.onTap});

  final CaptureMode mode;
  final bool locked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: GlassStyle.of(context).fill,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: GlassStyle.of(context).edge),
                    ),
                    child: Icon(mode.icon, color: scheme.primary),
                  ),
                  if (locked) const Positioned(top: -4, right: -4, child: PremiumLock()),
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(mode.label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({this.onTrash});

  /// Null while the trash is empty too.
  final VoidCallback? onTrash;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: EdgeInsets.fromLTRB(32, 0, 32, 24 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.description_outlined, size: 48, color: muted),
          const SizedBox(height: 12),
          Text('No documents yet', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            'Your scans are kept here, on this phone only. Start with a single page, or batch scan a whole stack.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
          if (onTrash != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onTrash,
              icon: const Icon(Icons.delete_outline, size: 20),
              label: const Text('Open the trash'),
            ),
          ],
        ],
      ),
    );
  }
}
