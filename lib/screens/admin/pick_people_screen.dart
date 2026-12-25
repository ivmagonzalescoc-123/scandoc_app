import 'package:flutter/material.dart';

import '../../models.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import 'admin_common.dart';

String peopleCount(int count) => count == 1 ? '1 person' : '$count people';

/// Lets staff choose several members, also from different searches. Returns
/// them, or nothing when closed with Back. Staff can already use everything.
class PickPeopleScreen extends StatefulWidget {
  const PickPeopleScreen({super.key, required this.chosen});

  final List<ManagedUser> chosen;

  /// The most the server accepts at once.
  static const limit = 100;

  @override
  State<PickPeopleScreen> createState() => _PickPeopleScreenState();
}

class _PickPeopleScreenState extends State<PickPeopleScreen> {
  late final _chosen = {for (final user in widget.chosen) user.account.id: user};
  String _search = '';

  void _toggle(ManagedUser user) {
    if (!_chosen.containsKey(user.account.id) && _chosen.length >= PickPeopleScreen.limit) {
      showMessage(context, 'That’s the most at once', 'Give it to these ${PickPeopleScreen.limit} people first, then to the others.');
      return;
    }
    setState(() {
      if (_chosen.remove(user.account.id) == null) _chosen[user.account.id] = user;
    });
  }

  /// Why this account can't get a voucher, if so.
  String? _blocked(ManagedUser user) => user.account.isPermanent
      ? 'Has permanent Premium'
      : user.disabled
          ? 'Disabled'
          : user.canManage
              ? null
              : 'You can’t change this account';

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Choose people')),
        body: Column(
          children: [
            UserSearchField(onSearch: (text) => setState(() => _search = text)),
            Expanded(
              child: PagedListView<ManagedUser>(
                key: ValueKey(_search),
                load: (api, token, page) => api.users(token, staff: false, search: _search, page: page),
                empty: 'No members found.',
                itemBuilder: (context, user, _) {
                  final blocked = _blocked(user);
                  return CheckboxListTile(
                    value: _chosen.containsKey(user.account.id),
                    onChanged: blocked == null ? (_) => _toggle(user) : null,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(user.account.name),
                    subtitle: Text([user.account.email, ?blocked].join(' · ')),
                    secondary: user.account.isPremium ? const PremiumBadge(small: true) : null,
                  );
                },
              ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: () => Navigator.pop(context, _chosen.values.toList()),
            child: Text(_chosen.isEmpty ? 'Done' : 'Choose ${peopleCount(_chosen.length)}'),
          ),
        ),
      );
}
