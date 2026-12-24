import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models.dart';
import '../../state/membership_store.dart';
import '../../widgets/glass.dart';
import '../../widgets/common.dart';
import 'admin_common.dart';
import 'user_screen.dart';

const _filters = {'all': 'All', 'premium': 'Premium', 'free': 'Free', 'disabled': 'Disabled', 'staff': 'Staff'};

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  Timer? _typing;
  String _search = '';
  String _filter = 'all';
  int _version = 0;

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  void _onSearch(String text) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 400), () => setState(() => _search = text.trim()));
  }

  Future<void> _add() async {
    final created = await Navigator.of(context).push(
      MaterialPageRoute<bool>(fullscreenDialog: true, builder: (_) => const AddUserScreen()),
    );
    if (created == true && mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = context.select<MembershipStore, bool>((m) => m.user?.isAdmin ?? false);
    return AppScaffold(
      appBar: AppBar(title: const Text('Users')),
      floatingActionButton: isAdmin
          ? FloatingActionButton.extended(
              onPressed: _add,
              icon: const Icon(Icons.person_add),
              label: const Text('Add account'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Name, email or mobile number',
              ),
              autocorrect: false,
              onChanged: _onSearch,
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
            child: PagedListView<ManagedUser>(
              key: ValueKey((_search, _filter, _version)),
              load: (api, token, page) => api.users(token, search: _search, filter: _filter, page: page),
              empty: 'No accounts found.',
              itemBuilder: (context, user, reload) => _UserTile(user, onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => UserScreen(userId: user.account.id)),
                );
                if (context.mounted) await reload();
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _UserTile extends StatelessWidget {
  const _UserTile(this.user, {required this.onTap});

  final ManagedUser user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final account = user.account;
    final notes = [if (account.isStaff) periodLabel(account.role), if (user.disabled) 'Disabled'];
    return ListTile(
      leading: Icon(user.disabled ? Icons.block : Icons.account_circle_outlined),
      title: Text(account.name),
      subtitle: Text([account.email, ...notes].join(' · ')),
      trailing: account.isPremium ? const PremiumBadge(small: true) : null,
      onTap: onTap,
    );
  }
}

/// Creates an account with any role, such as another admin. Admins only.
class AddUserScreen extends StatefulWidget {
  const AddUserScreen({super.key});

  @override
  State<AddUserScreen> createState() => _AddUserScreenState();
}

class _AddUserScreenState extends State<AddUserScreen> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  String _role = 'moderator';

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final created = await runAdminAction(
      context,
      'Creating the account…',
      (api, token) =>
          api.createUser(token, name: (first: _first.text.trim(), last: _last.text.trim()), email: _email.text, password: _password.text, role: _role),
    );
    if (created != null && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Add account')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final (label, controller) in [('First name', _first), ('Last name', _last)]) ...[
              TextField(
                controller: controller,
                decoration: InputDecoration(labelText: label),
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _email,
              decoration: const InputDecoration(labelText: 'Email'),
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'Password',
                helperText: 'At least ${_role == 'user' ? 8 : 12} characters. Give it to this person privately.',
              ),
            ),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'user', label: Text('User')),
                ButtonSegment(value: 'moderator', label: Text('Moderator')),
                ButtonSegment(value: 'admin', label: Text('Admin')),
              ],
              selected: {_role},
              onSelectionChanged: (s) => setState(() => _role = s.first),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: _create, child: const Text('Create account')),
          ],
        ),
      );
}
