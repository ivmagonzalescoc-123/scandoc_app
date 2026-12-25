import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../checks.dart';
import '../../models.dart';
import '../../services/api.dart';
import '../../services/scanner.dart';
import '../../state/news_store.dart';
import '../../widgets/checked_field.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../inbox_screen.dart';
import 'admin_common.dart';

// Discounts, memos, promotion pictures and new versions: what everyone sees
// when they open the app.

/// A list of one kind of news, with a button to add to it.
class _NewsList<T> extends StatefulWidget {
  const _NewsList({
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
  State<_NewsList<T>> createState() => _NewsListState<T>();
}

class _NewsListState<T> extends State<_NewsList<T>> {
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
class _DeleteButton extends StatelessWidget {
  const _DeleteButton({required this.kind, required this.id, required this.body, required this.reload});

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
class _Form extends StatelessWidget {
  const _Form({required this.children, required this.action, required this.save});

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

class _Choice<T> extends StatelessWidget {
  const _Choice(this.label, this.options, this.value, this.onChanged);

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

Widget _field(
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

// Discounts

const _plans = {null: 'Every plan', 'monthly': 'Monthly', 'yearly': 'Yearly'};

class DiscountsScreen extends StatelessWidget {
  const DiscountsScreen({super.key});

  @override
  Widget build(BuildContext context) => _NewsList<Discount>(
        title: 'Discounts',
        add: 'New discount',
        empty: 'No discounts. Everyone sees the full prices.',
        form: const _DiscountForm(),
        load: (api, token, page) => api.discounts(token, page: page),
        item: (context, discount, reload) => _DiscountCard(discount, reload),
      );
}

class _DiscountCard extends StatelessWidget {
  const _DiscountCard(this.discount, this.reload);

  final Discount discount;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);
    final d = discount;
    final dates = [
      if (d.startsAt != null) 'from ${loc.formatMediumDate(d.startsAt!)}',
      if (d.endsAt != null) 'until ${loc.formatMediumDate(d.endsAt!)}',
    ].join(' ');
    final status = switch (d.status) {
      'planned' => 'Planned',
      'active' => 'On now',
      'ended' => 'Ended',
      _ => 'Turned off',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${d.percent}% off: ${d.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              '${_plans[d.period] ?? d.period}, ${d.firstTimeOnly ? 'only first-time subscribers' : 'for everyone'}'
              '${dates.isEmpty ? '' : '\n${dates[0].toUpperCase()}${dates.substring(1)}'}',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant, height: 1.4),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    status,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: d.status == 'active' ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (d.status != 'ended')
                  Switch(
                    value: d.status != 'off',
                    onChanged: (on) async {
                      final saved = await runAdminAction(
                          context, 'Saving…', (api, token) => api.setDiscountDisabled(token, d.id, !on));
                      if (saved == null || !context.mounted) return;
                      context.read<NewsStore>().refresh();
                      await reload();
                    },
                  ),
                _DeleteButton(
                  kind: NewsKind.discounts,
                  id: d.id,
                  body: 'The price goes back to normal. Turn it off instead to use it again later.',
                  reload: reload,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DiscountForm extends StatefulWidget {
  const _DiscountForm();

  @override
  State<_DiscountForm> createState() => _DiscountFormState();
}

class _DiscountFormState extends State<_DiscountForm> {
  final _name = TextEditingController();
  final _percent = TextEditingController(text: '20');
  String? _period;
  bool _firstTimeOnly = false;
  DateTimeRange? _dates;

  @override
  void dispose() {
    _name.dispose();
    _percent.dispose();
    super.dispose();
  }

  Future<void> _pickDates() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final dates = await showDateRangePicker(
      context: context,
      firstDate: today,
      lastDate: today.add(const Duration(days: 730)),
      initialDateRange: _dates,
      helpText: 'First and last day of the discount',
    );
    if (dates != null && mounted) setState(() => _dates = dates);
  }

  @override
  Widget build(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final percent = int.tryParse(_percent.text) ?? 0;
    final ok = percent >= 1 && percent <= 90;
    final dates = _dates;
    return _Form(
      action: 'Start discount',
      save: !ok || _name.text.trim().isEmpty
          ? null
          : (api, token) => api.createDiscount(
                token,
                name: _name.text.trim(),
                percent: percent,
                period: _period,
                firstTimeOnly: _firstTimeOnly,
                startsAt: dates?.start,
                // Until midnight after the last day.
                endsAt: dates == null ? null : DateTime(dates.end.year, dates.end.month, dates.end.day + 1),
              ),
      children: [
        _field(_name, 'Name people see', hint: 'New Year sale', maxLength: 60, onChanged: () => setState(() {})),
        TextField(
          controller: _percent,
          keyboardType: TextInputType.number,
          inputFormatters: digitsOnly(2),
          decoration: InputDecoration(
            labelText: 'Percent off',
            suffixText: '%',
            errorText: ok ? null : 'From 1 to 90',
            helperMaxLines: 2,
            helperText: !ok
                ? null
                : [
                    for (final MapEntry(:key, :value) in context.read<NewsStore>().prices.entries)
                      if (_period == null || _period == key)
                        '${periodLabel(key)}: ${pesos(value.full)} becomes ${pesos(discounted(value.full, percent))}',
                  ].join('\n'),
          ),
          onChanged: (_) => setState(() {}),
        ),
        _Choice(
          'For',
          _plans,
          _period,
          (v) => setState(() => _period = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Only first-time subscribers'),
          subtitle: const Text('People who never had a month or a year'),
          value: _firstTimeOnly,
          onChanged: (v) => setState(() => _firstTimeOnly = v),
        ),
        OutlinedButton.icon(
          onPressed: _pickDates,
          icon: const Icon(Icons.event),
          label: Text(
            dates == null
                ? 'Now, until I turn it off'
                : '${loc.formatShortDate(dates.start)} to ${loc.formatShortDate(dates.end)}',
          ),
        ),
      ],
    );
  }
}

// Memos

class ManageMemosScreen extends StatelessWidget {
  const ManageMemosScreen({super.key});

  @override
  Widget build(BuildContext context) => _NewsList<Memo>(
        title: 'Memos',
        add: 'New memo',
        empty: 'No memos yet. Write one to tell everyone with an account something.',
        form: const _MemoForm(),
        load: (api, token, page) => api.memos(token, page: page),
        item: (context, memo, reload) => MemoCard(
          memo,
          trailing: _DeleteButton(
            kind: NewsKind.memos,
            id: memo.id,
            body: 'It disappears for everyone. People may have read it already.',
            reload: reload,
          ),
        ),
      );
}

class _MemoForm extends StatefulWidget {
  const _MemoForm();

  @override
  State<_MemoForm> createState() => _MemoFormState();
}

class _MemoFormState extends State<_MemoForm> {
  final _title = TextEditingController();
  final _body = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Form(
        action: 'Send to everyone',
        save: _title.text.trim().isEmpty || _body.text.trim().isEmpty
            ? null
            : (api, token) => api.createMemo(token, _title.text.trim(), _body.text.trim()),
        children: [
          _field(_title, 'Title', maxLength: 80, onChanged: () => setState(() {})),
          _field(_body, 'Message', maxLength: 2000, lines: 4, onChanged: () => setState(() {})),
          const Text('Everyone with an account sees it the next time they open ScanDoc.'),
        ],
      );
}

// Promotion pictures

class BannersScreen extends StatelessWidget {
  const BannersScreen({super.key});

  @override
  Widget build(BuildContext context) => _NewsList<PromoBanner>(
        title: 'Banners',
        add: 'New banner',
        empty: 'No banners. The home page shows none.',
        form: const _BannerForm(),
        load: (api, token, page) => api.banners(token, page: page),
        item: (context, banner, reload) => Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _BannerPicture(banner),
              ListTile(
                title: Text(
                  banner.ended
                      ? 'Ended'
                      : banner.endsAt == null
                          ? 'Shown until you delete it'
                          : 'Until ${MaterialLocalizations.of(context).formatMediumDate(banner.endsAt!)}',
                ),
                subtitle: banner.link == null ? null : Text(banner.link!, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: _DeleteButton(
                  kind: NewsKind.banners,
                  id: banner.id,
                  body: 'It disappears from the home page of everyone.',
                  reload: reload,
                ),
              ),
            ],
          ),
        ),
      );
}

class _BannerPicture extends StatefulWidget {
  const _BannerPicture(this.banner);

  final PromoBanner banner;

  @override
  State<_BannerPicture> createState() => _BannerPictureState();
}

class _BannerPictureState extends State<_BannerPicture> {
  late final _picture = context.read<NewsStore>().picture(widget.banner);

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: widget.banner.width / widget.banner.height,
        child: FutureBuilder(
          future: _picture,
          builder: (_, picture) => picture.hasData
              ? Image.memory(picture.data!, fit: BoxFit.cover)
              : Center(child: picture.hasError ? const Icon(Icons.broken_image_outlined) : const CircularProgressIndicator()),
        ),
      );
}

class _BannerForm extends StatefulWidget {
  const _BannerForm();

  @override
  State<_BannerForm> createState() => _BannerFormState();
}

class _BannerFormState extends State<_BannerForm> {
  final _link = TextEditingController();
  Uint8List? _picture;
  int? _days;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final picture = await pickBanner();
      if (picture != null && mounted) setState(() => _picture = picture);
    } catch (_) {
      if (mounted) showMessage(context, 'Could not open this picture', 'Try another one.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final picture = _picture;
    return _Form(
      action: 'Show on the home page',
      save: picture == null || checkLink(_link.text) != null
          ? null
          : (api, token) => api.createBanner(token, picture, link: _link.text.trim(), days: _days),
      children: [
        if (picture != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.memory(picture)),
          ),
        OutlinedButton.icon(
          onPressed: _pick,
          icon: const Icon(Icons.image_outlined),
          label: Text(picture == null ? 'Choose a picture' : 'Choose another picture'),
        ),
        const Text('Wide pictures look best, such as 1200 by 500.'),
        _field(_link, 'Link to open (optional)',
            hint: 'https://…', check: checkLink, keyboard: TextInputType.url, onChanged: () => setState(() {})),
        _Choice(
          'Show it for',
          const {null: 'No limit', 7: '7 days', 14: '14 days', 30: '30 days'},
          _days,
          (v) => setState(() => _days = v),
        ),
      ],
    );
  }
}

// New versions

class ReleasesScreen extends StatelessWidget {
  const ReleasesScreen({super.key});

  @override
  Widget build(BuildContext context) => _NewsList<AppRelease>(
        title: 'App updates',
        add: 'New version',
        empty: 'Nothing announced yet. Add a version after you have put its APK online.',
        form: const _ReleaseForm(),
        load: (api, token, page) => api.releases(token, page: page),
        item: (context, release, reload) => Card(
          child: ListTile(
            title: Text('Version ${release.version}', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text([
              MaterialLocalizations.of(context).formatMediumDate(release.createdAt),
              release.link,
              if (release.notes.isNotEmpty) release.notes,
            ].join('\n')),
            trailing: _DeleteButton(
              kind: NewsKind.releases,
              id: release.id,
              body: 'The version announced before this one counts again.',
              reload: reload,
            ),
          ),
        ),
      );
}

class _ReleaseForm extends StatefulWidget {
  const _ReleaseForm();

  @override
  State<_ReleaseForm> createState() => _ReleaseFormState();
}

class _ReleaseFormState extends State<_ReleaseForm> {
  final _version = TextEditingController();
  final _link = TextEditingController();
  final _notes = TextEditingController();

  @override
  void dispose() {
    _version.dispose();
    _link.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final installed = context.read<NewsStore>().installed;
    return _Form(
      action: 'Announce',
      save: _version.text.trim().isEmpty ||
              _link.text.trim().isEmpty ||
              checkVersion(_version.text) != null ||
              checkLink(_link.text) != null
          ? null
          : (api, token) => api.createRelease(
                token,
                version: _version.text.trim(),
                link: _link.text.trim(),
                notes: _notes.text.trim(),
              ),
      children: [
        Text(
          'Phones with an older version are asked to update every time ScanDoc is opened. People can choose "Later".'
          '${installed.isEmpty ? '' : ' This phone has $installed.'}',
        ),
        _field(_version, 'Version',
            hint: '0.3.0', check: checkVersion, maxLength: 20, keyboard: TextInputType.text, onChanged: () => setState(() {})),
        _field(_link, 'Link to the APK',
            hint: 'https://…', check: checkLink, keyboard: TextInputType.url, onChanged: () => setState(() {})),
        _field(_notes, 'What is new (optional)', maxLength: 1000, lines: 3, onChanged: () => setState(() {})),
      ],
    );
  }
}
