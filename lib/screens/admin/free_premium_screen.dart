import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models.dart';
import '../../services/api.dart';
import '../../state/membership_store.dart';
import '../../widgets/glass.dart';
import 'admin_forms.dart';

String _accounts(int n) => '$n ${n == 1 ? 'account' : 'accounts'}';

const _activeDays = {7: 'Last 7 days', 30: 'Last 30 days', 365: 'Last year'};

/// Turns Premium on and off for everyone or a group. Admins only.
class FreePremiumScreen extends StatelessWidget {
  const FreePremiumScreen({super.key});

  @override
  Widget build(BuildContext context) => AdminList<FreePremium>(
        title: 'Free Premium',
        add: 'Turn on',
        empty: 'Nobody has free Premium now. Turn it on for a holiday or an event, for everyone or a group.',
        form: const _FreePremiumForm(),
        load: (api, token, page) => api.freePremiums(token, page: page),
        item: (context, free, reload) => OnOffCard(
          title: free.name,
          details: '${_who(context, free)}\n${_accounts(free.people)} so far',
          startsAt: free.startsAt,
          endsAt: free.endsAt,
          status: free.status,
          turn: (api, token, {required on}) => api.setFreePremiumDisabled(token, free.id, !on),
          delete: DeleteButton(
            kind: NewsKind.freePremium,
            id: free.id,
            body: 'It stops for everyone who has it. Premium that people have of their own stays. '
                'Turn it off instead to use it again later.',
            reload: reload,
          ),
          reload: reload,
        ),
      );

  String _who(BuildContext context, FreePremium free) {
    final loc = MaterialLocalizations.of(context);
    return switch (free.audience) {
      Audience.everyone => 'For everyone with an account',
      Audience.newAccounts => 'For accounts made after it started',
      Audience.oldAccounts => 'For accounts made before it started',
      Audience.registered => 'For accounts made from ${loc.formatShortDate(free.registeredFrom!)} '
          'to ${loc.formatShortDate(free.registeredUntil!)}',
      Audience.active => 'For accounts used in the ${free.activeDays} days before it was made',
    };
  }
}

/// When accounts were made.
enum _SignedUp {
  week('This week'),
  month('This month'),
  year('This year'),
  aMonth('Choose a month'),
  aYear('Choose a year'),
  days('Choose days');

  const _SignedUp(this.label);

  final String label;
}

/// How long it lasts.
enum _Length {
  week('1 week'),
  month('1 month'),
  year('1 year'),
  noEnd('Until I turn it off'),
  days('Choose days');

  const _Length(this.label);

  final String label;
}

class _FreePremiumForm extends StatefulWidget {
  const _FreePremiumForm();

  @override
  State<_FreePremiumForm> createState() => _FreePremiumFormState();
}

class _FreePremiumFormState extends State<_FreePremiumForm> {
  /// Nobody had an account before.
  static const _firstYear = 2026;

  final _today = DateUtils.dateOnly(DateTime.now());
  final _name = TextEditingController();
  Audience _audience = Audience.everyone;
  int _active = 30;
  _SignedUp _signedUp = _SignedUp.year;

  /// The first day, and midnight after the last.
  late (DateTime, DateTime) _registered = (DateTime(_today.year), DateTime(_today.year + 1));
  _Length _length = _Length.week;

  /// The first and last day, if they were chosen.
  DateTimeRange? _dates;

  int? _people;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _count();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Map<String, Object> get _group =>
      freePremiumGroup(_audience, from: _registered.$1, until: _registered.$2, days: _active);

  static DateTime _after(DateTime day, {int days = 0, int months = 0}) =>
      DateTime(day.year, day.month + months, day.day + days);

  DateTime? get _end => switch (_length) {
        _Length.week => _after(_today, days: 7),
        _Length.month => _after(_today, months: 1),
        _Length.year => _after(_today, months: 12),
        _Length.noEnd => null,
        // Until midnight after the last day.
        _Length.days => _after(_dates!.end, days: 1),
      };

  /// Shows how many accounts would get it, before anything happens.
  Future<void> _count() async {
    final asked = ++_asked;
    setState(() => _people = null);
    try {
      final people = await context.read<MembershipStore>().call((api, token) => api.countFreePremium(token, _group));
      if (mounted && asked == _asked) setState(() => _people = people);
    } catch (_) {
      // Only a number to look at. Turning it on tells what is wrong.
    }
  }

  Future<DateTimeRange?> _pickDays(String title, {required DateTime first, required DateTime last, DateTimeRange? now}) =>
      showDateRangePicker(context: context, firstDate: first, lastDate: last, initialDateRange: now, helpText: title);

  Future<DateTime?> _pickOne(String title, Map<DateTime, String> choices) => showGlassSheet<DateTime>(
        context,
        title: title,
        builder: (sheet) => [
          for (final MapEntry(:key, :value) in choices.entries)
            ListTile(title: Text(value), onTap: () => Navigator.pop(sheet, key)),
        ],
      );

  Future<void> _chooseSignedUp(_SignedUp choice) async {
    final loc = MaterialLocalizations.of(context);
    (DateTime, DateTime)? range;
    switch (choice) {
      case _SignedUp.week:
        final monday = _after(_today, days: 1 - _today.weekday);
        range = (monday, _after(monday, days: 7));
      case _SignedUp.month:
        range = (DateTime(_today.year, _today.month), DateTime(_today.year, _today.month + 1));
      case _SignedUp.year:
        range = (DateTime(_today.year), DateTime(_today.year + 1));
      case _SignedUp.aMonth:
        final month = await _pickOne('Accounts made in', {
          for (var m = DateTime(_today.year, _today.month); m.year >= _firstYear; m = DateTime(m.year, m.month - 1))
            m: loc.formatMonthYear(m),
        });
        if (month != null) range = (month, DateTime(month.year, month.month + 1));
      case _SignedUp.aYear:
        final year = await _pickOne('Accounts made in', {
          for (var y = _today.year; y >= _firstYear; y--) DateTime(y): '$y',
        });
        if (year != null) range = (year, DateTime(year.year + 1));
      case _SignedUp.days:
        final days = await _pickDays('First and last day they signed up', first: DateTime(_firstYear), last: _today);
        if (days != null) range = (days.start, _after(days.end, days: 1));
    }
    if (range == null || !mounted) return;
    setState(() {
      _signedUp = choice;
      _registered = range!;
    });
    await _count();
  }

  Future<void> _chooseLength(_Length choice) async {
    if (choice == _Length.days) {
      final dates = await _pickDays(
        'First and last day of free Premium',
        first: _today,
        last: _today.add(const Duration(days: 730)),
        now: _dates,
      );
      if (dates == null || !mounted) return;
      _dates = dates;
    }
    setState(() => _length = choice);
  }

  /// What will happen, in one or two sentences.
  String _summary(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final people = _people, start = _length == _Length.days ? _dates!.start : _today, end = _end;
    final until = end == null ? 'until you turn it off' : 'until ${loc.formatFullDate(_after(end, days: -1))}';
    final when = start == _today ? '' : 'From ${loc.formatFullDate(start)} ';
    final also = switch (_audience) {
      Audience.everyone => ' New accounts get it too.',
      _ => '',
    };
    if (_audience == Audience.newAccounts) {
      return '${when.isEmpty ? 'Everyone' : '${when}everyone'} who makes an account from then on has Premium, $until.';
    }
    final count = people == null ? 'they have' : '${_accounts(people)} ${people == 1 ? 'has' : 'have'}';
    final sentence = '$when$count Premium for free, $until.$also';
    return sentence[0].toUpperCase() + sentence.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return AdminForm(
      action: 'Turn on free Premium',
      save: _name.text.trim().isEmpty
          ? null
          : (api, token) => api.createFreePremium(
                token,
                name: _name.text.trim(),
                group: _group,
                startsAt: _length == _Length.days && _dates!.start.isAfter(_today) ? _dates!.start : null,
                endsAt: _end,
              ),
      children: [
        adminField(
          _name,
          'Name people see',
          hint: 'Christmas gift',
          maxLength: 60,
          onChanged: () => setState(() {}),
        ),
        Choices(
          'Who gets it',
          {for (final a in Audience.values) a: a.label},
          _audience,
          (v) {
            _audience = v;
            _count();
          },
        ),
        if (_audience == Audience.registered) ...[
          Choices('They signed up', {for (final s in _SignedUp.values) s: s.label}, _signedUp, _chooseSignedUp),
          Text(
            '${loc.formatShortDate(_registered.$1)} to ${loc.formatShortDate(_after(_registered.$2, days: -1))}',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
        if (_audience == Audience.active)
          Choices('They used ScanDoc in the', _activeDays, _active, (v) {
            _active = v;
            _count();
          }),
        Choices('How long', {for (final l in _Length.values) l: l.label}, _length, _chooseLength),
        DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(Icons.card_giftcard, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(child: Text(_summary(context), style: const TextStyle(height: 1.4))),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
