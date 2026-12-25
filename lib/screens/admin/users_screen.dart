import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../checks.dart';
import '../../models.dart';
import '../../state/membership_store.dart';
import '../../widgets/checked_field.dart';
import '../../widgets/glass.dart';
import '../../widgets/common.dart';
import 'admin_common.dart';
import 'user_screen.dart';

const _filters = {'all': 'All', 'premium': 'Premium', 'free': 'Free', 'disabled': 'Disabled'};

/// All accounts: members on one tab, admins and moderators on the other.
class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  int _version = 0;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final role = await Navigator.of(context).push(
      MaterialPageRoute<String>(
        fullscreenDialog: true,
        builder: (_) => AddUserScreen(role: _tabs.index == 0 ? 'user' : 'moderator'),
      ),
    );
    if (role == null || !mounted) return;
    setState(() => _version++);
    // Shows the new account.
    _tabs.animateTo(role == 'user' ? 0 : 1);
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = context.select<MembershipStore, bool>((m) => m.user?.isAdmin ?? false);
    return AppScaffold(
      appBar: AppBar(
        title: const Text('Users'),
        bottom: TabBar(
          controller: _tabs,
          dividerColor: Colors.transparent,
          tabs: const [Tab(text: 'Members'), Tab(text: 'Staff')],
        ),
      ),
      floatingActionButton: isAdmin
          ? FloatingActionButton.extended(
              onPressed: _add,
              icon: const Icon(Icons.person_add),
              label: const Text('Add account'),
            )
          : null,
      body: TabBarView(
        controller: _tabs,
        children: [
          for (final staff in [false, true]) _UserList(key: ValueKey((staff, _version)), staff: staff),
        ],
      ),
    );
  }
}

class _UserList extends StatefulWidget {
  const _UserList({super.key, required this.staff});

  final bool staff;

  @override
  State<_UserList> createState() => _UserListState();
}

class _UserListState extends State<_UserList> with AutomaticKeepAliveClientMixin {
  String _search = '';
  String _filter = 'all';
  bool _byLastSeen = false;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      children: [
        UserSearchField(onSearch: (text) => setState(() => _search = text)),
        if (widget.staff)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              'Moderators manage members, vouchers and announcements. Admins also manage staff and see revenue.',
              style: TextStyle(fontSize: 13, color: muted),
            ),
          )
        else
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChips(choices: _filters, selected: _filter, onSelected: (f) => setState(() => _filter = f)),
          ),
        Expanded(
          child: PagedListView<ManagedUser>(
            key: ValueKey((_search, _filter, _byLastSeen)),
            load: (api, token, page) => api.users(
              token,
              staff: widget.staff,
              search: _search,
              filter: _filter,
              byLastSeen: _byLastSeen,
              page: page,
            ),
            empty: 'No accounts found.',
            header: (context, total) => Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.staff ? '$total staff' : (total == 1 ? '1 member' : '$total members'),
                      style: TextStyle(color: muted),
                    ),
                  ),
                  _SortButton(byLastSeen: _byLastSeen, onChanged: (v) => setState(() => _byLastSeen = v)),
                ],
              ),
            ),
            itemBuilder: (context, user, reload) => _UserTile(user, byLastSeen: _byLastSeen, onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => UserScreen(userId: user.account.id)),
              );
              if (context.mounted) await reload();
            }),
          ),
        ),
      ],
    );
  }
}

/// Says how the list is sorted, and opens the choices.
class _SortButton extends StatelessWidget {
  const _SortButton({required this.byLastSeen, required this.onChanged});

  final bool byLastSeen;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MenuAnchor(
        builder: (context, menu, _) => TextButton.icon(
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          icon: const Icon(Icons.swap_vert, size: 20),
          label: Text(byLastSeen ? 'Last seen' : 'Date registered'),
        ),
        menuChildren: [
          for (final (value, label) in const [(false, 'Date registered, newest first'), (true, 'Last seen, latest first')])
            MenuItemButton(
              onPressed: () => onChanged(value),
              leadingIcon: Icon(value == byLastSeen ? Icons.radio_button_checked : Icons.radio_button_off),
              child: Text(label),
            ),
        ],
      );
}

class _UserTile extends StatelessWidget {
  const _UserTile(this.user, {required this.byLastSeen, required this.onTap});

  final ManagedUser user;

  /// Which date to show: the one the list is sorted by.
  final bool byLastSeen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final account = user.account;
    final joined = user.createdAt;
    final when = byLastSeen
        ? (user.lastSeen == null
            ? (user.canManage ? 'Not seen yet' : null)
            : 'Last seen ${formatWhen(context, user.lastSeen!).replaceFirst('Today', 'today')}')
        : joined == null
            ? null
            : 'Registered ${MaterialLocalizations.of(context).formatShortDate(joined)}';
    return ListTile(
      leading: Icon(
        user.disabled
            ? Icons.block
            : account.isAdmin
                ? Icons.admin_panel_settings_outlined
                : account.isStaff
                    ? Icons.shield_outlined
                    : Icons.account_circle_outlined,
      ),
      title: Text(account.name),
      subtitle: Text([account.email, [?when, if (user.disabled) 'Disabled'].join(' · ')].where((t) => t.isNotEmpty).join('\n')),
      trailing: account.isStaff
          ? Text(user.roleLabel)
          : account.isPremium
              ? const PremiumBadge(small: true)
              : null,
      onTap: onTap,
    );
  }
}

/// Creates an account with any role, such as another admin. Admins only.
/// Returns the chosen role.
class AddUserScreen extends StatefulWidget {
  const AddUserScreen({super.key, required this.role});

  /// The role to start with.
  final String role;

  @override
  State<AddUserScreen> createState() => _AddUserScreenState();
}

class _AddUserScreenState extends State<AddUserScreen> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  late String _role = widget.role;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Staff can do more, so their passwords are longer.
  int get _least => _role == 'user' ? 8 : 12;
  String? _checkPassword(String text) => checkPassword(text, least: _least);

  bool get _ready =>
      [_first, _last, _email, _password].every((c) => c.text.trim().isNotEmpty) &&
      [checkName(_first.text), checkName(_last.text), checkEmail(_email.text), _checkPassword(_password.text)].every((p) => p == null);

  Future<void> _create() async {
    final created = await runAdminAction(
      context,
      'Creating the account…',
      (api, token) =>
          api.createUser(token, name: (first: _first.text.trim(), last: _last.text.trim()), email: _email.text, password: _password.text, role: _role),
    );
    if (created != null && mounted) Navigator.of(context).pop(_role);
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Add account')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final (label, controller) in [('First name', _first), ('Last name', _last)]) ...[
              CheckedField(
                controller: controller,
                check: checkName,
                formatters: nameOnly,
                decoration: InputDecoration(labelText: label),
                capitals: TextCapitalization.words,
                action: TextInputAction.next,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
            ],
            CheckedField(
              controller: _email,
              check: checkEmail,
              formatters: emailOnly,
              decoration: const InputDecoration(labelText: 'Email'),
              keyboard: TextInputType.emailAddress,
              action: TextInputAction.next,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            PasswordField(
              controller: _password,
              label: 'Password',
              check: _checkPassword,
              helper: 'At least $_least characters. Give it to this person privately.',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'user', label: Text('Member')),
                ButtonSegment(value: 'moderator', label: Text('Moderator')),
                ButtonSegment(value: 'admin', label: Text('Admin')),
              ],
              selected: {_role},
              onSelectionChanged: (s) => setState(() => _role = s.first),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: _ready ? _create : null, child: const Text('Create account')),
          ],
        ),
      );
}
