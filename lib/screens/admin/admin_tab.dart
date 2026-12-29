import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models.dart';
import '../../state/membership_store.dart';
import '../../widgets/common.dart';
import 'activity_screen.dart';
import 'admin_common.dart';
import 'ads_screen.dart';
import 'free_premium_screen.dart';
import 'news_screens.dart';
import 'revenue_screen.dart';
import 'users_screen.dart';
import 'vouchers_screen.dart';

/// Account tools for admins and moderators.
class AdminTab extends StatelessWidget {
  const AdminTab({super.key});

  @override
  Widget build(BuildContext context) {
    final user = context.watch<MembershipStore>().user;
    if (user == null) return const SizedBox();
    final theme = Theme.of(context);

    return SafeArea(
      bottom: false,
      child: AdminLoader<Overview>(
        load: (api, token) => api.overview(token),
        builder: (context, data, reload) {
          Widget link(IconData icon, String title, String subtitle, Widget screen) => ListTile(
                leading: Icon(icon),
                title: Text(title),
                subtitle: Text(subtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
                  if (context.mounted) await reload();
                },
              );

          return [
            Text('Admin', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 4),
            Text('Signed in as ${user.role}', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(child: _Count(data.users, data.users == 1 ? 'Account' : 'Accounts')),
                const SizedBox(width: 12),
                Expanded(child: _Count(data.newThisWeek, 'New this week')),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _Count(data.premium, 'Premium')),
                const SizedBox(width: 12),
                Expanded(child: _Count(data.disabled, 'Disabled')),
              ],
            ),
            const SizedBox(height: 24),
            const SectionTitle('Manage'),
            Card(
              child: Column(
                children: [
                  link(Icons.people_outline, 'Users', 'Members and staff: Premium, passwords, status', const UsersScreen()),
                  link(
                    Icons.insights,
                    'Activity',
                    data.unusual == 0
                        ? 'Sign-ups, logins, phones and blocks'
                        : '${data.unusual} unusual this week',
                    const ActivityScreen(),
                  ),
                  link(Icons.receipt_long, 'Subscriptions', 'Who got Premium, and how', const SubscriptionsScreen()),
                  link(Icons.confirmation_number_outlined, 'Vouchers', 'Give away Premium', const VouchersScreen()),
                  if (user.isAdmin)
                    link(
                      Icons.card_giftcard,
                      'Free Premium',
                      'Turn it on or off for everyone or a group',
                      const FreePremiumScreen(),
                    ),
                  if (user.isAdmin) link(Icons.smart_display_outlined, 'Ads', 'Turn each kind on or off', const AdsScreen()),
                  if (user.isAdmin) link(Icons.payments_outlined, 'Revenue', 'Admins only', const RevenueScreen()),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const SectionTitle('Announce'),
            Card(
              child: Column(
                children: [
                  link(Icons.percent, 'Discounts', 'Lower the prices, such as for a holiday', const DiscountsScreen()),
                  link(Icons.campaign_outlined, 'Memos', 'Tell everyone with an account', const ManageMemosScreen()),
                  link(Icons.image_outlined, 'Banners', 'Promotion pictures on the home page', const BannersScreen()),
                  link(Icons.system_update, 'App updates', 'Tell people about a new version', const ReleasesScreen()),
                ],
              ),
            ),
          ];
        },
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.value, this.label);

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$value', style: Theme.of(context).textTheme.headlineMedium),
              Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
      );
}
