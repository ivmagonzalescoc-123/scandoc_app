import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/exporter.dart';
import '../services/layout.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/document_actions.dart';
import '../widgets/document_lock_dialogs.dart';
import '../widgets/glass.dart';
import '../widgets/office_icon.dart';
import '../widgets/page_actions.dart';
import '../widgets/paper_preview.dart';
import 'page_editor_screen.dart';

class DocumentScreen extends StatefulWidget {
  const DocumentScreen({super.key, required this.docId});

  final String docId;

  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  static const _gap = 12.0;
  static const _barHeight = 190.0;

  final _preview = PageController();

  /// The page in the preview. Swiping only redraws what depends on it.
  final _shown = ValueNotifier(0);

  @override
  void dispose() {
    _preview.dispose();
    _shown.dispose();
    super.dispose();
  }

  void _openPage(ScanPage page, {bool select = false}) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PageEditorScreen(docId: widget.docId, pageId: page.id, select: select),
        ),
      );

  void _edit(ScanDocument doc) => _openPage(doc.pages[_shownPage(doc)]);

  /// The page in the preview, counted from 0.
  int _shownPage(ScanDocument doc) => math.min(_shown.value, doc.pages.length - 1);

  /// Signs a page or puts an image on it, and then shows that page.
  Future<void> _add(ScanDocument doc, Future<String?> Function(BuildContext, ScanDocument) action) async {
    final page = await action(context, doc);
    if (page == null || !mounted) return;
    final at = doc.pages.indexWhere((p) => p.id == page);
    if (at >= 0 && _preview.hasClients) _preview.jumpToPage(at);
  }

  String _paperSummary(ScanDocument doc) {
    final (name, size) = pageSizeLabels[doc.pageSize]!;
    if (doc.pageSize == PageSizeKey.auto) return name;
    final turned = switch (doc.orientation) {
      PaperOrientation.auto => '',
      PaperOrientation.portrait => ' · Portrait',
      PaperOrientation.landscape => ' · Landscape',
    };
    return '$name · $size$turned';
  }

  String _stampSummary(Stamps stamps) => switch ((stamps.watermark, stamps.numbers)) {
        (null, null) => 'None',
        (final mark?, null) => '“${mark.text}”',
        (null, _) => 'Page numbers',
        (final mark?, _) => '“${mark.text}”, page numbers',
      };

  Future<void> _choosePaper(ScanDocument doc) => showGlassSheet<void>(
        context,
        title: 'Paper size',
        builder: (_) => [
          Consumer<DocumentsStore>(
            builder: (_, store, _) {
              final now = store.byId(doc.id) ?? doc;
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: SegmentedButton<PaperOrientation>(
                      segments: const [
                        ButtonSegment(value: PaperOrientation.auto, label: Text('Auto')),
                        ButtonSegment(value: PaperOrientation.portrait, label: Text('Portrait')),
                        ButtonSegment(value: PaperOrientation.landscape, label: Text('Landscape')),
                      ],
                      selected: {now.orientation},
                      onSelectionChanged: now.pageSize == PageSizeKey.auto
                          ? null
                          : (v) => store.setLayout(doc.id, orientation: v.single),
                    ),
                  ),
                  for (final key in PageSizeKey.values)
                    ListTile(
                      title: Text(pageSizeLabels[key]!.$1),
                      subtitle: Text(pageSizeLabels[key]!.$2),
                      selected: now.pageSize == key,
                      trailing: now.pageSize == key ? const Icon(Icons.check) : null,
                      onTap: () => store.setLayout(doc.id, pageSize: key),
                    ),
                ],
              );
            },
          ),
        ],
      );

  Future<void> _deleteDocument(ScanDocument doc) async {
    final navigator = Navigator.of(context);
    if (await deleteDocuments(context, [doc])) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final doc = context.watch<DocumentsStore>().byId(widget.docId);
    final membership = context.watch<MembershipStore>();
    final fullAccess = membership.hasFullAccess;
    final theme = Theme.of(context);

    if (doc == null) {
      return AppScaffold(appBar: AppBar(), body: const Center(child: Text('This document no longer exists.')));
    }

    final watermark = hasWatermark(membership, doc);
    final pages = doc.pages;
    final muted = theme.colorScheme.onSurfaceVariant;
    final screen = MediaQuery.sizeOf(context);
    final previewHeight = (screen.height * 0.45).clamp(200.0, 440.0);
    final columns = math.max(3, (screen.width - 32) ~/ 140);
    final thumbWidth = (screen.width - 32 - _gap * (columns - 1)) / columns;

    return AppScaffold(
      appBar: AppBar(
        actions: [
          if (pages.isNotEmpty) ...[
            TextButton.icon(
              onPressed: () => _add(doc, signDocument),
              icon: const Icon(Icons.draw_outlined, size: 20),
              label: _locked('Sign', fullAccess || doc.markupUnlocked),
            ),
            TextButton.icon(
              onPressed: () => _edit(doc),
              icon: const Icon(Icons.tune, size: 20),
              label: const Text('Edit'),
            ),
            PopupMenuButton<Future<void> Function(BuildContext, ScanDocument)>(
              tooltip: 'More',
              onSelected: (action) => action(context, doc),
              itemBuilder: (_) => [
                doc.lock == null
                    ? const PopupMenuItem(value: lockDocument, child: Text('Lock with a password'))
                    : const PopupMenuItem(value: removeDocumentLock, child: Text('Remove the password')),
                if (doc.lock == null) const PopupMenuItem(value: exportLockedPdf, child: Text('PDF with a password')),
                PopupMenuItem(
                  value: (c, d) => translateDocument(c, d, page: _shownPage(d)),
                  child: _locked('Translate', fullAccess || doc.translateUnlocked),
                ),
                PopupMenuItem(value: (c, d) => printPages(c, [d]), child: const Text('Print')),
                const PopupMenuItem(value: sharePictures, child: Text('Share as pictures')),
                const PopupMenuItem(value: showDocumentText, child: Text('Copy text')),
              ],
            ),
          ],
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverList.list(
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => renameDocument(context, doc),
                  child: Row(
                    children: [
                      Flexible(child: Text(doc.name, style: theme.textTheme.headlineSmall)),
                      const SizedBox(width: 8),
                      Icon(Icons.edit, size: 18, color: muted),
                    ],
                  ),
                ),
                Row(
                  children: [
                    if (doc.lock != null) ...[Icon(Icons.lock, size: 16, color: muted), const SizedBox(width: 6)],
                    Expanded(
                      child: Text(
                        '${countPages(pages.length)}${doc.lock == null ? '' : ', locked again when you leave'}',
                        style: TextStyle(color: muted),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      // Low, so that the paper size below the page stays above the bar.
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () => addPages(context, doc),
                      icon: const Icon(Icons.add, size: 20),
                      label: const Text('Add pages'),
                    ),
                  ],
                ),

                // The pages on their paper, exactly as they will be exported.
                if (pages.isNotEmpty) ...[
                  Container(
                    height: previewHeight + 48,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      gradient: Brand.bed,
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: const [BoxShadow(color: Color(0x330A6C96), blurRadius: 24, offset: Offset(0, 10))],
                    ),
                    child: PageView.builder(
                      controller: _preview,
                      allowImplicitScrolling: true,
                      itemCount: pages.length,
                      onPageChanged: (i) => _shown.value = i,
                      itemBuilder: (_, i) => Center(
                        child: GestureDetector(
                          onTap: () => _openPage(pages[i]),
                          child: PaperPreview.of(
                            doc,
                            i,
                            width: screen.width - 32 - 48,
                            maxHeight: previewHeight,
                            showWatermark: watermark,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ValueListenableBuilder(
                    valueListenable: _shown,
                    builder: (_, shown, _) => Text(
                      pages.length == 1
                          ? 'Tap the page to edit it.'
                          : 'Page ${math.min(shown, pages.length - 1) + 1} of ${pages.length}. '
                              'Swipe for the others, tap to edit.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: muted),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                Card(
                  child: ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: const Text('Paper size'),
                    subtitle: Text(_paperSummary(doc)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _choosePaper(doc),
                  ),
                ),
                const SizedBox(height: 8),
                if (pages.isNotEmpty)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.branding_watermark_outlined),
                      title: const Text('Watermark and page numbers'),
                      subtitle: Text(_stampSummary(doc.stamps), maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => editStamps(context, doc, page: _shownPage(doc)),
                    ),
                  ),
                if (pages.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.add_photo_alternate_outlined),
                      title: _locked('Attach an image', fullAccess),
                      subtitle: const Text('An ID photo, a scanned ID card, or a picture'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _add(doc, attachImage),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                if (pages.isNotEmpty) const SectionTitle('Pages'),
                if (pages.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Hold a page to select several.',
                      style: TextStyle(fontSize: 13, color: muted),
                    ),
                  ),
              ],
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: _gap,
                mainAxisSpacing: _gap,
                mainAxisExtent: thumbWidth * 1.3 + 24,
              ),
              itemCount: pages.length,
              itemBuilder: (_, i) => _PageThumb(
                index: i,
                doc: doc,
                width: thumbWidth,
                onTap: () => _openPage(pages[i]),
                onLongPress: () => _openPage(pages[i], select: true),
              ),
            ),
          ),
          SliverPadding(
            // Room to scroll clear of the bar that floats over the page.
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 24 + _barHeight),
            sliver: SliverToBoxAdapter(
              child: OutlinedButton.icon(
                onPressed: () => _deleteDocument(doc),
                style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete document'),
              ),
            ),
          ),
        ],
      ),
      extendBody: true,
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Glass(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: pages.isEmpty ? null : () => exportPdf(context, doc, share: false),
                        icon: const Icon(Icons.download),
                        label: const Text('Save PDF'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: pages.isEmpty ? null : () => exportPdf(context, doc, share: true),
                        icon: const Icon(Icons.share),
                        label: const Text('Share'),
                      ),
                    ),
                  ],
                ),
                if (pages.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      for (final format in const [ExportFormat.word, ExportFormat.powerPoint])
                        _SaveAs(
                          OfficeIcon(format, size: 26),
                          format.label,
                          locked: !fullAccess,
                          onTap: () => exportToOffice(context, doc, format),
                        ),
                      _SaveAs(
                        Icon(Icons.photo_library_outlined, size: 26, color: theme.colorScheme.primary),
                        'Save pictures',
                        onTap: () => downloadImages(context, doc),
                      ),
                    ],
                  ),
                ],
                if (pages.isNotEmpty && watermark)
                  TextButton(
                    onPressed: () => offerCleanPdf(context, doc),
                    style: TextButton.styleFrom(
                      foregroundColor: premiumText(context),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Remove ScanDoc watermark', textAlign: TextAlign.center),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _locked(String label, bool fullAccess) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (!fullAccess) ...[const SizedBox(width: 6), const PremiumLock()],
        ],
      );
}

/// One of the other files a document can be saved as, with its name below it.
class _SaveAs extends StatelessWidget {
  const _SaveAs(this.icon, this.label, {this.locked = false, required this.onTap});

  final Widget icon;
  final String label;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [icon, if (locked) const Positioned(top: -5, right: -10, child: PremiumLock())],
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ),
      );
}

/// A page on its paper, small, with its number.
class _PageThumb extends StatelessWidget {
  const _PageThumb({
    required this.index,
    required this.doc,
    required this.width,
    required this.onTap,
    required this.onLongPress,
  });

  final int index;
  final ScanDocument doc;
  final double width;
  final VoidCallback onTap, onLongPress;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Page ${index + 1}',
        excludeSemantics: true,
        onTap: onTap,
        onLongPress: onLongPress,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onLongPress,
          child: Column(
            children: [
              SizedBox(
                height: width * 1.3,
                child: Center(
                  child: PaperPreview.of(
                    doc,
                    index,
                    width: width - 4,
                    maxHeight: width * 1.3 - 4,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${index + 1}',
                style: TextStyle(fontSize: 12, height: 1.3, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
}
