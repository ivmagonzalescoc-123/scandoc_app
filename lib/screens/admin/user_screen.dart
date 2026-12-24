import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models.dart';
import '../../services/api.dart';
import '../../state/membership_store.dart';
import '../../widgets/glass.dart';
import '../../widgets/common.dart';
import 'admin_common.dart';

/// One account: its Premium, status, role and history.
class UserScreen extends StatelessWidget {
  const UserScreen({super.key, required this.userId});

  final int userId;

  Future<String?> _choose(BuildContext context, String title, Map<String, String> options) => showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(title),
          children: [
            for (final MapEntry(:key, :value) in options.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, key),
                child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(value)),
              ),
          ],
        ),
      );

  Future<void> _run(
    BuildContext context,
    Future<void> Function() reload,
    Future<ManagedUser> Function(Api api, String token) action,
  ) async {
    final result = await runAdminAction(context, 'Saving…', action);
    if (result != null && context.mounted) await reload();
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = context.select<MembershipStore, bool>((m) => m.user?.isAdmin ?? false);
    final loc = MaterialLocalizations.of(context);

    return AppScaffold(
      appBar: AppBar(title: const Text('Account')),
      body: AdminLoader<({ManagedUser user, List<SubscriptionEvent> events})>(
        load: (api, token) => api.userDetails(token, userId),
        builder: (context, data, reload) {
          final user = data.user;
          final account = user.account;
          final plan = !account.isPremium
              ? 'Free'
              : account.isPermanent
                  ? 'Permanent Premium'
                  : '${periodLabel(account.period)} Premium until ${loc.formatMediumDate(account.expiresAt!.toLocal())}';

          return [
            Text(account.name, style: Theme.of(context).textTheme.headlineSmall),
            SelectableText(account.email),
            const SizedBox(height: 16),
            Card(
              child: Column(
                children: [
                  ListTile(title: const Text('Plan'), subtitle: Text(plan)),
                  ListTile(title: const Text('Role'), subtitle: Text(periodLabel(account.role))),
                  ListTile(title: const Text('Status'), subtitle: Text(user.disabled ? 'Disabled' : 'Active')),
                  if (user.createdAt != null)
                    ListTile(title: const Text('Joined'), subtitle: Text(loc.formatMediumDate(user.createdAt!))),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (user.canManage) ...[
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB45309)),
                icon: const Icon(Icons.workspace_premium),
                label: Text(account.isPremium ? 'Add time or make permanent' : 'Upgrade to Premium'),
                onPressed: () async {
                  final period = await _choose(context, 'Give Premium', {
                    'weekly': '1 week',
                    'monthly': '1 month',
                    'yearly': '1 year',
                    'permanent': 'Permanent',
                  });
                  if (period == null || !context.mounted) return;
                  await _run(context, reload, (api, token) => api.setPlan(token, userId, period));
                },
              ),
              if (account.isPremium)
                OutlinedButton(
                  onPressed: () async {
                    final ok = await confirm(
                      context,
                      title: 'Downgrade to Free?',
                      body: 'Premium ends now, and any time left is lost.',
                      action: 'Downgrade',
                      destructive: true,
                    );
                    if (!ok || !context.mounted) return;
                    await _run(context, reload, (api, token) => api.setPlan(token, userId, 'free'));
                  },
                  child: const Text('Downgrade to Free'),
                ),
              if (isAdmin)
                OutlinedButton(
                  onPressed: () async {
                    final role = await _choose(context, 'Change role', {
                      'user': 'User',
                      'moderator': 'Moderator: manages users and vouchers',
                      'admin': 'Admin: full access, including revenue',
                    });
                    if (role == null || role == account.role || !context.mounted) return;
                    await _run(context, reload, (api, token) => api.setRole(token, userId, role));
                  },
                  child: const Text('Change role'),
                ),
              OutlinedButton(
                style: user.disabled
                    ? null
                    : OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                onPressed: () async {
                  if (!user.disabled) {
                    final ok = await confirm(
                      context,
                      title: 'Disable this account?',
                      body: '${account.name} will be logged out and can’t log in until you enable the account again.',
                      action: 'Disable',
                      destructive: true,
                    );
                    if (!ok || !context.mounted) return;
                  }
                  await _run(context, reload, (api, token) => api.setDisabled(token, userId, !user.disabled));
                },
                child: Text(user.disabled ? 'Enable account' : 'Disable account'),
              ),
            ] else
              const Text('You can’t change this account.'),
            const SizedBox(height: 24),
            const SectionTitle('Premium history'),
            if (data.events.isEmpty) const Text('None yet.'),
            for (final event in data.events) EventTile(event, showUser: false),
          ];
        },
      ),
    );
  }
}
