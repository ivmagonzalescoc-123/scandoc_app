import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/documents_store.dart';
import '../widgets/common.dart';
import '../widgets/document_actions.dart';
import '../widgets/glass.dart';
import '../widgets/paper_preview.dart';

/// Deleted documents, which can be put back for some time.
class TrashScreen extends StatelessWidget {
  const TrashScreen({super.key});

  Future<void> _restore(BuildContext context, List<ScanDocument> docs) async {
    final messenger = ScaffoldMessenger.of(context);
    await context.read<DocumentsStore>().restore({for (final doc in docs) doc.id});
    final one = docs.length == 1;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('${nameDocuments(docs)} ${one ? 'is' : 'are'} back in your list'),
      ));
  }

  Future<void> _delete(BuildContext context, List<ScanDocument> docs) async {
    final store = context.read<DocumentsStore>();
    final one = docs.length == 1;
    final ok = await confirm(
      context,
      title: one ? 'Delete forever?' : 'Empty the trash?',
      body: '${nameDocuments(docs)} can’t be put back after this.',
      action: 'Delete forever',
      destructive: true,
    );
    if (ok) await store.deleteDocuments({for (final doc in docs) doc.id});
  }

  Future<void> _choose(BuildContext context, ScanDocument doc) async {
    final error = Theme.of(context).colorScheme.error;
    final action = await showGlassSheet<Future<void> Function(BuildContext, List<ScanDocument>)>(
      context,
      title: doc.name,
      builder: (sheet) => [
        ListTile(
          leading: const Icon(Icons.restore),
          title: const Text('Put back'),
          subtitle: Text(doc.folder == null ? 'In your list' : 'In your list, in the folder “${doc.folder}”'),
          onTap: () => Navigator.pop(sheet, _restore),
        ),
        ListTile(
          leading: Icon(Icons.delete_forever_outlined, color: error),
          title: Text('Delete forever', style: TextStyle(color: error)),
          onTap: () => Navigator.pop(sheet, _delete),
        ),
      ],
    );
    if (action != null && context.mounted) await action(context, [doc]);
  }

  static String _daysLeft(DateTime deletedAt) {
    final days = DocumentsStore.trashDays - DateTime.now().difference(deletedAt).inDays;
    return days <= 1 ? 'last day' : '$days days left';
  }

  @override
  Widget build(BuildContext context) {
    final docs = context.watch<DocumentsStore>().trash;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AppScaffold(
      appBar: AppBar(
        title: const Text('Trash'),
        actions: [
          if (docs.isNotEmpty) ...[
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: TextButton(onPressed: () => _delete(context, docs), child: const Text('Empty the trash')),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
      body: docs.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'The trash is empty. Documents you delete stay here for ${DocumentsStore.trashDays} days.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
              itemCount: docs.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) => i == 0
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'After ${DocumentsStore.trashDays} days, documents here are deleted for good.',
                            style: TextStyle(color: muted),
                          ),
                          if (docs.length > 1) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () => _restore(context, docs),
                              icon: const Icon(Icons.restore),
                              label: const Text('Put all back'),
                            ),
                          ],
                        ],
                      ),
                    )
                  : _document(context, docs[i - 1]),
            ),
    );
  }

  Widget _document(BuildContext context, ScanDocument doc) => Card(
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
          leading: DocumentPicture(doc),
          title: Text(
            doc.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            '${countPages(doc.pageCount)}, ${_daysLeft(doc.deletedAt!)}',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          trailing: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: TextButton(onPressed: () => _restore(context, [doc]), child: const Text('Put back')),
          ),
          onTap: () => _choose(context, doc),
        ),
      );
}
