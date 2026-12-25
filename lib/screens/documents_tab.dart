import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../models.dart';
import '../services/code_scanner.dart';
import '../services/scanner.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/document_actions.dart';
import '../widgets/glass.dart';
import '../widgets/news.dart';
import '../widgets/paper_preview.dart';
import 'document_screen.dart';
import 'page_editor_screen.dart';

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
  whiteboard('Whiteboard', Icons.co_present_outlined, isFree: false);

  const CaptureMode(this.label, this.icon, {this.isFree = true});

  final String label;
  final IconData icon;
  final bool isFree;
}

class DocumentsTab extends StatefulWidget {
  const DocumentsTab({super.key});

  @override
  State<DocumentsTab> createState() => _DocumentsTabState();
}

class _DocumentsTabState extends State<DocumentsTab> {
  bool _busy = false;

  Future<void> _scan(ScanMode mode) => _capture(
        () => runScanner(context, mode),
        (store, images, progress) => store.createFromScan(images, onProgress: progress),
      );

  void _start(CaptureMode mode) {
    void run() => switch (mode) {
          CaptureMode.code => _scanCode(),
          CaptureMode.idCard => _scanCard(),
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
    mode.isFree ? run() : requirePremium(context, '${mode.label} scanning', run);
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
      if (mounted) _open(doc, edit: true);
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
      if (mounted) _open(doc, edit: true);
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
      if (mounted) _open(doc);
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Could not import PDF',
            'That file could not be read as a PDF. It may be damaged or password protected.');
      }
    }
  }

  /// Opens a document, with the page editor on top for pages just added.
  void _open(ScanDocument doc, {bool edit = false}) {
    final navigator = Navigator.of(context);
    navigator.push(MaterialPageRoute<void>(builder: (_) => DocumentScreen(docId: doc.id)));
    if (edit) navigator.push(MaterialPageRoute<void>(builder: (_) => PageEditorScreen(docId: doc.id)));
  }

  @override
  Widget build(BuildContext context) {
    final docs = context.watch<DocumentsStore>().documents;
    final membership = context.watch<MembershipStore>();
    final theme = Theme.of(context);

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverList.list(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'ScanDoc',
                        style: theme.textTheme.headlineMedium,
                      ),
                    ),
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
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _importPhotos,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Photos'),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _importPdf,
                        icon: const Icon(Icons.picture_as_pdf_outlined),
                        label: const Text('PDF'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    for (final mode in CaptureMode.values)
                      if (mode != CaptureMode.code || canScanCodes)
                        Expanded(
                          child: _ModeButton(
                            mode,
                            locked: !mode.isFree && !membership.hasFullAccess,
                            onTap: _busy ? null : () => _start(mode),
                          ),
                        ),
                  ],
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
                const SizedBox(height: 28),
                if (docs.isNotEmpty) const SectionTitle('Recent documents'),
              ],
            ),
          ),
          if (docs.isEmpty)
            const SliverFillRemaining(hasScrollBody: false, child: _EmptyState())
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverList.separated(
                itemCount: docs.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final doc = docs[i];
                  return Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
                      leading: SizedBox(
                        width: 46,
                        height: 60,
                        child: Center(
                          child: doc.pages.isEmpty
                              ? const Icon(Icons.description_outlined)
                              : PaperPreview(
                                  page: doc.pages.first,
                                  pageSize: doc.pageSize,
                                  orientation: doc.orientation,
                                  width: 44,
                                  maxHeight: 58,
                                ),
                        ),
                      ),
                      title: Text(
                        doc.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${countPages(doc.pages.length)}, '
                        '${MaterialLocalizations.of(context).formatShortDate(doc.updatedAt)}',
                      ),
                      trailing: IconButton(
                        onPressed: () => showDocumentMenu(context, doc),
                        icon: const Icon(Icons.more_vert),
                        tooltip: 'Download, share and more',
                      ),
                      onTap: () => _open(doc),
                      onLongPress: () => showDocumentMenu(context, doc),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// The scanner's glass bed, with a page under the scan line. The line crosses
/// the page once when the app opens.
class _ScanBed extends StatelessWidget {
  const _ScanBed({required this.onSingle, required this.onBatch});

  final VoidCallback? onSingle, onBatch;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: Brand.bed,
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [BoxShadow(color: Color(0x4D0A6C96), blurRadius: 28, offset: Offset(0, 12))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Put a page in view',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: Colors.white),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'ScanDoc finds the edges and straightens it.',
                      style: TextStyle(color: Color(0xE6FFFFFF), height: 1.35),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              ExcludeSemantics(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: still ? 0.58 : 0, end: 0.58),
                  duration: still ? Duration.zero : const Duration(milliseconds: 1400),
                  curve: Curves.easeInOutCubic,
                  builder: (_, at, _) => CustomPaint(size: const Size(92, 104), painter: _PagePainter(at)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _BedButton(Icons.document_scanner, 'Single scan', onSingle, filled: true),
              ),
              const SizedBox(width: 10),
              Expanded(child: _BedButton(Icons.library_add_outlined, 'Batch scan', onBatch)),
            ],
          ),
        ],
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

/// The page from the app icon, with the scan line [at] 0 (top) to 1 (bottom).
class _PagePainter extends CustomPainter {
  _PagePainter(this.at);

  final double at;

  @override
  void paint(Canvas canvas, Size size) {
    final page = Rect.fromLTWH(size.width * 0.12, 0, size.width * 0.76, size.height);
    const fold = 18.0;
    final outline = Path()
      ..moveTo(page.left + 7, page.top)
      ..lineTo(page.right - fold, page.top)
      ..lineTo(page.right, page.top + fold)
      ..lineTo(page.right, page.bottom - 7)
      ..quadraticBezierTo(page.right, page.bottom, page.right - 7, page.bottom)
      ..lineTo(page.left + 7, page.bottom)
      ..quadraticBezierTo(page.left, page.bottom, page.left, page.bottom - 7)
      ..lineTo(page.left, page.top + 7)
      ..quadraticBezierTo(page.left, page.top, page.left + 7, page.top);
    canvas
      ..drawPath(outline, Paint()..color = Colors.white)
      ..drawPath(
        Path()
          ..moveTo(page.right - fold, page.top)
          ..lineTo(page.right - fold, page.top + fold)
          ..lineTo(page.right, page.top + fold)
          ..close(),
        Paint()..color = const Color(0xFFC9DCE9),
      );

    final ink = Paint()
      ..color = const Color(0xFFB4C5D6)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (final (i, width) in const [0.45, 0.78, 0.78, 0.55, 0.78, 0.78, 0.4].indexed) {
      final y = page.top + 18 + i * 12.5;
      canvas.drawLine(Offset(page.left + 10, y), Offset(page.left + 10 + (page.width - 20) * width, y), ink);
    }

    // Below the line the page is still in the scanner's light.
    final y = size.height * at;
    canvas
      ..save()
      ..clipPath(outline)
      ..drawRect(
        Rect.fromLTRB(page.left, y, page.right, page.bottom),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Brand.beam.withValues(alpha: 0.55), Brand.beam.withValues(alpha: 0.08)],
          ).createShader(Rect.fromLTRB(page.left, y, page.right, math.max(y + 1, page.bottom))),
      )
      ..restore();
    final line = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(
        Offset(3, y),
        Offset(size.width - 3, y),
        line
          ..color = const Color(0xFF7CEBFF)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      )
      ..drawLine(
        Offset(3, y),
        Offset(size.width - 3, y),
        Paint()
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFFC9F7FF),
      );
  }

  @override
  bool shouldRepaint(_PagePainter old) => old.at != at;
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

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
        ],
      ),
    );
  }
}
