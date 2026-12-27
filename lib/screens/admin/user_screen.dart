import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models.dart';
import '../../services/api.dart';
import '../../state/membership_store.dart';
import '../../widgets/glass.dart';
import '../../widgets/common.dart';
import 'activity_screen.dart';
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

  Future<void> _rename(BuildContext context, ApiUser account, Future<void> Function() reload) async {
    final name = await promptName(context, account);
    if (name == null || !context.mounted) return;
    await _run(context, reload, (api, token) => api.setName(token, userId, name));
  }

  Future<void> _resetPassword(BuildContext context, ApiUser account) async {
    final ok = await confirm(
      context,
      title: 'Reset this password?',
      body: 'The current password of ${account.name} stops working, and every device is logged out.',
      action: 'Reset',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    final password = await runAdminAction(
      context,
      'Creating a password…',
      (api, token) => api.resetPassword(token, userId),
    );
    if (password == null || !context.mounted) return;
    final copy = await showGlassSheet<bool>(
      context,
      title: 'New password',
      builder: (sheet) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                  child: SelectableText(
                    password,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Send it to ${account.name} (${account.email}) now. It is shown only once, and can be changed '
                'under Settings after logging in.',
                style: TextStyle(color: Theme.of(sheet).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.pop(sheet, true),
                icon: const Icon(Icons.copy),
                label: const Text('Copy password'),
              ),
            ],
          ),
        ),
      ],
    );
    if (copy != true) return;
    await Clipboard.setData(ClipboardData(text: password));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Password copied')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = context.select<MembershipStore, bool>((m) => m.user?.isAdmin ?? false);
    final myId = context.select<MembershipStore, int?>((m) => m.user?.id);
    final loc = MaterialLocalizations.of(context);

    return AppScaffold(
      appBar: AppBar(title: const Text('Account')),
      body: AdminLoader<UserDetails>(
        load: (api, token) => api.userDetails(token, userId),
        builder: (context, data, reload) {
          final user = data.user;
          final account = user.account;
          final plan = !account.isPremium
              ? 'Free'
              : account.isPermanent
                  ? 'Permanent Premium'
                  : '${periodLabel(account.period)} Premium until ${loc.formatShortDate(account.expiresAt!.toLocal())}';

          return [
            Text(account.name, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 16),
            Card(
              child: Column(
                children: [
                  ListTile(
                    title: const Text('Name'),
                    subtitle: Text(account.name),
                    trailing: user.canManage ? const Icon(Icons.edit_outlined) : null,
                    onTap: user.canManage ? () => _rename(context, account, reload) : null,
                  ),
                  const Divider(),
                  ListTile(
                    title: const Text('Email'),
                    subtitle: SelectableText(account.email),
                    trailing: Text(user.emailVerified ? 'Checked' : 'Not checked'),
                  ),
                  if (account.phone != null) ...[
                    const Divider(),
                    ListTile(title: const Text('Mobile number'), subtitle: SelectableText(account.phone!)),
                  ],
                  if (user.canManage) ...[
                    const Divider(),
                    ListTile(
                      title: const Text('Reset password'),
                      subtitle: const Text('Creates a random one for you to send'),
                      trailing: const Icon(Icons.key_outlined),
                      onTap: () => _resetPassword(context, account),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Column(
                children: [
                  ListTile(
                    title: const Text('Plan'),
                    subtitle: Text(data.freePremium == null ? plan : '$plan\nNow also free Premium: ${data.freePremium}'),
                  ),
                  ListTile(
                    title: const Text('Price for this person'),
                    subtitle: Text([
                      for (final MapEntry(:key, value: p) in data.prices.entries)
                        '${periodLabel(key)} ${pesos(p.price)}${p.isDiscounted ? ' (${p.offer}, ${p.percent}% off)' : ''}',
                    ].join('\n')),
                  ),
                  ListTile(title: const Text('Role'), subtitle: Text(user.roleLabel)),
                  ListTile(title: const Text('Status'), subtitle: Text(user.disabled ? 'Disabled' : 'Active')),
                  if (user.createdAt != null)
                    ListTile(title: const Text('Registered'), subtitle: Text(loc.formatShortDate(user.createdAt!))),
                  if (user.lastSeen != null)
                    ListTile(title: const Text('Last seen'), subtitle: Text(formatWhen(context, user.lastSeen!))),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (user.canManage) ...[
              FilledButton.icon(
                style: premiumButton,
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
              const SizedBox(height: 8),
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
                      'user': 'Member: no staff tools',
                      'moderator': 'Moderator: manages users and vouchers',
                      'admin': 'Admin: full access, including revenue',
                    });
                    if (role == null || role == account.role || !context.mounted) return;
                    await _run(context, reload, (api, token) => api.setRole(token, userId, role));
                  },
                  child: const Text('Change role'),
                ),
              const SizedBox(height: 8),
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
              Text(
                account.id == myId
                    ? 'This is your account. You can change it under Profile and Settings.'
                    : user.mainAdmin
                        ? 'This is the main admin. Nobody else can change this account.'
                        : 'Only admins can change the accounts of staff.',
              ),
            if (data.devices.isNotEmpty) ...[
              const SizedBox(height: 24),
              const SectionTitle('Phones'),
              Card(
                child: Column(
                  children: [
                    for (final device in data.devices)
                      ListTile(
                        leading: Icon(device.block == null ? Icons.phone_android : Icons.block),
                        title: Text(device.name),
                        subtitle: Text(
                          '${device.ip ?? 'Unknown address'}\n'
                          '${device.block == null ? 'Last used:' : 'Blocked. Last used:'} ${formatWhen(context, device.lastSeen)}',
                        ),
                        isThreeLine: true,
                        trailing: !user.canManage
                            ? null
                            : TextButton(
                                onPressed: () async {
                                  final changed = device.block != null
                                      ? await unblock(context, device.block!)
                                      : await blockVisitor(context, device: true, value: device.device);
                                  if (changed && context.mounted) await reload();
                                },
                                child: Text(device.block == null ? 'Block' : 'Unblock'),
                              ),
                      ),
                  ],
                ),
              ),
            ],
            if (data.activities.isNotEmpty) ...[
              const SizedBox(height: 24),
              const SectionTitle('Recent activity'),
              Card(
                child: Column(
                  children: [
                    for (final activity in data.activities)
                      ActivityTile(
                        activity,
                        showUser: false,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => ActivityDetailScreen(id: activity.id)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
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
