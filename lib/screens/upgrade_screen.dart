import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import 'auth_screen.dart';

/// Placeholder prices. With real in-app purchases, read prices from the store
/// so they match the user's country and currency.
const _plans = [
  (id: 'monthly', title: 'Monthly', price: '\$4.99 / month', note: 'Cancel anytime'),
  (id: 'yearly', title: 'Yearly', price: '\$39.99 / year', note: 'Save 33%'),
];

const _features = [
  ('Single and batch scanning', true),
  ('Automatic edge detection and crop', true),
  ('Paper size and margins', true),
  ('Save and share PDFs', true),
  ('Searchable text in PDFs', true),
  ('PDFs without watermark', false),
  ('Remove, reorder and rotate pages', false),
  ('Cut pages into a new document', false),
  ('Append scans and import PDFs', false),
];

class UpgradeScreen extends StatefulWidget {
  const UpgradeScreen({super.key});

  @override
  State<UpgradeScreen> createState() => _UpgradeScreenState();
}

class _UpgradeScreenState extends State<UpgradeScreen> {
  String _choice = 'yearly';
  bool _busy = false;

  Future<void> _subscribe() async {
    setState(() => _busy = true);
    try {
      await context.read<MembershipStore>().upgrade(_choice);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Welcome to Premium'),
          content: const Text('Editing is unlocked and your PDFs no longer have a watermark.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showMessage(context, 'Upgrade failed', '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final membership = context.watch<MembershipStore>();
    final user = membership.user;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return Scaffold(
      appBar: AppBar(title: const Text('ScanDoc Premium')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 8),
          const CircleAvatar(
            radius: 34,
            backgroundColor: premiumColor,
            child: Icon(Icons.workspace_premium, size: 36, color: Colors.white),
          ),
          const SizedBox(height: 12),
          Text(
            'Do more with your scans',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            'Edit pages and export clean PDFs without the watermark.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: Text('FEATURE', style: TextStyle(fontSize: 12, color: muted))),
                      SizedBox(width: 64, child: Text('FREE', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: muted))),
                      const SizedBox(
                        width: 64,
                        child: Text('PREMIUM', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: premiumColor)),
                      ),
                    ],
                  ),
                  for (final (label, free) in _features) ...[
                    const Divider(height: 16),
                    Row(
                      children: [
                        Expanded(child: Text(label)),
                        SizedBox(
                          width: 64,
                          child: free
                              ? Icon(Icons.check_circle, size: 18, color: theme.colorScheme.primary)
                              : Text('—', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                        ),
                        const SizedBox(width: 64, child: Icon(Icons.check_circle, size: 18, color: premiumColor)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (membership.isPremium)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const PremiumBadge(),
                    const SizedBox(height: 8),
                    Text(
                      user!.isPermanent
                          ? 'You’re on permanent Premium.'
                          : 'You’re on Premium (${periodLabel(user.period)}) until '
                              '${MaterialLocalizations.of(context).formatMediumDate(user.expiresAt!)}.',
                    ),
                  ],
                ),
              ),
            )
          else ...[
            Row(
              children: [
                for (final p in _plans) ...[
                  if (p != _plans.first) const SizedBox(width: 12),
                  Expanded(
                    child: InkWell(
                      onTap: () => setState(() => _choice = p.id),
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: _choice == p.id ? premiumColor : theme.colorScheme.outlineVariant,
                            width: _choice == p.id ? 2 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(p.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text(p.price, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text(
                              p.note,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _choice == p.id ? premiumColor : muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            if (user != null) ...[
              FilledButton.icon(
                onPressed: _busy ? null : _subscribe,
                style: FilledButton.styleFrom(backgroundColor: premiumColor),
                icon: _busy
                    ? const SizedBox(
                        width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.workspace_premium),
                label: const Text('Subscribe'),
              ),
              TextButton(
                onPressed: _busy ? null : () => redeemVoucher(context),
                child: const Text('I have a voucher'),
              ),
              const SizedBox(height: 8),
              Text(
                'Signed in as ${user.email}. Upgrading needs an internet connection. After that, Premium works offline.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ] else ...[
              FilledButton.icon(
                onPressed: () => Navigator.of(context).pushReplacement(
                  MaterialPageRoute<void>(
                    fullscreenDialog: true,
                    builder: (_) => const AuthScreen(thenUpgrade: true),
                  ),
                ),
                style: FilledButton.styleFrom(backgroundColor: premiumColor),
                icon: const Icon(Icons.workspace_premium),
                label: const Text('Log in or sign up to upgrade'),
              ),
              const SizedBox(height: 8),
              Text(
                'Your Premium membership is linked to your account, so it also works on your other devices. '
                'Logging in needs an internet connection.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
