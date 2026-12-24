import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import 'admin_common.dart';
import 'user_screen.dart';

/// Red-orange that stays readable on light and dark glass, for unusual things.
Color _alertColor(BuildContext context) => Theme.of(context).colorScheme.error;

String formatWhen(BuildContext context, DateTime time) {
  final loc = MaterialLocalizations.of(context);
  final clock = loc.formatTimeOfDay(TimeOfDay.fromDateTime(time));
  return DateUtils.isSameDay(time, DateTime.now()) ? 'Today, $clock' : '${loc.formatShortMonthDay(time)}, $clock';
}

Future<void> _open(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

/// How many people sign up and use the app, and what looks unusual.
class ActivityScreen extends StatelessWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Activity')),
        body: AdminLoader<ActivitySummary>(
          load: (api, token) => api.activitySummary(token),
          builder: (context, data, reload) {
            Future<void> open(Widget screen) async {
              await _open(context, screen);
              if (context.mounted) await reload();
            }

            return [
              Card(child: Padding(padding: const EdgeInsets.all(16), child: SignUpChart(data.signUps))),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _Tile(data.loginsToday, 'Logged in today', () => open(const ActivityLogScreen(filter: 'logins')))),
                  const SizedBox(width: 12),
                  Expanded(child: _Tile(data.activeDevices, 'Phones this week', null)),
                ],
              ),
              const SizedBox(height: 24),
              const SectionTitle('Unusual this week'),
              Card(
                child: Column(
                  children: [
                    if (data.latestUnusual.isEmpty)
                      const ListTile(
                        leading: Icon(Icons.verified_user_outlined),
                        title: Text('Nothing unusual'),
                        subtitle: Text('Changed apps, unpaid Premium and password guessing show up here.'),
                      ),
                    for (final activity in data.latestUnusual)
                      ActivityTile(activity, onTap: () => open(ActivityDetailScreen(id: activity.id))),
                    if (data.unusual > data.latestUnusual.length)
                      ListTile(
                        title: Text('See all ${data.unusual}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => open(const ActivityLogScreen(filter: 'unusual')),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.list_alt),
                      title: const Text('All sign-ups and logins'),
                      subtitle: const Text('Who, when, IP address and phone'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => open(const ActivityLogScreen()),
                    ),
                    ListTile(
                      leading: const Icon(Icons.block),
                      title: const Text('Blocked phones and addresses'),
                      subtitle: Text(data.blocks == 0 ? 'None' : '${data.blocks} blocked'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => open(const BlocksScreen()),
                    ),
                  ],
                ),
              ),
            ];
          },
        ),
      );
}

class _Tile extends StatelessWidget {
  const _Tile(this.value, this.label, this.onTap);

  final int value;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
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
        ),
      );
}

/// Sign-ups per day. Tap a day to read its number.
class SignUpChart extends StatefulWidget {
  const SignUpChart(this.days, {super.key});

  final List<({DateTime day, int count})> days;

  @override
  State<SignUpChart> createState() => _SignUpChartState();
}

class _SignUpChartState extends State<SignUpChart> {
  static const _height = 96.0;

  late int _selected = widget.days.length - 1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final loc = MaterialLocalizations.of(context);
    final days = widget.days;
    final top = days.map((d) => d.count).reduce(math.max);
    final chosen = days[_selected];
    final total = days.fold<int>(0, (sum, d) => sum + d.count);
    String name(int i) => i == days.length - 1 ? 'Today' : loc.formatShortMonthDay(days[i].day);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Sign-ups', style: TextStyle(color: muted)),
                  Text('$total', style: theme.textTheme.headlineMedium),
                  Text('In the last ${days.length} days', style: TextStyle(fontSize: 13, color: muted)),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(name(_selected), style: TextStyle(color: muted)),
                Text('${chosen.count}', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        Semantics(
          label: [for (final (i, d) in days.indexed) '${name(i)}: ${d.count}'].join(', '),
          excludeSemantics: true,
          child: SizedBox(
            height: _height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, d) in days.indexed)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _selected = i),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          height: d.count == 0 ? 2 : math.max(6, _height * d.count / top),
                          decoration: BoxDecoration(
                            color: d.count == 0
                                ? muted.withValues(alpha: 0.3)
                                : theme.colorScheme.primary.withValues(alpha: i == _selected ? 1 : 0.5),
                            borderRadius: BorderRadius.vertical(top: Radius.circular(d.count == 0 ? 0 : 4)),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: muted.withValues(alpha: 0.35)),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final i in [0, days.length - 1]) Text(name(i), style: TextStyle(fontSize: 12, color: muted)),
          ],
        ),
      ],
    );
  }
}

const _icons = {
  'registered': Icons.person_add_alt_1_outlined,
  'login': Icons.login,
  'login_failed': Icons.key_off_outlined,
  'blocked': Icons.block,
  'password_guessing': Icons.password,
  'many_accounts': Icons.groups_outlined,
  'modified_app': Icons.build_circle_outlined,
  'premium_without_access': Icons.workspace_premium_outlined,
};

class ActivityTile extends StatelessWidget {
  const ActivityTile(this.activity, {super.key, this.showUser = true, this.onTap});

  final Activity activity;
  final bool showUser;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final a = activity;
    final color = a.unusual ? _alertColor(context) : null;
    return ListTile(
      leading: Icon(_icons[a.type] ?? Icons.info_outline, color: color),
      title: Text(showUser ? a.who : a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showUser) Text(a.title, style: TextStyle(color: color, fontWeight: a.unusual ? FontWeight.w600 : null)),
          Text(a.deviceName ?? 'Unknown phone'),
          Text('${a.ip ?? 'Unknown address'}, ${formatWhen(context, a.createdAt)}'),
        ],
      ),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

const _filters = {
  'all': 'All',
  'sign_ups': 'Sign-ups',
  'logins': 'Logins',
  'failed': 'Wrong password',
  'unusual': 'Unusual',
};

/// Every sign-up and login, to search and filter.
class ActivityLogScreen extends StatefulWidget {
  const ActivityLogScreen({super.key, this.filter = 'all'});

  final String filter;

  @override
  State<ActivityLogScreen> createState() => _ActivityLogScreenState();
}

class _ActivityLogScreenState extends State<ActivityLogScreen> {
  Timer? _typing;
  String _search = '';
  late String _filter = widget.filter;

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Sign-ups and logins')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Name, email, number or IP',
                ),
                autocorrect: false,
                onChanged: (text) {
                  _typing?.cancel();
                  _typing = Timer(const Duration(milliseconds: 400), () => setState(() => _search = text.trim()));
                },
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  for (final MapEntry(:key, :value) in _filters.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(value),
                        selected: _filter == key,
                        onSelected: (_) => setState(() => _filter = key),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: PagedListView<Activity>(
                key: ValueKey((_search, _filter)),
                load: (api, token, page) => api.activity(token, search: _search, filter: _filter, page: page),
                empty: 'Nothing found.',
                itemBuilder: (context, activity, reload) => ActivityTile(
                  activity,
                  onTap: () => _open(context, ActivityDetailScreen(id: activity.id)),
                ),
              ),
            ),
          ],
        ),
      );
}

/// Asks for how long, and blocks a phone or address. Returns whether it did.
Future<bool> blockVisitor(BuildContext context, {required bool device, required String value, int accounts = 0}) async {
  final days = await showGlassSheet<int>(
    context,
    title: device ? 'Block this phone' : 'Block this address',
    builder: (sheet) => [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Text(
          device
              ? 'Every account on this phone is logged out, and nobody can log in or sign up on it. '
                  'The free tools without an account keep working.'
              : '${accounts == 1 ? 'One account' : '$accounts accounts'} used this address in the last 30 days. '
                  'Mobile networks give one address to many people and change it often, so a short block is safer. '
                  'To stop one person, block the phone or disable the account.',
          style: TextStyle(height: 1.4, color: Theme.of(sheet).colorScheme.onSurfaceVariant),
        ),
      ),
      for (final (label, days) in const [('For 1 day', 1), ('For 7 days', 7), ('For 30 days', 30), ('Until I unblock it', 0)])
        ListTile(
          leading: Icon(days == 0 ? Icons.block : Icons.timer_outlined),
          title: Text(label),
          onTap: () => Navigator.pop(sheet, days),
        ),
    ],
  );
  if (days == null || !context.mounted) return false;
  final block = await runAdminAction(
    context,
    'Blocking…',
    (api, token) => api.block(token, device: device, value: value, days: days == 0 ? null : days),
  );
  return block != null;
}

Future<bool> unblock(BuildContext context, int id) async =>
    await runAdminAction(context, 'Unblocking…', (api, token) async {
      await api.unblock(token, id);
      return true;
    }) ??
    false;

/// One entry, with what can be done about it.
class ActivityDetailScreen extends StatelessWidget {
  const ActivityDetailScreen({super.key, required this.id});

  final int id;

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Details')),
        body: AdminLoader<ActivityDetails>(
          load: (api, token) => api.activityDetails(token, id),
          builder: (context, data, reload) {
            final a = data.activity;
            final muted = Theme.of(context).colorScheme.onSurfaceVariant;
            Widget row(String title, String value, {String? note, bool copy = false}) => ListTile(
                  title: Text(title, style: TextStyle(fontSize: 13, color: muted)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(value, style: TextStyle(fontSize: 16, color: Theme.of(context).colorScheme.onSurface)),
                      if (note != null) Text(note),
                    ],
                  ),
                  trailing: !copy
                      ? null
                      : IconButton(
                          tooltip: 'Copy',
                          icon: const Icon(Icons.copy, size: 20),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: value));
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
                          },
                        ),
                );
            Widget blockButton(bool device, int? block, String value, int accounts) => OutlinedButton.icon(
                  style: block != null ? null : OutlinedButton.styleFrom(foregroundColor: _alertColor(context)),
                  icon: Icon(block != null ? Icons.lock_open : Icons.block),
                  label: Text('${block != null ? 'Unblock' : 'Block'} this ${device ? 'phone' : 'address'}'),
                  onPressed: () async {
                    final changed = block != null
                        ? await unblock(context, block)
                        : await blockVisitor(context, device: device, value: value, accounts: accounts);
                    if (changed && context.mounted) await reload();
                  },
                );
            String accounts(int n) => n == 1 ? '1 account' : '$n accounts';

            return [
              Row(
                children: [
                  Icon(_icons[a.type] ?? Icons.info_outline, size: 28, color: a.unusual ? _alertColor(context) : null),
                  const SizedBox(width: 12),
                  Expanded(child: Text(a.title, style: Theme.of(context).textTheme.headlineSmall)),
                ],
              ),
              if (a.explanation != null) ...[
                const SizedBox(height: 8),
                Text(a.explanation!, style: TextStyle(height: 1.4, color: muted)),
              ],
              const SizedBox(height: 16),
              Card(
                child: Column(
                  children: [
                    row('Account', a.who, note: a.userName == null ? 'No account with this email' : a.email),
                    const Divider(),
                    row('Time', formatWhen(context, a.createdAt)),
                    const Divider(),
                    row('IP address', a.ip ?? 'Unknown',
                        note: '${data.addressBlock != null ? 'Blocked. ' : ''}'
                            '${accounts(data.accountsOnAddress)} used it in the last 30 days',
                        copy: a.ip != null),
                    const Divider(),
                    row(
                      'Phone',
                      a.deviceName ?? 'Unknown',
                      note: a.device == null
                          ? 'An old version of the app, or one that hides the phone'
                          : '${data.deviceBlock != null ? 'Blocked. ' : ''}${accounts(data.accountsOnDevice)} on this phone',
                    ),
                    const Divider(),
                    row('App version', a.appVersion ?? 'Unknown'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (a.userId != null) ...[
                FilledButton.icon(
                  onPressed: () => _open(context, UserScreen(userId: a.userId!)),
                  icon: const Icon(Icons.account_circle_outlined),
                  label: const Text('Open account'),
                ),
                const SizedBox(height: 8),
              ],
              if (a.device != null) ...[
                blockButton(true, data.deviceBlock, a.device!, data.accountsOnDevice),
                const SizedBox(height: 8),
              ],
              if (a.ip != null) blockButton(false, data.addressBlock, a.ip!, data.accountsOnAddress),
            ];
          },
        ),
      );
}

class BlocksScreen extends StatelessWidget {
  const BlocksScreen({super.key});

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Blocked')),
        body: PagedListView<Block>(
          load: (api, token, page) => api.blocks(token, page: page),
          empty: 'No phone or address is blocked. Open an entry under Activity to block one.',
          itemBuilder: (context, block, reload) => ListTile(
            leading: Icon(block.isDevice ? Icons.phone_android : Icons.public),
            title: Text(block.isDevice ? block.label ?? 'Unknown phone' : block.value),
            subtitle: Text(
              '${block.expiresAt == null ? 'Until unblocked' : 'Until ${formatWhen(context, block.expiresAt!)}'}\n'
              'By ${block.createdBy ?? 'a deleted account'}, ${formatWhen(context, block.createdAt)}',
            ),
            isThreeLine: true,
            trailing: TextButton(
              onPressed: () async {
                if (await unblock(context, block.id) && context.mounted) await reload();
              },
              child: const Text('Unblock'),
            ),
          ),
        ),
      );
}
