import 'package:flutter/material.dart';

import '../../models.dart';
import '../../widgets/glass.dart';
import '../../widgets/common.dart';
import 'admin_common.dart';
import 'user_screen.dart';

class SubscriptionsScreen extends StatelessWidget {
  const SubscriptionsScreen({super.key});

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Subscriptions')),
        body: PagedListView<SubscriptionEvent>(
          load: (api, token, page) => api.subscriptions(token, page: page),
          empty: 'Nobody has had Premium yet.',
          itemBuilder: (context, event, reload) => EventTile(
            event,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => UserScreen(userId: event.userId)),
            ),
          ),
        ),
      );
}

/// What customers paid. The server only answers admins.
class RevenueScreen extends StatelessWidget {
  const RevenueScreen({super.key});

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Revenue')),
        body: AdminLoader<Revenue>(
          load: (api, token) => api.revenue(token),
          builder: (context, data, _) => [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Total'),
                    Text(
                      data.format(data.totalCents),
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    Text('${data.purchases} ${data.purchases == 1 ? 'purchase' : 'purchases'}'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            const SectionTitle('Last 6 months'),
            Card(
              child: Column(
                children: [
                  for (final m in data.months)
                    ListTile(
                      title: Text(MaterialLocalizations.of(context).formatMonthYear(DateTime.parse('${m.month}-01'))),
                      trailing: Text(data.format(m.cents)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text('Vouchers and upgrades by staff are free, so they aren’t counted.'),
          ],
        ),
      );
}
