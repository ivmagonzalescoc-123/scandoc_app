import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/layout.dart';
import '../services/scanner.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/document_actions.dart';
import '../widgets/glass.dart';
import '../widgets/paper_preview.dart';
import 'add_pages_screen.dart';
import 'documents_tab.dart';
import 'page_editor_screen.dart';

class DocumentScreen extends StatefulWidget {
  const DocumentScreen({super.key, required this.docId});

  final String docId;

  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  static const _columns = 3;
  static const _gap = 12.0;
  static const _barHeight = 150.0;

  bool _editing = false;
  final Set<String> _selected = {};
  String? _focusedId;
  bool _adding = false;

  DocumentsStore get _store => context.read<DocumentsStore>();

  void _toggleEdit() => setState(() {
        _editing = !_editing;
        _selected.clear();
      });

  Future<void> _deletePages(ScanDocument doc, Set<String> ids) async {
    final all = ids.length == doc.pages.length;
    final ok = await confirm(
      context,
      title: 'Delete ${ids.length} ${ids.length == 1 ? 'page' : 'pages'}?',
      body: all ? 'This removes every page. The empty document stays so you can add pages.' : null,
      action: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    await _store.removePages(doc.id, ids);
    setState(() => _selected.removeAll(ids));
  }

  Future<void> _cutPages(ScanDocument doc, Set<String> ids) async {
    if (ids.length == doc.pages.length) {
      showMessage(context, 'Select fewer pages',
          'Cut moves pages into a new document, so at least one page has to stay here.');
      return;
    }
    final created = await _store.cutPages(doc.id, ids);
    setState(() => _selected.removeAll(ids));
    if (!mounted) return;
    final open = await confirm(
      context,
      title: 'Pages cut',
      body: '${ids.length} ${ids.length == 1 ? 'page was' : 'pages were'} moved to "${created.name}".',
      action: 'Open',
      cancel: 'Stay here',
    );
    if (open && mounted) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DocumentScreen(docId: created.id)));
    }
  }

  void _openPage(ScanPage page) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => PageEditorScreen(docId: widget.docId, pageId: page.id)),
      );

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

  Future<void> _filterPages(ScanDocument doc, Set<String> ids) async {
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
    if (filter == null || !mounted) return;
    if (!filter.isFree) {
      if (!fullAccess) return requirePremium(context, 'The ${filterLabels[filter]} filter', () {});
      context.read<MembershipStore>().notePremiumUse();
    }
    try {
      await withProgress(
        context,
        'Applying ${filterLabels[filter]} to ${countPages(ids.length)}…',
        () => _store.editPages(doc.id, ids, (p) => p.edits.withFilter(filter)),
      );
    } catch (e) {
      if (mounted) showMessage(context, 'Could not apply the filter', '$e');
    }
  }

  Future<void> _appendScan(ScanDocument doc) async {
    setState(() => _adding = true);
    try {
      final images = await runScanner(context, ScanMode.batch);
      if (images.isNotEmpty) {
        await _store.appendScans(doc.id, images);
        await cleanScannerCache();
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _importPdf(ScanDocument doc) async {
    try {
      final pdfs = await pickPdfs(several: true);
      if (pdfs.isEmpty || !mounted) return;
      final add = await Navigator.of(context).push(
        MaterialPageRoute<PagesToAdd>(builder: (_) => AddPagesScreen(doc: doc, pdfs: pdfs)),
      );
      if (add == null || !mounted) return;
      Stream<Uint8List> render() async* {
        for (final (pdf, pages) in add.parts) {
          yield* renderPdf(pdf.bytes, pages: pages);
        }
      }

      final added = await withProgress(
        context,
        'Adding the pages…',
        () => _store.insertRenderedPages(doc.id, render(), at: add.at),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${countPages(added)} added')));
      }
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Could not import PDF',
            'That file could not be read as a PDF. It may be damaged or password protected.');
      }
    }
  }

  Future<void> _deleteDocument(ScanDocument doc) async {
    final navigator = Navigator.of(context);
    if (await deleteDocument(context, doc)) navigator.pop();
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

    // Derived from current pages, so ids of deleted or cut pages drop out on their own.
    final selectedIds = {for (final p in doc.pages) if (_selected.contains(p.id)) p.id};
    final hasSelection = selectedIds.isNotEmpty;
    final focused = doc.pages.where((p) => p.id == _focusedId).firstOrNull ?? doc.pages.firstOrNull;
    void Function()? tool(String feature, VoidCallback action) =>
        hasSelection ? () => _premium(feature, action) : null;
    final screen = MediaQuery.sizeOf(context);
    final thumbWidth = (screen.width - 32 - _gap * (_columns - 1)) / _columns;

    return AppScaffold(
      appBar: AppBar(
        title: _editing ? const Text('Edit pages') : null,
        actions: [
          if (_editing)
            TextButton(onPressed: _toggleEdit, child: const Text('Done'))
          else ...[
            TextButton(onPressed: _toggleEdit, child: const Text('Edit')),
            if (doc.pages.isNotEmpty)
              PopupMenuButton<Future<void> Function(BuildContext, ScanDocument)>(
                tooltip: 'More',
                onSelected: (action) => action(context, doc),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: sharePictures, child: Text('Share as pictures')),
                  PopupMenuItem(value: showDocumentText, child: Text('Copy text')),
                ],
              ),
          ],
        ],
      ),
      body: ListView(
        // Room to scroll clear of the bar that floats over the page.
        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + _barHeight),
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => renameDocument(context, doc),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    doc.name,
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.edit, size: 18, color: theme.colorScheme.onSurfaceVariant),
              ],
            ),
          ),
          Text(
            countPages(doc.pages.length),
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),

          // Focused page on its paper, exactly as it will be exported.
          if (focused != null && !_editing) ...[
            Container(
              padding: const EdgeInsets.symmetric(vertical: 24),
              decoration: BoxDecoration(
                gradient: Brand.bed,
                borderRadius: BorderRadius.circular(28),
                boxShadow: const [BoxShadow(color: Color(0x330A6C96), blurRadius: 24, offset: Offset(0, 10))],
              ),
              alignment: Alignment.center,
              child: GestureDetector(
                onTap: () => _openPage(focused),
                onLongPress: () => _openPage(focused),
                child: PaperPreview(
                  page: focused,
                  pageSize: doc.pageSize,
                  orientation: doc.orientation,
                  width: screen.width - 32 - 48,
                  maxHeight: (screen.height * 0.45).clamp(200, 440),
                  showWatermark: watermark,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Tap the page to view it full screen, add filters, crop or rotate.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
          ],

          if (!_editing) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('Paper size'),
                subtitle: Text(_paperSummary(doc)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _choosePaper(doc),
              ),
            ),
            const SizedBox(height: 20),
          ],

          SectionTitle(
            _editing ? '${selectedIds.length} selected' : 'Pages',
            trailing: _editing && doc.pages.isNotEmpty
                ? TextButton(
                    onPressed: () => setState(() {
                      if (selectedIds.length == doc.pages.length) {
                        _selected.clear();
                      } else {
                        _selected.addAll(doc.pages.map((p) => p.id));
                      }
                    }),
                    child: Text(selectedIds.length == doc.pages.length ? 'Select none' : 'Select all'),
                  )
                : null,
          ),
          Wrap(
            spacing: _gap,
            runSpacing: _gap,
            children: [
              for (final (i, page) in doc.pages.indexed)
                _PageThumb(
                  page: page,
                  index: i,
                  doc: doc,
                  width: thumbWidth,
                  editing: _editing,
                  selected: selectedIds.contains(page.id),
                  focused: !_editing && focused?.id == page.id,
                  onLongPress: () => _openPage(page),
                  onTap: () => setState(() {
                    if (!_editing) {
                      _focusedId = page.id;
                    } else if (!_selected.remove(page.id)) {
                      _selected.add(page.id);
                    }
                  }),
                ),
            ],
          ),

          if (_editing) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _adding ? null : () => _premium('Adding pages', () => _appendScan(doc)),
                    icon: _adding
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.add),
                    label: _locked('Scan pages', fullAccess),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _premium('Joining PDFs into one', () => _importPdf(doc)),
                    icon: const Icon(Icons.picture_as_pdf),
                    label: _locked('Add PDFs', fullAccess),
                  ),
                ),
              ],
            ),
          ],

          if (!_editing) ...[
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: () => _deleteDocument(doc),
              style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete document'),
            ),
          ],
        ],
      ),
      extendBody: true,
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Glass(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: _editing
                ? Row(
                      children: [
                      _Tool(Icons.auto_fix_high, 'Filter', hasSelection ? () => _filterPages(doc, selectedIds) : null),
                      _Tool(Icons.rotate_right, 'Rotate',
                          hasSelection ? () => _store.rotatePages(doc.id, selectedIds) : null),
                      _Tool(Icons.chevron_left, 'Earlier',
                          tool('Moving pages', () => _store.movePages(doc.id, selectedIds, -1)),
                          locked: !fullAccess),
                      _Tool(Icons.chevron_right, 'Later',
                          tool('Moving pages', () => _store.movePages(doc.id, selectedIds, 1)),
                          locked: !fullAccess),
                      _Tool(Icons.content_cut, 'Cut', tool('Cutting pages', () => _cutPages(doc, selectedIds)),
                          locked: !fullAccess),
                      _Tool(Icons.delete_outline, 'Delete',
                          hasSelection ? () => _deletePages(doc, selectedIds) : null,
                          danger: true),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: doc.pages.isEmpty ? null : () => exportPdf(context, doc, share: false),
                              icon: const Icon(Icons.download),
                              label: const Text('Save PDF'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: doc.pages.isEmpty ? null : () => exportPdf(context, doc, share: true),
                              icon: const Icon(Icons.share),
                              label: const Text('Share'),
                            ),
                          ),
                        ],
                      ),
                      if (doc.pages.isNotEmpty)
                        Row(
                          children: [
                            Expanded(
                              child: TextButton(
                                onPressed: () => downloadImages(context, doc),
                                child: const Text('Download as pictures', textAlign: TextAlign.center),
                              ),
                            ),
                            if (watermark)
                              Expanded(
                                child: TextButton(
                                  onPressed: () => offerCleanPdf(context, doc),
                                  style: TextButton.styleFrom(foregroundColor: premiumText(context)),
                                  child: const Text('Remove watermark', textAlign: TextAlign.center),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  void _premium(String feature, VoidCallback action) => requirePremium(context, feature, action);

  Widget _locked(String label, bool fullAccess) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (!fullAccess) ...[const SizedBox(width: 6), const PremiumLock()],
        ],
      );
}

class _PageThumb extends StatelessWidget {
  const _PageThumb({
    required this.page,
    required this.index,
    required this.doc,
    required this.width,
    required this.editing,
    required this.selected,
    required this.focused,
    required this.onTap,
    required this.onLongPress,
  });

  final ScanPage page;
  final int index;
  final ScanDocument doc;
  final double width;
  final bool editing;
  final bool selected;
  final bool focused;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: width,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          border: Border.all(color: selected || focused ? scheme.primary : Colors.transparent, width: 2),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Stack(
          children: [
            Column(
              children: [
                SizedBox(
                  height: width * 1.3,
                  child: Center(
                    child: PaperPreview(
                      page: page,
                      pageSize: doc.pageSize,
                      orientation: doc.orientation,
                      width: width - 12,
                      maxHeight: width * 1.3 - 8,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text('${index + 1}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
            if (editing)
              Positioned(
                top: 4,
                right: 4,
                child: Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: selected ? scheme.primary : scheme.outline,
                  size: 26,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool(this.icon, this.label, this.onPressed, {this.danger = false, this.locked = false});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool danger;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = onPressed == null
        ? scheme.onSurface.withValues(alpha: 0.35)
        : danger
            ? scheme.error
            : scheme.onSurface;
    return Expanded(
      child: InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, color: color),
                if (locked) const Positioned(top: -5, right: -8, child: PremiumLock()),
              ],
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, style: TextStyle(fontSize: 12, color: color)),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
