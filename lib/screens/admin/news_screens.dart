import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../checks.dart';
import '../../models.dart';
import '../../services/api.dart';
import '../../services/scanner.dart';
import '../../services/storage.dart';
import '../../state/news_store.dart';
import '../../widgets/common.dart';
import '../inbox_screen.dart';
import 'admin_forms.dart';
import 'banner_crop_screen.dart';

// Discounts, memos, promotion pictures and new versions: what everyone sees
// when they open the app.

// Discounts

const _plans = {null: 'Every plan', 'monthly': 'Monthly', 'yearly': 'Yearly'};

class DiscountsScreen extends StatelessWidget {
  const DiscountsScreen({super.key});

  @override
  Widget build(BuildContext context) => AdminList<Discount>(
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
    final d = discount;
    return OnOffCard(
      title: '${d.percent}% off: ${d.name}',
      details: '${_plans[d.period] ?? d.period}, ${d.firstTimeOnly ? 'only first-time subscribers' : 'for everyone'}',
      startsAt: d.startsAt,
      endsAt: d.endsAt,
      status: d.status,
      turn: (api, token, {required on}) => api.setDiscountDisabled(token, d.id, !on),
      delete: DeleteButton(
        kind: NewsKind.discounts,
        id: d.id,
        body: 'The price goes back to normal. Turn it off instead to use it again later.',
        reload: reload,
      ),
      reload: reload,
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
    return AdminForm(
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
        adminField(_name, 'Name people see', hint: 'New Year sale', maxLength: 60, onChanged: () => setState(() {})),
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
        Choices(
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
  Widget build(BuildContext context) => AdminList<Memo>(
        title: 'Memos',
        add: 'New memo',
        empty: 'No memos yet. Write one to tell everyone with an account something.',
        form: const _MemoForm(),
        load: (api, token, page) => api.memos(token, page: page),
        item: (context, memo, reload) => MemoCard(
          memo,
          trailing: DeleteButton(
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
  Widget build(BuildContext context) => AdminForm(
        action: 'Send to everyone',
        save: _title.text.trim().isEmpty || _body.text.trim().isEmpty
            ? null
            : (api, token) => api.createMemo(token, _title.text.trim(), _body.text.trim()),
        children: [
          adminField(_title, 'Title', maxLength: 80, onChanged: () => setState(() {})),
          adminField(_body, 'Message', maxLength: 2000, lines: 4, onChanged: () => setState(() {})),
          const Text('Everyone with an account sees it the next time they open ScanDoc.'),
        ],
      );
}

// Promotion pictures

class BannersScreen extends StatelessWidget {
  const BannersScreen({super.key});

  @override
  Widget build(BuildContext context) => AdminList<PromoBanner>(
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
                          : 'Until ${MaterialLocalizations.of(context).formatShortDate(banner.endsAt!)}',
                ),
                subtitle: banner.link == null ? null : Text(banner.link!, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: DeleteButton(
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
        aspectRatio: bannerSize.aspectRatio,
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
    ui.Image? photo;
    try {
      final picked = await pickPhoto();
      if (picked == null) return;
      photo = await openImage(picked, longest: 3000);
      if (!mounted) return;
      final picture = await Navigator.of(context).push(
        MaterialPageRoute<Uint8List>(fullscreenDialog: true, builder: (_) => BannerCropScreen(photo: photo!)),
      );
      if (picture != null && mounted) setState(() => _picture = picture);
    } catch (_) {
      if (mounted) showMessage(context, 'Could not open this picture', 'Try another one.');
    } finally {
      photo?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final picture = _picture;
    return AdminForm(
      action: 'Show on the home page',
      save: picture == null || checkLink(_link.text) != null
          ? null
          : (api, token) => api.createBanner(token, picture, link: _link.text.trim(), days: _days),
      children: [
        if (picture != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(aspectRatio: bannerSize.aspectRatio, child: Image.memory(picture)),
          ),
        OutlinedButton.icon(
          onPressed: _pick,
          icon: const Icon(Icons.image_outlined),
          label: Text(picture == null ? 'Choose a picture' : 'Choose another picture'),
        ),
        const Text(
          'Every banner has the same size, 1200 by 500. You choose which part of a larger picture is shown. '
          'Several banners take turns.',
        ),
        adminField(_link, 'Link to open (optional)',
            hint: 'https://…', check: checkLink, keyboard: TextInputType.url, onChanged: () => setState(() {})),
        Choices(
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
  Widget build(BuildContext context) => AdminList<AppRelease>(
        title: 'App updates',
        add: 'New version',
        empty: 'Nothing announced yet. Add a version after you have put its APK online.',
        form: const _ReleaseForm(),
        load: (api, token, page) => api.releases(token, page: page),
        item: (context, release, reload) => Card(
          child: ListTile(
            title: Text('Version ${release.version}', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text([
              MaterialLocalizations.of(context).formatShortDate(release.createdAt),
              release.link,
              if (release.notes.isNotEmpty) release.notes,
            ].join('\n')),
            trailing: DeleteButton(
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
    return AdminForm(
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
        adminField(_version, 'Version',
            hint: '0.3.0', check: checkVersion, maxLength: 20, keyboard: TextInputType.text, onChanged: () => setState(() {})),
        adminField(_link, 'Link to the APK',
            hint: 'https://…', check: checkLink, keyboard: TextInputType.url, onChanged: () => setState(() {})),
        adminField(_notes, 'What is new (optional)', maxLength: 1000, lines: 3, onChanged: () => setState(() {})),
      ],
    );
  }
}
