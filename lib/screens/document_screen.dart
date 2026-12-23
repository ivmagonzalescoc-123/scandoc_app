import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/exporter.dart';
import '../services/layout.dart';
import '../services/scanner.dart';
import '../services/storage.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import '../widgets/paper_preview.dart';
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

  bool _editing = false;
  final Set<String> _selected = {};
  String? _focusedId;
  bool _adding = false;

  DocumentsStore get _store => context.read<DocumentsStore>();

  void _toggleEdit() {
    if (_editing) {
      setState(() {
        _editing = false;
        _selected.clear();
      });
    } else {
      requirePremium(context, 'Editing pages', () => setState(() => _editing = true));
    }
  }

  Future<void> _rename(ScanDocument doc) async {
    final name = await promptText(context, title: 'Rename document', initial: doc.name);
    if (name != null) await _store.rename(doc.id, name);
  }

  Future<void> _export(ScanDocument doc, {required bool share}) async {
    final storage = _store.storage;
    final watermark = !context.read<MembershipStore>().hasFullAccess;
    try {
      final bytes = await withProgress(
        context,
        'Building PDF…',
        () => createPdf(doc, storage, watermark: watermark),
      );
      if (share) {
        await sharePdf(doc, bytes);
      } else {
        final saved = await savePdf(doc, bytes);
        if (saved && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved ${safeFileName(doc.name)}')));
        }
      }
    } catch (e) {
      if (mounted) showMessage(context, 'Could not export PDF', '$e');
    }
  }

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

  Future<void> _choosePaper(ScanDocument doc) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.9,
          builder: (_, scroll) => Consumer<DocumentsStore>(
            builder: (_, store, _) {
              final now = store.byId(doc.id) ?? doc;
              return ListView(
                controller: scroll,
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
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
        ),
      );

  Future<void> _filterPages(ScanDocument doc, Set<String> ids) async {
    final filter = await showModalBottomSheet<PageFilter>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final f in PageFilter.values)
              ListTile(title: Text(filterLabels[f]!), onTap: () => Navigator.pop(sheet, f)),
          ],
        ),
      ),
    );
    if (filter == null || !mounted) return;
    try {
      await withProgress(
        context,
        'Applying ${filterLabels[filter]} to ${ids.length} ${ids.length == 1 ? 'page' : 'pages'}…',
        () => _store.editPages(doc.id, ids, (p) => p.edits.withFilter(filter)),
      );
    } catch (e) {
      if (mounted) showMessage(context, 'Could not apply the filter', '$e');
    }
  }

  Future<void> _shareImages(ScanDocument doc) async {
    try {
      await withProgress(context, 'Preparing pictures…', () => shareImages(doc, _store.storage));
    } catch (e) {
      if (mounted) showMessage(context, 'Could not share pictures', '$e');
    }
  }

  Future<void> _showText(ScanDocument doc) async {
    try {
      final text = await withProgress(context, 'Reading text…', () => documentText(doc, _store.storage));
      if (!mounted) return;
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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Text copied')));
    } catch (e) {
      if (mounted) showMessage(context, 'Could not read the text', '$e');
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
      final pages = await pickAndRenderPdf();
      if (pages == null || !mounted) return;
      await withProgress(context, 'Adding ${pages.length} pages…', () => _store.appendRenderedPages(doc.id, pages));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${pages.length} ${pages.length == 1 ? 'page' : 'pages'} added')),
        );
      }
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Could not import PDF',
            'That file could not be read as a PDF. It may be damaged or password protected.');
      }
    }
  }

  Future<void> _deleteDocument(ScanDocument doc) async {
    final ok = await confirm(
      context,
      title: 'Delete document?',
      body: '"${doc.name}" will be removed from this device.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    Navigator.of(context).pop();
    await _store.deleteDocument(doc.id);
  }

  @override
  Widget build(BuildContext context) {
    final doc = context.watch<DocumentsStore>().byId(widget.docId);
    final fullAccess = context.watch<MembershipStore>().hasFullAccess;
    final theme = Theme.of(context);

    if (doc == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('This document no longer exists.')));
    }

    // Derived from current pages, so ids of deleted or cut pages drop out on their own.
    final selectedIds = {for (final p in doc.pages) if (_selected.contains(p.id)) p.id};
    final hasSelection = selectedIds.isNotEmpty;
    final focused = doc.pages.where((p) => p.id == _focusedId).firstOrNull ?? doc.pages.firstOrNull;
    final screen = MediaQuery.sizeOf(context);
    final thumbWidth = (screen.width - 32 - _gap * (_columns - 1)) / _columns;

    return Scaffold(
      appBar: AppBar(
        title: Text(doc.name, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton.icon(
            onPressed: _toggleEdit,
            icon: !fullAccess && !_editing ? const Icon(Icons.lock, size: 16, color: premiumColor) : const SizedBox(),
            label: Text(_editing ? 'Done' : 'Edit'),
          ),
          if (!_editing && doc.pages.isNotEmpty)
            PopupMenuButton<Future<void> Function(ScanDocument)>(
              tooltip: 'More',
              onSelected: (action) => action(doc),
              itemBuilder: (_) => [
                PopupMenuItem(value: _shareImages, child: const Text('Share as pictures')),
                PopupMenuItem(value: _showText, child: const Text('Copy text')),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          InkWell(
            onTap: () => _rename(doc),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    doc.name,
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.edit, size: 18, color: theme.colorScheme.onSurfaceVariant),
              ],
            ),
          ),
          Text(
            '${doc.pages.length} ${doc.pages.length == 1 ? 'page' : 'pages'}',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),

          // Focused page on its paper, exactly as it will be exported.
          if (focused != null && !_editing) ...[
            Container(
              padding: const EdgeInsets.symmetric(vertical: 24),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(18),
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
                showWatermark: !fullAccess,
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
                    onPressed: _adding ? null : () => _appendScan(doc),
                    icon: _adding
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.add),
                    label: const Text('Scan pages'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _importPdf(doc),
                    icon: const Icon(Icons.picture_as_pdf),
                    label: const Text('Import PDF'),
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
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
          ),
          child: _editing
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _Tool(Icons.auto_fix_high, 'Filter', hasSelection ? () => _filterPages(doc, selectedIds) : null),
                    _Tool(Icons.rotate_right, 'Rotate',
                        hasSelection ? () => _store.rotatePages(doc.id, selectedIds) : null),
                    _Tool(Icons.chevron_left, 'Earlier',
                        hasSelection ? () => _store.movePages(doc.id, selectedIds, -1) : null),
                    _Tool(Icons.chevron_right, 'Later',
                        hasSelection ? () => _store.movePages(doc.id, selectedIds, 1) : null),
                    _Tool(Icons.content_cut, 'Cut', hasSelection ? () => _cutPages(doc, selectedIds) : null),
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
                            onPressed: doc.pages.isEmpty ? null : () => _export(doc, share: false),
                            icon: const Icon(Icons.download),
                            label: const Text('Save PDF'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: doc.pages.isEmpty ? null : () => _export(doc, share: true),
                            icon: const Icon(Icons.share),
                            label: const Text('Share'),
                          ),
                        ),
                      ],
                    ),
                    if (!fullAccess)
                      TextButton(
                        onPressed: () => openUpgradeOrLogin(context),
                        child: Text.rich(
                          TextSpan(
                            text: 'Free plan PDFs have a small watermark at the bottom. ',
                            style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                            children: const [
                              TextSpan(
                                text: 'Remove it',
                                style: TextStyle(color: premiumColor, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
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
  const _Tool(this.icon, this.label, this.onPressed, {this.danger = false});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = onPressed == null
        ? scheme.onSurface.withValues(alpha: 0.35)
        : danger
            ? scheme.error
            : scheme.onSurface;
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 11, color: color)),
          ],
        ),
      ),
    );
  }
}
