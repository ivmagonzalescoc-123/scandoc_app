import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models.dart';
import '../../widgets/glass.dart';
import 'admin_common.dart';

class VouchersScreen extends StatefulWidget {
  const VouchersScreen({super.key});

  @override
  State<VouchersScreen> createState() => _VouchersScreenState();
}

class _VouchersScreenState extends State<VouchersScreen> {
  int _version = 0;

  Future<void> _create() async {
    final options = await showDialog<_VoucherOptions>(context: context, builder: (_) => const _NewVoucherDialog());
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
    _copy(voucher);
  }

  void _copy(Voucher voucher) {
    Clipboard.setData(ClipboardData(text: voucher.code));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${voucher.code} copied')));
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
          load: (api, token, page) => api.vouchers(token, page: page),
          empty: 'No vouchers yet.',
          itemBuilder: (context, voucher, reload) {
            final expires = voucher.expiresAt == null
                ? ''
                : ' · use by ${MaterialLocalizations.of(context).formatMediumDate(voucher.expiresAt!)}';
            final state = voucher.disabled
                ? ' · turned off'
                : voucher.redeemable
                    ? ''
                    : ' · finished';
            return ListTile(
              title: Text(voucher.code, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600)),
              subtitle: Text(
                '${periodLabel(voucher.period)} · used ${voucher.usedCount} of ${voucher.maxUses}$expires$state',
              ),
              onTap: () => _copy(voucher),
              trailing: Switch(
                value: !voucher.disabled,
                onChanged: (on) async {
                  final result = await runAdminAction(
                    context,
                    'Saving…',
                    (api, token) => api.setVoucherDisabled(token, voucher.id, !on),
                  );
                  if (result != null && context.mounted) await reload();
                },
              ),
            );
          },
        ),
      );
}

typedef _VoucherOptions = ({String period, int maxUses, int? validDays});

class _NewVoucherDialog extends StatefulWidget {
  const _NewVoucherDialog();

  @override
  State<_NewVoucherDialog> createState() => _NewVoucherDialogState();
}

class _NewVoucherDialogState extends State<_NewVoucherDialog> {
  final _uses = TextEditingController(text: '1');
  final _days = TextEditingController();
  String _period = 'monthly';

  @override
  void dispose() {
    _uses.dispose();
    _days.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uses = int.tryParse(_uses.text) ?? 0;
    final days = int.tryParse(_days.text);
    final valid = uses >= 1 && uses <= 10000 && (_days.text.isEmpty || (days != null && days >= 1 && days <= 3650));
    final digits = [FilteringTextInputFormatter.digitsOnly];

    return AlertDialog(
      title: const Text('New voucher'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _period,
              decoration: const InputDecoration(labelText: 'Premium length'),
              items: [for (final p in periods) DropdownMenuItem(value: p, child: Text(periodLabel(p)))],
              onChanged: (p) => setState(() => _period = p!),
            ),
            TextField(
              controller: _uses,
              decoration: const InputDecoration(labelText: 'How many people can use it'),
              keyboardType: TextInputType.number,
              inputFormatters: digits,
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _days,
              decoration: const InputDecoration(labelText: 'Must be used within (days)', hintText: 'No limit'),
              keyboardType: TextInputType.number,
              inputFormatters: digits,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: valid
              ? () => Navigator.pop<_VoucherOptions>(context, (period: _period, maxUses: uses, validDays: days))
              : null,
          child: const Text('Create'),
        ),
      ],
    );
  }
}
