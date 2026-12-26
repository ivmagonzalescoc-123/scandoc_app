import 'package:flutter/material.dart';

import '../models.dart';
import '../widgets/document_actions.dart';
import '../widgets/glass.dart';
import '../widgets/paper_preview.dart';

/// The IDs of the documents in the order their pages should have, and whether
/// the documents themselves stay.
typedef MergeOrder = ({List<String> ids, bool keep});

/// Puts documents in order before they are merged into a new one. Gives back a
/// [MergeOrder], or null if cancelled.
class MergeScreen extends StatefulWidget {
  const MergeScreen({super.key, required this.docs});

  /// None of them is empty or locked now.
  final List<ScanDocument> docs;

  @override
  State<MergeScreen> createState() => _MergeScreenState();
}

class _MergeScreenState extends State<MergeScreen> {
  late var _docs = [...widget.docs];
  bool _keep = true;

  Widget _document(int i, {bool lifted = false}) {
    final doc = _docs[i];
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        // Others would show through a see-through card.
        color: lifted ? scheme.surface : null,
        elevation: lifted ? 6 : null,
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 30,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: scheme.primary),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              DocumentPicture(doc),
            ],
          ),
          title: Text(
            doc.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(countPages(doc.pages.length)),
          trailing: ReorderableDragStartListener(
            index: i,
            child: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.drag_handle)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final pages = _docs.fold(0, (sum, doc) => sum + doc.pages.length);
    final locked = _docs.where((doc) => doc.lock != null).firstOrNull;
    return AppScaffold(
      appBar: AppBar(
        title: Text('Merge ${_docs.length} documents'),
        actions: [
          IconButton(
            onPressed: () => setState(() => _docs = _docs.reversed.toList()),
            icon: const Icon(Icons.swap_vert),
            tooltip: 'Turn the order around',
          ),
        ],
      ),
      extendBody: true,
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Glass(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  title: const Text('Keep the originals'),
                  subtitle: Text(_keep ? 'They stay in your list' : 'They go to the trash after merging'),
                  value: _keep,
                  onChanged: (keep) => setState(() => _keep = keep),
                ),
                const SizedBox(height: 4),
                FilledButton(
                  onPressed: () => Navigator.pop<MergeOrder>(
                    context,
                    (ids: [for (final doc in _docs) doc.id], keep: _keep),
                  ),
                  child: Text('Merge into one with ${countPages(pages)}', textAlign: TextAlign.center),
                ),
              ],
            ),
          ),
        ),
      ),
      body: Builder(
        builder: (context) => ReorderableListView.builder(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + MediaQuery.paddingOf(context).bottom),
          buildDefaultDragHandles: false,
          header: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              'Their pages go into one new document, in this order. Hold a document and drag it to change that.'
              '${locked == null ? '' : ' The new document gets the password of “${locked.name}”.'}',
              style: TextStyle(color: muted),
            ),
          ),
          itemCount: _docs.length,
          itemBuilder: (_, i) => ReorderableDelayedDragStartListener(
            key: ValueKey(_docs[i].id),
            index: i,
            child: _document(i),
          ),
          proxyDecorator: (_, i, _) => _document(i, lifted: true),
          onReorderItem: (from, to) => setState(() => _docs.insert(to, _docs.removeAt(from))),
        ),
      ),
    );
  }
}
