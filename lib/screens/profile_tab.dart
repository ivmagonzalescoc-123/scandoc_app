import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../models.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import 'auth_screen.dart';

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  bool _cancelling = false;

  Future<void> _editName(String current) async {
    final name = await promptText(context, title: 'Name', initial: current);
    if (name == null || name.trim().isEmpty || name.trim() == current || !mounted) return;
    try {
      await context.read<MembershipStore>().updateName(name);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not update name', '$e');
    }
  }

  Future<void> _cancel() async {
    final ok = await confirm(
      context,
      title: 'Cancel Premium?',
      body: 'Your documents stay on this device, but editing will be locked and new PDFs will include the watermark.',
      action: 'Cancel Premium',
      cancel: 'Keep Premium',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _cancelling = true);
    try {
      await context.read<MembershipStore>().cancel();
    } catch (e) {
      if (mounted) showMessage(context, 'Could not cancel', '$e');
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  Future<void> _signOut(bool premium) async {
    final ok = await confirm(
      context,
      title: 'Log out?',
      body: premium
          ? 'Your documents stay on this device. Premium features stay locked until you log in again.'
          : 'Your documents stay on this device.',
      action: 'Log out',
      destructive: true,
    );
    if (ok && mounted) await context.read<MembershipStore>().signOut();
  }

  @override
  Widget build(BuildContext context) {
    final membership = context.watch<MembershipStore>();
    final docs = context.watch<DocumentsStore>().documents;
    final user = membership.user;
    final premium = membership.isPremium && !freeForAll;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final loc = MaterialLocalizations.of(context);
    final pageCount = docs.fold<int>(0, (sum, d) => sum + d.pages.length);
    final initials = (user?.name ?? '')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();

    final content = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Profile', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 20),
        if (user != null) ...[
          Row(
            children: [
              CircleAvatar(
                radius: 32,
                backgroundColor: premium ? premiumColor : theme.colorScheme.primary,
                child: Text(
                  initials.isEmpty ? '?' : initials,
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(user.name, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    if (user.isStaff) Text(periodLabel(user.role), style: TextStyle(color: muted)),
                    if (!freeForAll) const SizedBox(height: 4),
                    if (!freeForAll)
                      premium ? const PremiumBadge(small: true) : Text('Free plan', style: TextStyle(color: muted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const SectionTitle('Account'),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('Name'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [Text(user.name, style: TextStyle(color: muted)), const Icon(Icons.chevron_right)],
                  ),
                  onTap: () => _editName(user.name),
                ),
                const Divider(height: 1),
                ListTile(title: const Text('Email'), trailing: Text(user.email, style: TextStyle(color: muted))),
              ],
            ),
          ),
          if (membership.syncedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Last checked online ${loc.formatShortDate(membership.syncedAt!)} '
                '${loc.formatTimeOfDay(TimeOfDay.fromDateTime(membership.syncedAt!))}. Pull down to check again.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
        ] else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Using ScanDoc offline', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(
                    freeForAll
                        ? 'Every feature is free and works without an account.'
                        : 'No account needed to scan and save PDFs. Log in or sign up to upgrade to Premium. '
                            'That step needs an internet connection, and Premium keeps working offline afterwards.',
                    style: TextStyle(color: muted, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const AuthScreen()),
                    ),
                    child: const Text('Log in or sign up'),
                  ),
                ],
              ),
            ),
          ),
        if (!freeForAll) ...[
          const SizedBox(height: 24),
          const SectionTitle('Membership'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: premium
                    ? [
                        Row(
                          children: [
                            const Icon(Icons.workspace_premium, color: premiumColor),
                            const SizedBox(width: 8),
                            Text(
                              'Premium · ${periodLabel(user!.period)}',
                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          user.isPermanent ? 'Never expires' : 'Active until ${loc.formatMediumDate(user.expiresAt!)}',
                          style: TextStyle(color: muted),
                        ),
                        const SizedBox(height: 16),
                        if (!user.isPermanent) ...[
                          OutlinedButton(
                            onPressed: () => redeemVoucher(context),
                            child: const Text('Redeem a voucher'),
                          ),
                          const SizedBox(height: 8),
                        ],
                        OutlinedButton(
                          onPressed: _cancelling ? null : _cancel,
                          style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
                          child: _cancelling
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Text('Cancel Premium'),
                        ),
                      ]
                    : [
                        Text('Free plan', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text(
                          'Scan and save PDFs with a small watermark. Upgrade to edit pages, import PDFs and export '
                          'without the watermark.',
                          style: TextStyle(color: muted, height: 1.4),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => openUpgradeOrLogin(context),
                          style: FilledButton.styleFrom(backgroundColor: premiumColor),
                          icon: const Icon(Icons.workspace_premium),
                          label: const Text('Upgrade to Premium'),
                        ),
                        if (user != null)
                          TextButton(
                            onPressed: () => redeemVoucher(context),
                            child: const Text('Redeem a voucher'),
                          ),
                      ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        const SectionTitle('On this device'),
        Row(
          children: [
            Expanded(child: _Stat(docs.length, docs.length == 1 ? 'Document' : 'Documents')),
            const SizedBox(width: 16),
            Expanded(child: _Stat(pageCount, pageCount == 1 ? 'Page' : 'Pages')),
          ],
        ),
        if (user != null) ...[
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () => _signOut(premium),
            icon: const Icon(Icons.logout),
            label: const Text('Log out'),
          ),
        ],
      ],
    );

    return SafeArea(
      bottom: false,
      child: user == null ? content : RefreshIndicator(onRefresh: membership.refresh, child: content),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$value', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
            Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}
