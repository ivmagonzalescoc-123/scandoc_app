import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/membership_store.dart';
import '../state/news_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/news.dart';
import '../widgets/voucher.dart';
import 'auth_screen.dart';

const _plans = [
  (id: 'monthly', title: 'Monthly', per: 'month'),
  (id: 'yearly', title: 'Yearly', per: 'year'),
];

const _features = [
  ('Scan one page or many, and add more later', true),
  ('Automatic edge detection', true),
  ('Crop, rotate and delete pages', true),
  ('Every filter', true),
  ('ID card, receipt and QR code scanning', true),
  ('Import PDFs, and join them into one', true),
  ('Merge documents', true),
  ('Download and share as pictures', true),
  ('PDFs with searchable text', true),
  ('PDF with a password', true),
  ('Your own watermark and page numbers', true),
  ('No ads, and no ScanDoc watermark', false),
  ('Save as Word and PowerPoint', false),
  ('Draw, highlight, type and sign without ads', false),
  ('Translate pages without ads', false),
  ('ID photos, with a face check and digital suits', false),
  ('Attach images, ID photos and scanned IDs', false),
  ('Book and whiteboard scanning', false),
  ('Brightness, contrast and sharpness', false),
  ('Reorder pages, cut into a new document', false),
];

class UpgradeScreen extends StatefulWidget {
  const UpgradeScreen({super.key});

  @override
  State<UpgradeScreen> createState() => _UpgradeScreenState();
}

class _UpgradeScreenState extends State<UpgradeScreen> {
  String _choice = 'yearly';

  @override
  Widget build(BuildContext context) {
    final membership = context.watch<MembershipStore>();
    final user = membership.user;
    final prices = context.watch<NewsStore>().prices;
    final chosen = prices[_choice]!;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return AppScaffold(
      appBar: AppBar(title: const Text('ScanDoc Premium')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 8),
          Text(
            'Do more with your scans',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: 6),
          Text(
            'Every filter and editing tool, and clean PDFs without watching ads.',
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
                      Expanded(child: Text('What you get', style: TextStyle(fontSize: 13, color: muted))),
                      SizedBox(width: 64, child: Text('Free', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: muted))),
                      SizedBox(
                        width: 64,
                        child: Text('Premium', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: premiumText(context))),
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
                              : Icon(Icons.remove, size: 18, color: muted, semanticLabel: 'Not included'),
                        ),
                        SizedBox(width: 64, child: Icon(Icons.check_circle, size: 18, color: premiumText(context))),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const FreePremiumOffer(),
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
                          : user.isFree
                              ? '${user.freeName ?? 'ScanDoc'}: Premium is free for you ${untilDay(context, user.premiumUntil)}.'
                              : 'You’re on Premium (${periodLabel(user.period)}) until '
                                  '${MaterialLocalizations.of(context).formatShortDate(user.expiresAt!)}.',
                    ),
                  ],
                ),
              ),
            )
          else ...[
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                            color: GlassStyle.of(context).fill,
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
                              if (prices[p.id]!.isDiscounted)
                                Text(
                                  pesos(prices[p.id]!.full),
                                  semanticsLabel: 'Instead of ${pesos(prices[p.id]!.full)}',
                                  style: TextStyle(color: muted, decoration: TextDecoration.lineThrough),
                                ),
                              Text(
                                '${pesos(prices[p.id]!.price)} / ${p.per}',
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                prices[p.id]!.isDiscounted ? '${prices[p.id]!.percent}% off' : 'No automatic renewal',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _choice == p.id ? premiumText(context) : muted,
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
            ),
            const SizedBox(height: 12),
            Text(
              !chosen.isDiscounted
                  ? '${pesos(chosen.price)} for one ${_choice == 'monthly' ? 'month' : 'year'} of Premium.'
                  : '${chosen.offer}: ${pesos(chosen.price)} instead of ${pesos(chosen.full)}'
                      '${chosen.endsAt == null ? '.' : ', until ${MaterialLocalizations.of(context).formatShortDate(chosen.endsAt!.subtract(const Duration(seconds: 1)))}.'}',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w600, color: premiumText(context)),
            ),
            const SizedBox(height: 16),
            if (user != null) ...[
              FilledButton.icon(
                onPressed: () => redeemVoucher(context, plan: _plans.firstWhere((p) => p.id == _choice).title),
                style: premiumButton,
                icon: const Icon(Icons.confirmation_number_outlined),
                label: const Text('Get Premium with a voucher'),
              ),
              const SizedBox(height: 8),
              Text(
                'Signed in as ${user.email}. Using a voucher needs an internet connection. After that, Premium works offline.',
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
                style: premiumButton,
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
