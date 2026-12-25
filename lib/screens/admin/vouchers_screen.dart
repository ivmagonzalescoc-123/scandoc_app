import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models.dart';
import '../../services/api.dart';
import '../../services/exporter.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/ticket.dart';
import '../../widgets/voucher.dart';
import 'admin_common.dart';
import 'pick_people_screen.dart';

const _lengths = {'weekly': '1 week', 'monthly': '1 month', 'yearly': '1 year', 'permanent': 'Forever'};

const _statuses = {
  'all': 'All',
  'active': 'Active',
  'partly_used': 'Partly used',
  'fully_used': 'Fully used',
  'given': 'Given to people',
  'ended': 'Off or expired',
};
const _periods = {
  'all': 'Any length',
  'weekly': 'Weekly',
  'monthly': 'Monthly',
  'yearly': 'Yearly',
  'permanent': 'Permanent',
};

const _grey = LinearGradient(colors: [Color(0xFF5B6780), Color(0xFF6B7790)]);

/// The codes as a table for Excel or Google Sheets.
String voucherTable(List<Voucher> vouchers) => [
      'Code,Premium,Status,Used,People,Use by',
      for (final v in vouchers)
        [
          groupCode(v.code),
          _lengths[v.period] ?? periodLabel(v.period),
          v.status,
          v.usedCount,
          v.maxUses,
          v.expiresAt?.toIso8601String().substring(0, 10) ?? '',
        ].join(','),
    ].join('\r\n');

enum _Export { copy, share, save }

class VouchersScreen extends StatefulWidget {
  const VouchersScreen({super.key});

  @override
  State<VouchersScreen> createState() => _VouchersScreenState();
}

class _VouchersScreenState extends State<VouchersScreen> {
  String _status = 'all';
  String _period = 'all';
  int _version = 0;

  /// Vouchers turned on or off since the list was loaded. They change in place,
  /// so a long list doesn't jump back to the top.
  final _changed = <int, Voucher>{};

  void _tell(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _copy(Voucher voucher) {
    final code = groupCode(voucher.code);
    Clipboard.setData(ClipboardData(text: code));
    _tell('$code copied');
  }

  Future<void> _create() async {
    final options = await showGlassSheet<_VoucherOptions>(
      context,
      title: 'New voucher',
      builder: (_) => const [_NewVoucherForm()],
    );
    if (options == null || !mounted) return;
    final people = options.people;
    final voucher = await runAdminAction(
      context,
      people == null ? 'Creating the voucher…' : 'Giving Premium…',
      (api, token) => people == null
          ? api.createVoucher(
              token,
              period: options.period,
              maxUses: options.maxUses,
              validDays: options.validDays,
            )
          : api.giveVoucher(token, period: options.period, userIds: [for (final p in people) p.account.id]),
    );
    if (voucher == null || !mounted) return;
    setState(() => _version++);
    if (people == null) return _open(voucher, isNew: true);
    _tell('Premium given to ${people.length == 1 ? people.single.account.name : peopleCount(people.length)}');
  }

  /// Shows one voucher in full, with what can be done with it.
  Future<void> _open(Voucher voucher, {bool isNew = false}) async {
    final people = voucher.givenTo;
    final toggle = await showGlassSheet<bool>(
      context,
      title: isNew
          ? 'Voucher ready'
          : people == null
              ? 'Voucher'
              : 'Given to ${peopleCount(people.length)}',
      builder: (sheet) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: people != null
                ? [
                    Text(
                      'Premium: ${_lengths[voucher.period]?.toLowerCase()}. It started right away, without a code. '
                      'To change it, open the account under Users.',
                      style: TextStyle(color: Theme.of(sheet).colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    for (final name in people)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        leading: const Icon(Icons.account_circle_outlined),
                        title: Text(name),
                      ),
                  ]
                : [
                    VoucherTicket(voucher),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(sheet, false),
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy code'),
                    ),
                    if (!isNew && !voucher.fullyUsed) ...[
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: () => Navigator.pop(sheet, true),
                        child: Text(voucher.disabled ? 'Turn on' : 'Turn off'),
                      ),
                    ],
                  ],
          ),
        ),
      ],
    );
    if (toggle == null || !mounted) return;
    if (!toggle) return _copy(voucher);
    final result = await runAdminAction(
      context,
      'Saving…',
      (api, token) => api.setVoucherDisabled(token, voucher.id, !voucher.disabled),
    );
    if (result != null && mounted) setState(() => _changed[result.id] = result);
  }

  /// Exports every code in the chosen category, also those not scrolled to yet.
  Future<void> _export() async {
    final vouchers = await runAdminAction(
      context,
      'Getting the codes…',
      (api, token) => api.exportVouchers(token, status: _status, period: _period),
    );
    if (vouchers == null || !mounted) return;
    if (vouchers.isEmpty) {
      return showMessage(context, 'No codes to export', 'These vouchers were given to people directly.');
    }
    final count = vouchers.length == 1 ? '1 code' : '${vouchers.length} codes';
    final choice = await showGlassSheet<_Export>(
      context,
      title: 'Export $count',
      builder: (sheet) => [
        if (vouchers.length >= Api.maxExport)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('These are the newest ones. Choose a category to export the others.'),
          ),
        for (final (choice, icon, title, subtitle) in const [
          (_Export.copy, Icons.copy, 'Copy the codes', 'One on each line, to paste anywhere'),
          (_Export.share, Icons.ios_share, 'Share as a table', 'For Excel or Google Sheets'),
          (_Export.save, Icons.download, 'Save the table on this phone', 'For Excel or Google Sheets'),
        ])
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(subtitle),
            onTap: () => Navigator.pop(sheet, choice),
          ),
      ],
    );
    if (choice == null || !mounted) return;

    if (choice == _Export.copy) {
      await Clipboard.setData(ClipboardData(text: vouchers.map((v) => groupCode(v.code)).join('\n')));
      if (mounted) _tell('$count copied');
      return;
    }
    final name = 'ScanDoc vouchers ${DateTime.now().toIso8601String().substring(0, 10)}.csv';
    final bytes = utf8.encode(voucherTable(vouchers));
    try {
      if (choice == _Export.share) {
        await shareBytes(name, bytes, 'text/csv', title: 'ScanDoc vouchers');
      } else if (await saveBytes(name, bytes, 'text/csv', title: 'Save the vouchers') && mounted) {
        _tell('$count saved');
      }
    } catch (e) {
      if (mounted) showMessage(context, 'That didn’t work', '$e');
    }
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Vouchers')),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _create,
          icon: const Icon(Icons.add),
          label: const Text('New voucher'),
        ),
        body: Column(
          children: [
            FilterChips(choices: _statuses, selected: _status, onSelected: (s) => setState(() => _status = s)),
            FilterChips(choices: _periods, selected: _period, onSelected: (p) => setState(() => _period = p)),
            Expanded(
              child: PagedListView<Voucher>(
                key: ValueKey((_status, _period, _version)),
                cards: false,
                load: (api, token, page) async {
                  final result = await api.vouchers(token, status: _status, period: _period, page: page);
                  if (page == 1) _changed.clear();
                  return result;
                },
                empty: _status == 'all' && _period == 'all'
                    ? 'No vouchers yet. Create a code to share, or give Premium to people directly.'
                    : 'No vouchers here.',
                header: (context, total) => Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          total == 1 ? '1 voucher' : '$total vouchers',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ),
                      if (_status != 'given')
                        TextButton.icon(
                          onPressed: _export,
                          icon: const Icon(Icons.ios_share, size: 18),
                          label: const Text('Export codes'),
                        ),
                    ],
                  ),
                ),
                itemBuilder: (context, loaded, _) {
                  final voucher = _changed[loaded.id] ?? loaded;
                  return _VoucherRow(voucher, onOpen: () => _open(voucher), onCopy: () => _copy(voucher));
                },
              ),
            ),
          ],
        ),
      );
}

/// A voucher in the list: a slim ticket, so many fit on the screen.
class _VoucherRow extends StatelessWidget {
  const _VoucherRow(this.voucher, {required this.onOpen, required this.onCopy});

  final Voucher voucher;
  final VoidCallback onOpen, onCopy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final people = voucher.givenTo;
    final expires = voucher.expiresAt;
    final live = voucher.redeemable || people != null;
    final loc = MaterialLocalizations.of(context);
    // The year only when it could be another one, so the line stays short.
    final soon = expires != null && expires.difference(DateTime.now()).inDays.abs() < 300;
    final details = [
      if (people != null)
        'to ${peopleCount(people.length)}'
      else if (voucher.maxUses > 1)
        voucher.fullyUsed ? 'by ${peopleCount(voucher.maxUses)}' : 'Used ${voucher.usedCount} of ${voucher.maxUses}',
      if (expires != null && !voucher.fullyUsed && !voucher.disabled)
        '${voucher.redeemable ? 'by ' : ''}${soon ? loc.formatShortMonthDay(expires) : loc.formatShortDate(expires)}',
    ].join(' · ');
    final joined = people != null || voucher.fullyUsed ? ' ' : ' · ';

    return SizedBox(
      height: 22 + MediaQuery.textScalerOf(context).scale(38),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 74,
            child: TicketPiece(
              tear: TearSide.right,
              radius: 14,
              gradient: live ? Brand.bed : _grey,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _lengths[voucher.period] ?? periodLabel(voucher.period),
                      style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: TicketPiece(
              tear: TearSide.left,
              radius: 14,
              perforated: true,
              child: InkWell(
                onTap: onOpen,
                borderRadius: const BorderRadius.horizontal(right: Radius.circular(14)),
                child: Padding(
                  padding: const EdgeInsets.only(left: 14, right: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              people == null
                                  ? groupCode(voucher.code)
                                  : people.length > 1
                                      ? '${people.first} and ${people.length - 1} more'
                                      : people.join(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: people == null ? 0.6 : null,
                                color: live ? null : muted,
                              ),
                            ),
                            Text.rich(
                              TextSpan(
                                text: voucher.status,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: live ? scheme.primary : muted,
                                ),
                                children: [
                                  if (details.isNotEmpty)
                                    TextSpan(
                                      text: '$joined$details',
                                      style: TextStyle(fontWeight: FontWeight.w400, color: muted),
                                    ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                      if (voucher.redeemable)
                        IconButton(onPressed: onCopy, icon: const Icon(Icons.copy, size: 19), tooltip: 'Copy code')
                      else
                        const SizedBox(width: 48, child: Icon(Icons.chevron_right, size: 20)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A voucher drawn as a ticket: how long it lasts on the stub, its code and use
/// beside it. The stub turns grey once the code no longer works.
class VoucherTicket extends StatelessWidget {
  const VoucherTicket(this.voucher, {super.key});

  final Voucher voucher;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final expires = voucher.expiresAt;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 96,
            child: TicketPiece(
              tear: TearSide.right,
              gradient: voucher.redeemable ? Brand.bed : _grey,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.workspace_premium, color: Colors.white, size: 26),
                    const SizedBox(height: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _lengths[voucher.period] ?? periodLabel(voucher.period),
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                    ),
                    const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Premium', style: TextStyle(color: Colors.white, fontSize: 13)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: TicketPiece(
              tear: TearSide.left,
              perforated: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        groupCode(voucher.code),
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: voucher.redeemable ? null : muted,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      voucher.status,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: voucher.redeemable ? theme.colorScheme.primary : muted,
                      ),
                    ),
                    Text(
                      'Used ${voucher.usedCount} of ${voucher.maxUses}',
                      style: TextStyle(fontSize: 13, color: muted),
                    ),
                    if (expires != null)
                      Text(
                        'Use by ${MaterialLocalizations.of(context).formatShortDate(expires)}',
                        style: TextStyle(fontSize: 13, color: muted),
                      ),
                    if (voucher.maxUses > 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(
                          value: voucher.usedCount / voucher.maxUses,
                          minHeight: 5,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// [people] get it directly; without them it is a code to share.
typedef _VoucherOptions = ({String period, int maxUses, int? validDays, List<ManagedUser>? people});

class _NewVoucherForm extends StatefulWidget {
  const _NewVoucherForm();

  @override
  State<_NewVoucherForm> createState() => _NewVoucherFormState();
}

class _NewVoucherFormState extends State<_NewVoucherForm> {
  final _uses = TextEditingController(text: '1');
  final _days = TextEditingController();
  String _period = 'monthly';
  bool _direct = false;
  List<ManagedUser> _people = [];

  @override
  void dispose() {
    _uses.dispose();
    _days.dispose();
    super.dispose();
  }

  void _addUses(int change) {
    final uses = ((int.tryParse(_uses.text) ?? 0) + change).clamp(1, 10000);
    setState(() => _uses.text = '$uses');
  }

  Future<void> _choose() async {
    final people = await Navigator.of(context).push(
      MaterialPageRoute<List<ManagedUser>>(
        fullscreenDialog: true,
        builder: (_) => PickPeopleScreen(chosen: _people),
      ),
    );
    if (people != null && mounted) setState(() => _people = people);
  }

  /// Who gets it: the chosen people, without a code.
  List<Widget> _peopleFields() => [
        const Text('Who gets it', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(
          'Their Premium starts right away. They don’t need a code.',
          style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        if (_people.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final person in _people.take(6))
                  InputChip(
                    label: Text(person.account.name),
                    onDeleted: () => setState(() => _people = [..._people]..remove(person)),
                  ),
                if (_people.length > 6) Text('and ${_people.length - 6} more'),
              ],
            ),
          ),
        OutlinedButton.icon(
          onPressed: _choose,
          icon: const Icon(Icons.group_add_outlined),
          label: Text(_people.isEmpty ? 'Choose people' : 'Change'),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _people.isEmpty
              ? null
              : () => Navigator.pop<_VoucherOptions>(
                    context,
                    (period: _period, maxUses: _people.length, validDays: null, people: _people),
                  ),
          child: Text(_people.isEmpty ? 'Give Premium' : 'Give Premium to ${peopleCount(_people.length)}'),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final uses = int.tryParse(_uses.text) ?? 0;
    final days = int.tryParse(_days.text);
    final usesOk = uses >= 1 && uses <= 10000;
    final daysOk = _days.text.isEmpty || (days != null && days >= 1 && days <= 3650);
    final digits = [FilteringTextInputFormatter.digitsOnly];

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, icon: Icon(Icons.confirmation_number_outlined), label: Text('Code to share')),
              ButtonSegment(value: true, icon: Icon(Icons.group_outlined), label: Text('Chosen people')),
            ],
            selected: {_direct},
            onSelectionChanged: (s) => setState(() => _direct = s.first),
          ),
          const SizedBox(height: 20),
          const Text('Gives Premium for', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final p in periods)
                ChoiceChip(
                  label: Text(_lengths[p]!),
                  selected: _period == p,
                  onSelected: (_) => setState(() => _period = p),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (_direct) ..._peopleFields() else ...[
            const Text('How many people can use it', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton.filledTonal(
                  onPressed: uses > 1 ? () => _addUses(-1) : null,
                  icon: const Icon(Icons.remove),
                  tooltip: 'One fewer',
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _uses,
                    textAlign: TextAlign.center,
                    decoration: InputDecoration(errorText: usesOk ? null : 'From 1 to 10000'),
                    keyboardType: TextInputType.number,
                    inputFormatters: digits,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: uses < 10000 ? () => _addUses(1) : null,
                  icon: const Icon(Icons.add),
                  tooltip: 'One more',
                ),
              ],
            ),
            const SizedBox(height: 20),
            const Text('Must be used within', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final (label, value) in const [('No limit', ''), ('7 days', '7'), ('30 days', '30'), ('90 days', '90')])
                  ChoiceChip(
                    label: Text(label),
                    selected: _days.text == value,
                    onSelected: (_) => setState(() => _days.text = value),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _days,
              decoration: InputDecoration(
                labelText: 'Or type the number of days',
                errorText: daysOk ? null : 'From 1 to 3650',
              ),
              keyboardType: TextInputType.number,
              inputFormatters: digits,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: usesOk && daysOk
                  ? () => Navigator.pop<_VoucherOptions>(context, (period: _period, maxUses: uses, validDays: days, people: null))
                  : null,
              child: const Text('Create voucher'),
            ),
          ],
        ],
      ),
    );
  }
}
