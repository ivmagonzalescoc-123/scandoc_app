import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../checks.dart';
import '../models.dart';
import '../state/documents_store.dart';
import 'common.dart';
import 'document_actions.dart';

// Documents with a password: asking for it, setting it and taking it off.

const _least = 6;

/// Does something with a document. If it is locked, this asks for its password
/// first, and it is locked again when nothing uses it anymore.
Future<void> withDocument(
  BuildContext context,
  ScanDocument doc,
  Future<void> Function(ScanDocument doc) action,
) {
  final store = context.read<DocumentsStore>();
  return store.use(doc.id, () async {
    if (store.isClosed(doc)) {
      final opened = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AskPassword(doc),
      );
      if (opened != true) return;
    }
    final now = store.byId(doc.id);
    if (now != null && context.mounted) await action(now);
  });
}

/// Like [withDocument], for several at once. It asks for all passwords first,
/// and does nothing if one of the documents stays locked.
Future<void> withDocuments(
  BuildContext context,
  List<ScanDocument> docs,
  Future<void> Function(List<ScanDocument> docs) action,
) {
  final open = <ScanDocument>[];
  Future<void> next() => open.length == docs.length
      ? action(open)
      : withDocument(context, docs[open.length], (doc) {
          open.add(doc);
          return next();
        });
  return next();
}

/// Asks for a new password, and locks the document with it.
Future<void> lockDocument(BuildContext context, ScanDocument doc) async {
  final store = context.read<DocumentsStore>();
  final password = await showDialog<String>(
    context: context,
    builder: (_) => const NewPasswordDialog<String>(
      title: 'Lock with a password',
      text: 'ScanDoc asks for it every time this document is opened. PDFs you save or share from it get the same '
          'password.',
      warning: 'If you forget it, nobody can open this document again, not even ScanDoc. Write it down.',
      actions: [('Lock', _asItIs)],
    ),
  );
  if (password == null || !context.mounted) return;
  try {
    await withSteps(
      context,
      'Locking the document…',
      (say) => store.lock(doc.id, password, onFiles: _percent(say, 'Locking the document…')),
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('“${doc.name}” is locked')));
    }
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not lock the document', 'Nothing was changed.\n\n$e');
  }
}

/// Asks for one new password, and locks several documents with it. Those that
/// have a password already keep that one. Gives back the documents that are not
/// locked after this, or null if nothing happened.
Future<Set<String>?> lockDocuments(BuildContext context, List<ScanDocument> docs) async {
  final store = context.read<DocumentsStore>();
  final open = [for (final doc in docs) if (doc.lock == null) doc];
  if (open.isEmpty) {
    showMessage(context, 'Locked already', 'These documents have a password already.');
    return null;
  }
  final others = docs.length - open.length;
  final password = await showDialog<String>(
    context: context,
    builder: (_) => NewPasswordDialog<String>(
      title: 'Lock ${countDocuments(open.length)}',
      text: 'They all get this password. ScanDoc asks for it every time one of them is opened, and PDFs you save or '
          'share get it too.${others == 0 ? '' : ' ${countDocuments(others)} with a password already '
              '${others == 1 ? 'keeps' : 'keep'} it.'}',
      warning: 'If you forget it, nobody can open these documents again, not even ScanDoc. Write it down.',
      actions: const [('Lock', _asItIs)],
    ),
  );
  if (password == null || !context.mounted) return null;
  final left = {for (final doc in open) doc.id};
  Object? problem;
  try {
    await withSteps(context, 'Locking…', canStop: true, (say) async {
      for (final (i, doc) in open.indexed) {
        final label = '${i + 1} of ${open.length}: Locking…';
        say(label);
        await store.use(
          doc.id,
          () => store.lock(
            doc.id,
            password,
            // Stops before the next document, never in the middle of one.
            onFiles: _percent((text) {
              try {
                say(text);
              } on Stopped {
                return;
              }
            }, label),
          ),
        );
        left.remove(doc.id);
      }
    });
  } catch (e) {
    problem = e;
  }
  if (!context.mounted) return left;
  final result = '${countDocuments(open.length - left.length)} locked';
  if (problem != null && problem is! Stopped) {
    showMessage(context, 'Could not lock all documents', '$result. The others are as they were.\n\n$problem');
  } else if (left.length < open.length) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }
  return left;
}

String _asItIs(String password) => password;

/// Asks first, then takes the password off an open document.
Future<void> removeDocumentLock(BuildContext context, ScanDocument doc) async {
  final store = context.read<DocumentsStore>();
  final ok = await confirm(
    context,
    title: 'Remove the password?',
    body: 'Anyone who uses this phone can then open “${doc.name}”. PDFs you saved before keep their password.',
    action: 'Remove',
  );
  if (!ok || !context.mounted) return;
  try {
    await withProgress(context, 'Removing the password…', () => store.removeLock(doc.id));
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not remove the password', '$e');
  }
}

/// Only a PDF can have a password. Asks before anything else leaves a locked
/// document.
Future<bool> confirmUnprotected(BuildContext context, List<ScanDocument> docs) async {
  final locked = [for (final doc in docs) if (doc.lock != null) doc];
  if (locked.isEmpty) return true;
  return confirm(
    context,
    title: 'Without the password',
    body: docs.length == 1
        ? 'Only PDFs keep the password of this document. Anyone who gets this can read it.'
        : 'Only PDFs keep a password, and ${locked.length == 1 ? '“${locked.single.name}” is' : '${locked.length} of '
            'these documents are'} locked. Anyone who gets these files can read them.',
    action: 'Continue',
  );
}

void Function(int done, int total) _percent(void Function(String label) say, String label) =>
    (done, total) => say('$label ${done * 100 ~/ total}%');

/// Asks for a new password, twice. Gives back what the button that was tapped
/// makes of it.
class NewPasswordDialog<T> extends StatefulWidget {
  const NewPasswordDialog({
    super.key,
    required this.title,
    required this.text,
    this.warning,
    required this.actions,
  });

  final String title, text;
  final String? warning;
  final List<(String label, T Function(String password))> actions;

  @override
  State<NewPasswordDialog<T>> createState() => _NewPasswordDialogState<T>();
}

class _NewPasswordDialogState<T> extends State<NewPasswordDialog<T>> {
  final _password = TextEditingController(), _again = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  bool get _ready => _password.text.length >= _least && _password.text == _again.text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.text),
          if (widget.warning case final warning?)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(12)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 20, color: scheme.onErrorContainer),
                  const SizedBox(width: 8),
                  Expanded(child: Text(warning, style: TextStyle(color: scheme.onErrorContainer))),
                ],
              ),
            ),
          const SizedBox(height: 16),
          PasswordField(
            controller: _password,
            label: 'Password',
            check: (text) => checkPassword(text, least: _least),
            formatters: pdfPasswordOnly,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          PasswordField(
            controller: _again,
            label: 'Password again',
            // Says it as soon as it can't become the same anymore. Otherwise
            // the buttons stay off without a reason.
            error: _password.text.startsWith(_again.text) ? null : 'This is not the same password.',
            formatters: pdfPasswordOnly,
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        for (final (label, result) in widget.actions)
          TextButton(
            onPressed: _ready ? () => Navigator.pop(context, result(_password.text)) : null,
            child: Text(label),
          ),
      ],
    );
  }
}

/// Opens a locked document. Gives back whether it did.
class _AskPassword extends StatefulWidget {
  const _AskPassword(this.doc);

  final ScanDocument doc;

  @override
  State<_AskPassword> createState() => _AskPasswordState();
}

class _AskPasswordState extends State<_AskPassword> {
  final _password = TextEditingController();
  String? _error, _busy;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_busy != null || _password.text.isEmpty) return;
    const label = 'Opening the document…';
    void say(String text) {
      if (mounted) setState(() => _busy = text);
    }

    say(label);
    String? error;
    try {
      final opened = await context
          .read<DocumentsStore>()
          .open(widget.doc.id, _password.text, onFiles: _percent(say, label));
      if (opened) {
        if (mounted) Navigator.pop(context, true);
        return;
      }
      error = 'This is not the password.';
    } catch (e) {
      error = 'Could not open it: $e';
    }
    if (mounted) {
      setState(() {
        _busy = null;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _busy == null,
        child: AlertDialog(
          title: const Text('Enter the password'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('“${widget.doc.name}” is locked.'),
              const SizedBox(height: 16),
              if (_busy case final busy?)
                Row(
                  children: [
                    const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
                    const SizedBox(width: 16),
                    Expanded(child: Text(busy)),
                  ],
                )
              else
                PasswordField(
                  controller: _password,
                  label: 'Password',
                  error: _error,
                  formatters: pdfPasswordOnly,
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: _open,
                ),
            ],
          ),
          actions: _busy != null
              ? null
              : [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  TextButton(onPressed: _password.text.isEmpty ? null : _open, child: const Text('Open')),
                ],
        ),
      );
}
