import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models.dart';
import '../../services/api.dart';
import '../../state/news_store.dart';
import '../../widgets/checked_field.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import 'admin_common.dart';

// Lists that staff add to with a form, and the parts of those forms.

/// A list of one kind of news, with a button to add to it.
class AdminList<T> extends StatefulWidget {
  const AdminList({
    super.key,
    required this.title,
    required this.add,
    required this.empty,
    required this.form,
    required this.load,
    required this.item,
  });

  final String title, add, empty;

  /// Saves by itself, and then pops with true.
  final Widget form;
  final Future<PagedList<T>> Function(Api api, String token, int page) load;
  final Widget Function(BuildContext context, T item, Future<void> Function() reload) item;

  @override
  State<AdminList<T>> createState() => _AdminListState<T>();
}

class _AdminListState<T> extends State<AdminList<T>> {
  int _version = 0;

  Future<void> _add() async {
    final added = await showGlassSheet<bool>(context, title: widget.add, builder: (_) => [widget.form]);
    if (added != true || !mounted) return;
    setState(() => _version++);
    context.read<NewsStore>().refresh();
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: Text(widget.title)),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _add,
          icon: const Icon(Icons.add),
          label: Text(widget.add),
        ),
        body: PagedListView<T>(
          key: ValueKey(_version),
          cards: false,
          load: widget.load,
          empty: widget.empty,
          itemBuilder: widget.item,
        ),
      );
}

/// Asks first, then deletes and loads the list again.
class DeleteButton extends StatelessWidget {
  const DeleteButton({super.key, required this.kind, required this.id, required this.body, required this.reload});

  final NewsKind kind;
  final int id;
  final String body;
  final Future<void> Function() reload;

  Future<void> _delete(BuildContext context) async {
    if (!await confirm(context, title: 'Delete this?', body: body, action: 'Delete', destructive: true)) return;
    if (!context.mounted) return;
    final done = await runAdminAction(context, 'Deleting…', (api, token) async {
      await api.deleteNews(token, kind, id);
      return true;
    });
    if (done == null || !context.mounted) return;
    context.read<NewsStore>().refresh();
    await reload();
  }

  @override
  Widget build(BuildContext context) =>
      IconButton(onPressed: () => _delete(context), icon: const Icon(Icons.delete_outline), tooltip: 'Delete');
}

/// The parts every form has: the fields, and a button that saves them.
class AdminForm extends StatelessWidget {
  const AdminForm({super.key, required this.children, required this.action, required this.save});

  final List<Widget> children;
  final String action;

  /// Null while something is missing.
  final Future<Object?> Function(Api api, String token)? save;

  Future<void> _save(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final done = await runAdminAction(context, 'Saving…', (api, token) async => await save!(api, token) ?? true);
    if (done != null && context.mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final child in children) Padding(padding: const EdgeInsets.only(bottom: 16), child: child),
            FilledButton(onPressed: save == null ? null : () => _save(context), child: Text(action)),
          ],
        ),
      );
}

class Choices<T> extends StatelessWidget {
  const Choices(this.label, this.options, this.value, this.onChanged, {super.key});

  final String label;
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final MapEntry(:key, value: text) in options.entries)
                ChoiceChip(label: Text(text), selected: value == key, onSelected: (_) => onChanged(key)),
            ],
          ),
        ],
      );
}

Widget adminField(
  TextEditingController controller,
  String label, {
  required VoidCallback onChanged,
  int? maxLength,
  int lines = 1,
  String? hint,
  TextInputType? keyboard,
  String? Function(String)? check,
}) =>
    CheckedField(
      controller: controller,
      check: check,
      maxLength: maxLength,
      lines: lines,
      keyboard: keyboard,
      autocorrect: keyboard == null,
      capitals: keyboard == null ? TextCapitalization.sentences : TextCapitalization.none,
      decoration: InputDecoration(labelText: label, hintText: hint, alignLabelWithHint: true),
      onChanged: (_) => onChanged(),
    );

/// Something with a name that staff can turn on and off.
class OnOffCard extends StatelessWidget {
  const OnOffCard({
    super.key,
    required this.title,
    required this.details,
    required this.startsAt,
    required this.endsAt,
    required this.status,
    required this.turn,
    required this.delete,
    required this.reload,
  });

  final String title, details;
  final DateTime? startsAt, endsAt;

  /// 'off', 'planned', 'active' or 'ended'.
  final String status;
  final Future<Object> Function(Api api, String token, {required bool on}) turn;
  final DeleteButton delete;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final loc = MaterialLocalizations.of(context);
    final dates = [
      if (startsAt != null) 'from ${loc.formatShortDate(startsAt!)}',
      if (endsAt != null) 'until ${loc.formatShortDate(endsAt!)}',
    ].join(' ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              '$details${dates.isEmpty ? '' : '\n${dates[0].toUpperCase()}${dates.substring(1)}'}',
              style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    switch (status) {
                      'planned' => 'Planned',
                      'active' => 'On now',
                      'ended' => 'Ended',
                      _ => 'Turned off',
                    },
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: status == 'active' ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (status != 'ended')
                  Switch(
                    value: status != 'off',
                    onChanged: (on) async {
                      final saved = await runAdminAction(context, 'Saving…', (api, token) => turn(api, token, on: on));
                      if (saved == null || !context.mounted) return;
                      context.read<NewsStore>().refresh();
                      await reload();
                    },
                  ),
                delete,
              ],
            ),
          ],
        ),
      ),
    );
  }
}
