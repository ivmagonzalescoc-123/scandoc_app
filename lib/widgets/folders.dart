import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/documents_store.dart';
import 'common.dart';
import 'document_actions.dart';
import 'glass.dart';

// Folders for documents. One exists for as long as a document is in it.

const _longest = 40;

/// Asks for the name of a folder. Gives back null if there is none, and the name
/// of the folder that exists already if only its capitals are different.
Future<String?> _askName(BuildContext context, {required String title, String initial = ''}) async {
  final folders = context.read<DocumentsStore>().folders;
  final name = (await promptText(context, title: title, initial: initial, most: _longest))?.trim() ?? '';
  if (name.isEmpty || name == initial) return null;
  bool same(String folder) => folder != initial && folder.toLowerCase() == name.toLowerCase();
  return folders.where(same).firstOrNull ?? name;
}

/// Asks which folder these documents, or copies of them, go in. They can be taken
/// out of theirs too. Returns whether anything was moved or copied.
Future<bool> moveDocuments(BuildContext context, List<ScanDocument> docs) async {
  final store = context.read<DocumentsStore>(), messenger = ScaffoldMessenger.of(context);
  final now = {for (final doc in docs) doc.folder}, one = docs.length == 1;
  var copy = false;
  final choice = await showGlassSheet<({String? folder, bool create})>(
    context,
    title: one ? 'Move or copy to' : 'Move or copy ${countDocuments(docs.length)} to',
    builder: (sheet) => [
      StatefulBuilder(
        builder: (sheet, setState) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: SegmentedButton<bool>(
                expandedInsets: EdgeInsets.zero,
                segments: const [
                  ButtonSegment(value: false, icon: Icon(Icons.drive_file_move_outlined), label: Text('Move')),
                  ButtonSegment(value: true, icon: Icon(Icons.copy_all_outlined), label: Text('Copy')),
                ],
                selected: {copy},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => copy = v.single),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text(
                copy
                    ? '${one ? 'This document stays' : 'These documents stay'} where ${one ? 'it is' : 'they are'}, '
                        'and the folder gets a copy${one ? '' : ' of each'}.'
                    : '${one ? 'This document goes' : 'These documents go'} in the folder you choose.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Theme.of(sheet).colorScheme.onSurfaceVariant),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('New folder'),
              onTap: () => Navigator.pop(sheet, (folder: null, create: true)),
            ),
            for (final folder in store.folders)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(folder, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(countDocuments(store.documents.where((d) => d.folder == folder).length)),
                trailing: now.length == 1 && now.single == folder ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(sheet, (folder: folder, create: false)),
              ),
            if (copy || now.any((folder) => folder != null))
              ListTile(
                leading: const Icon(Icons.folder_off_outlined),
                title: const Text('No folder'),
                onTap: () => Navigator.pop(sheet, (folder: null, create: false)),
              ),
          ],
        ),
      ),
    ],
  );
  if (choice == null || !context.mounted) return false;
  final folder = choice.create ? await _askName(context, title: 'New folder') : choice.folder;
  if (choice.create && folder == null) return false;
  if (copy) {
    final copies = await store.copyToFolder([for (final doc in docs) doc.id], folder);
    showUndo(
      messenger,
      '${one ? 'Copied' : '${countDocuments(docs.length)} copied'}${folder == null ? '' : ' to “$folder”'}',
      () => store.deleteDocuments({for (final doc in copies) doc.id}),
    );
    return true;
  }
  await store.moveToFolder({for (final doc in docs) doc.id}, folder);
  final what = one ? 'Moved' : '${countDocuments(docs.length)} moved';
  showUndo(
    messenger,
    folder == null ? '$what out of the folder' : '$what to “$folder”',
    () => store.setFolders({for (final doc in docs) doc.id: doc.folder}),
  );
  return true;
}

/// Renames or removes a folder. Just before that, [onChange] gets the folder to
/// show after it, or null for all documents.
Future<void> changeFolder(BuildContext context, String folder, ValueChanged<String?> onChange) async {
  final store = context.read<DocumentsStore>();
  final rename = await showGlassSheet<bool>(
    context,
    title: folder,
    builder: (sheet) => [
      ListTile(
        leading: const Icon(Icons.edit_outlined),
        title: const Text('Rename the folder'),
        onTap: () => Navigator.pop(sheet, true),
      ),
      ListTile(
        leading: const Icon(Icons.folder_off_outlined),
        title: const Text('Remove the folder'),
        subtitle: const Text('Its documents stay in your list'),
        onTap: () => Navigator.pop(sheet, false),
      ),
    ],
  );
  if (rename == null || !context.mounted) return;
  final name = rename ? await _askName(context, title: 'Rename the folder', initial: folder) : null;
  if (rename && name == null) return;
  onChange(name);
  await store.renameFolder(folder, name);
}

/// A row to choose which documents to see: all of them or those in one folder.
/// Without folders there is nothing to choose.
class FolderRow extends StatelessWidget {
  const FolderRow({super.key, required this.folder, required this.onChanged});

  /// Null for all documents.
  final String? folder;
  final ValueChanged<String?> onChanged;

  static const height = 48.0;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<DocumentsStore>(), scheme = Theme.of(context).colorScheme;
    final counts = <String, int>{};
    for (final doc in store.documents) {
      if (doc.folder case final folder?) counts[folder] = (counts[folder] ?? 0) + 1;
    }
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: SizedBox(
        height: height,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            for (final name in [null, ...store.folders])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  showCheckmark: false,
                  avatar: name == null
                      ? null
                      : Icon(
                          Icons.folder_outlined,
                          size: 18,
                          color: name == folder ? scheme.onPrimary : scheme.primary,
                        ),
                  label: Text(name == null ? 'All' : '$name  ${counts[name]}'),
                  selected: name == folder,
                  onSelected: (_) => onChanged(name),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
