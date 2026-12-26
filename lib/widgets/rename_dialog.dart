import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../checks.dart';
import '../models.dart';

/// Asks for one name for several documents, and numbers them: "Contract 1",
/// "Contract 2" and so on. Gives back the new names by ID, or null if cancelled.
Future<Map<String, String>?> askNames(BuildContext context, List<ScanDocument> docs) =>
    showDialog<Map<String, String>>(context: context, builder: (_) => _RenameDialog(docs));

class _RenameDialog extends StatefulWidget {
  const _RenameDialog(this.docs);

  /// In the order of their numbers.
  final List<ScanDocument> docs;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  final _name = TextEditingController(), _first = TextEditingController(text: '1');

  @override
  void dispose() {
    _name.dispose();
    _first.dispose();
    super.dispose();
  }

  String _nameOf(int i) => '${_name.text.trim()} ${(int.tryParse(_first.text) ?? 1) + i}';

  void _done() {
    if (_name.text.trim().isEmpty) return;
    Navigator.pop(context, {for (final (i, doc) in widget.docs.indexed) doc.id: _nameOf(i)});
  }

  @override
  Widget build(BuildContext context) {
    const most = 3;
    final docs = widget.docs, ready = _name.text.trim().isNotEmpty;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AlertDialog(
      title: Text('Rename ${docs.length} documents'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('They all get this name, and a number in the order you selected them.', style: TextStyle(color: muted)),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: [LengthLimitingTextInputFormatter(90)],
            decoration: const InputDecoration(labelText: 'Name'),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _done(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _first,
            keyboardType: TextInputType.number,
            inputFormatters: digitsOnly(4),
            decoration: const InputDecoration(labelText: 'First number'),
            onChanged: (_) => setState(() {}),
          ),
          if (ready) ...[
            const SizedBox(height: 16),
            for (final (i, doc) in docs.take(most).indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_nameOf(i), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      'Now “${doc.name}”',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: muted),
                    ),
                  ],
                ),
              ),
            if (docs.length > most) Text('… up to ${_nameOf(docs.length - 1)}', style: TextStyle(color: muted)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: ready ? _done : null, child: const Text('Rename')),
      ],
    );
  }
}
