import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../models.dart';
import '../services/scanner.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import '../widgets/paper_preview.dart';
import 'document_screen.dart';
import 'page_editor_screen.dart';

/// Runs the scanner and reports problems. Returns image paths, or [] if cancelled.
Future<List<String>> runScanner(BuildContext context, ScanMode mode) async {
  try {
    return await scanDocuments(mode);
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

class DocumentsTab extends StatefulWidget {
  const DocumentsTab({super.key});

  @override
  State<DocumentsTab> createState() => _DocumentsTabState();
}

class _DocumentsTabState extends State<DocumentsTab> {
  bool _busy = false;

  Future<void> _scan(ScanMode mode) async {
    setState(() => _busy = true);
    try {
      final images = await runScanner(context, mode);
      if (images.isEmpty || !mounted) return;
      final doc = await context.read<DocumentsStore>().createFromScan(images);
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
      final pages = await pickAndRenderPdf();
      if (pages == null || pages.isEmpty || !mounted) return;
      final store = context.read<DocumentsStore>();
      final doc = await withProgress(context, 'Adding ${pages.length} pages…', () async {
        final doc = await store.createFromScan(const []);
        await store.appendRenderedPages(doc.id, pages);
        return doc;
      });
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

  Future<void> _confirmDelete(ScanDocument doc) async {
    final ok = await confirm(
      context,
      title: 'Delete document?',
      body: '"${doc.name}" will be removed from this device.',
      action: 'Delete',
      destructive: true,
    );
    if (ok && mounted) await context.read<DocumentsStore>().deleteDocument(doc.id);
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
                        style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (membership.isPremium && !freeForAll)
                      const PremiumBadge()
                    else if (!membership.hasFullAccess)
                      TextButton(
                        onPressed: () => openUpgradeOrLogin(context),
                        style: TextButton.styleFrom(foregroundColor: premiumColor),
                        child: const Text('Upgrade', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _ScanCard(
                        icon: Icons.document_scanner,
                        title: 'Single scan',
                        subtitle: 'One page',
                        primary: true,
                        enabled: !_busy,
                        onTap: () => _scan(ScanMode.single),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _ScanCard(
                        icon: Icons.library_add,
                        title: 'Batch scan',
                        subtitle: 'Many pages',
                        enabled: !_busy,
                        onTap: () => _scan(ScanMode.batch),
                      ),
                    ),
                  ],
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
                        onPressed: _busy ? null : () => requirePremium(context, 'Importing PDFs', _importPdf),
                        icon: const Icon(Icons.picture_as_pdf_outlined),
                        label: const Text('PDF'),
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
                        Text('Scanning…'),
                      ],
                    ),
                  ),
                const SizedBox(height: 24),
                if (docs.isNotEmpty) const SectionTitle('Recent documents'),
              ],
            ),
          ),
          if (docs.isEmpty)
            const SliverFillRemaining(hasScrollBody: false, child: _EmptyState())
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.separated(
                itemCount: docs.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final doc = docs[i];
                  return Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                      title: Text(doc.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${doc.pages.length} ${doc.pages.length == 1 ? 'page' : 'pages'} · '
                        '${MaterialLocalizations.of(context).formatShortDate(doc.updatedAt)}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(doc),
                      onLongPress: () => _confirmDelete(doc),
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

class _ScanCard extends StatelessWidget {
  const _ScanCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.primary = false,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = primary ? scheme.onPrimary : scheme.onSurface;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: primary ? scheme.primary : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: primary ? BorderSide.none : BorderSide(color: scheme.outlineVariant),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              height: 98,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(icon, size: 30, color: fg),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: TextStyle(color: fg, fontSize: 17, fontWeight: FontWeight.w700)),
                      Text(subtitle, style: TextStyle(color: fg.withValues(alpha: 0.75), fontSize: 13)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.description_outlined, size: 48, color: muted),
          const SizedBox(height: 12),
          Text('No documents yet', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            'Scan a page and ScanDoc will find the edges of the paper for you. '
            'You can drag the corners to adjust before saving.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
        ],
      ),
    );
  }
}
