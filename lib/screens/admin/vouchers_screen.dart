import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models.dart';
import '../../theme.dart';
import '../../widgets/glass.dart';
import '../../widgets/ticket.dart';
import '../../widgets/voucher.dart';
import 'admin_common.dart';

const _lengths = {'weekly': '1 week', 'monthly': '1 month', 'yearly': '1 year', 'permanent': 'Forever'};

void _copy(BuildContext context, Voucher voucher) {
  final code = groupCode(voucher.code);
  Clipboard.setData(ClipboardData(text: code));
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$code copied')));
}

class VouchersScreen extends StatefulWidget {
  const VouchersScreen({super.key});

  @override
  State<VouchersScreen> createState() => _VouchersScreenState();
}

class _VouchersScreenState extends State<VouchersScreen> {
  int _version = 0;

  Future<void> _create() async {
    final options = await showGlassSheet<_VoucherOptions>(
      context,
      title: 'New voucher',
      builder: (_) => const [_NewVoucherForm()],
    );
    if (options == null || !mounted) return;
    final voucher = await runAdminAction(
      context,
      'Creating the voucher…',
      (api, token) => api.createVoucher(
        token,
        period: options.period,
        maxUses: options.maxUses,
        validDays: options.validDays,
      ),
    );
    if (voucher == null || !mounted) return;
    setState(() => _version++);
    final copy = await showGlassSheet<bool>(
      context,
      title: 'Voucher ready',
      builder: (sheet) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VoucherTicket(voucher),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.pop(sheet, true),
                icon: const Icon(Icons.copy),
                label: const Text('Copy code'),
              ),
            ],
          ),
        ),
      ],
    );
    if (copy == true && mounted) _copy(context, voucher);
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Vouchers')),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _create,
          icon: const Icon(Icons.add),
          label: const Text('New voucher'),
        ),
        body: PagedListView<Voucher>(
          key: ValueKey(_version),
          cards: false,
          load: (api, token, page) => api.vouchers(token, page: page),
          empty: 'No vouchers yet. Create one and send its code to someone to give them Premium.',
          itemBuilder: (context, voucher, reload) => VoucherTicket(
            voucher,
            onCopy: () => _copy(context, voucher),
            onToggle: (on) async {
              final result = await runAdminAction(
                context,
                'Saving…',
                (api, token) => api.setVoucherDisabled(token, voucher.id, !on),
              );
              if (result != null && context.mounted) await reload();
            },
          ),
        ),
      );
}

/// A voucher drawn as a ticket: how long it lasts on the stub, its code and use
/// beside it. The stub turns grey once the code no longer works.
class VoucherTicket extends StatelessWidget {
  const VoucherTicket(this.voucher, {super.key, this.onCopy, this.onToggle});

  final Voucher voucher;
  final VoidCallback? onCopy;
  final ValueChanged<bool>? onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final expires = voucher.expiresAt;
    final status = voucher.disabled
        ? 'Turned off'
        : voucher.redeemable
            ? 'Active'
            : voucher.usedCount >= voucher.maxUses
                ? 'Fully used'
                : 'Expired';

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 96,
            child: TicketPiece(
              tear: TearSide.right,
              gradient: voucher.redeemable
                  ? Brand.bed
                  : const LinearGradient(colors: [Color(0xFF5B6780), Color(0xFF6B7790)]),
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
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: FittedBox(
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
                        ),
                        if (onCopy != null)
                          IconButton(onPressed: onCopy, icon: const Icon(Icons.copy, size: 20), tooltip: 'Copy code'),
                      ],
                    ),
                    Text(
                      'Used ${voucher.usedCount} of ${voucher.maxUses}',
                      style: TextStyle(fontSize: 13, color: muted),
                    ),
                    if (expires != null)
                      Text(
                        'Use by ${MaterialLocalizations.of(context).formatMediumDate(expires)}',
                        style: TextStyle(fontSize: 13, color: muted),
                      ),
                    if (voucher.maxUses > 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 8, right: 8),
                        child: LinearProgressIndicator(
                          value: voucher.usedCount / voucher.maxUses,
                          minHeight: 5,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    if (onToggle != null)
                      MergeSemantics(
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                status,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: voucher.redeemable ? theme.colorScheme.primary : muted,
                                ),
                              ),
                            ),
                            Switch(value: !voucher.disabled, onChanged: onToggle),
                          ],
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

typedef _VoucherOptions = ({String period, int maxUses, int? validDays});

class _NewVoucherForm extends StatefulWidget {
  const _NewVoucherForm();

  @override
  State<_NewVoucherForm> createState() => _NewVoucherFormState();
}

class _NewVoucherFormState extends State<_NewVoucherForm> {
  final _uses = TextEditingController(text: '1');
  final _days = TextEditingController();
  String _period = 'monthly';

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
                ? () => Navigator.pop<_VoucherOptions>(context, (period: _period, maxUses: uses, validDays: days))
                : null,
            child: const Text('Create voucher'),
          ),
        ],
      ),
    );
  }
}
