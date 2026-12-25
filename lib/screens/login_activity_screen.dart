import 'package:flutter/material.dart';

import '../models.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'admin/admin_common.dart';
import 'password_screen.dart';

/// Someone's own logins and wrong passwords, to notice another person in the
/// account. The server decides what is a new phone and what is guessing.
class LoginActivityScreen extends StatefulWidget {
  const LoginActivityScreen({super.key});

  @override
  State<LoginActivityScreen> createState() => _LoginActivityScreenState();
}

class _LoginActivityScreenState extends State<LoginActivityScreen> {
  List<Activity> _newest = const [];

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Login activity')),
        body: PagedListView<Activity>(
          load: (api, token, page) async {
            final result = await api.logins(token, page: page);
            if (page == 1) _newest = result.items;
            return result;
          },
          empty: 'Nothing here yet. Your next login will show here.',
          header: (context, _) => Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _Advice(_newest),
          ),
          itemBuilder: (context, entry, _) => _LoginTile(entry),
        ),
      );
}

/// Says whether something needs attention, and what to do then.
class _Advice extends StatelessWidget {
  const _Advice(this.newest);

  final List<Activity> newest;

  @override
  Widget build(BuildContext context) {
    final lastWeek = newest.where((a) => a.createdAt.isAfter(DateTime.now().subtract(const Duration(days: 7))));
    final guessing = lastWeek.where((a) => a.type == 'password_guessing').firstOrNull;
    // On this phone it was whoever is reading this.
    final stranger = lastWeek.where((a) => a.newPhone && !a.thisPhone).firstOrNull;
    // Entries count up, so this one came after the wrong passwords.
    final gotIn = guessing != null && stranger != null && stranger.id > guessing.id;
    final scheme = Theme.of(context).colorScheme;

    final (icon, title, body) = switch ((guessing, stranger)) {
      (_, final a?) when gotIn => (
          Icons.gpp_bad_outlined,
          'Someone may have guessed your password',
          'Many wrong passwords were entered, and then a new phone logged in: ${_phone(a)}, '
              '${formatWhen(context, a.createdAt)}. If that wasn’t you, change your password now.',
        ),
      (final a?, _) => (
          Icons.gpp_maybe_outlined,
          'Someone may be guessing your password',
          'Many wrong passwords were entered in one hour (${formatWhen(context, a.createdAt)}). '
              'If that wasn’t you, choose a longer password that you use nowhere else.',
        ),
      (_, final a?) => (
          Icons.phonelink_ring_outlined,
          'Was this you?',
          'A new phone logged in: ${_phone(a)}, ${formatWhen(context, a.createdAt)}. '
              'If that wasn’t you, change your password now.',
        ),
      _ => (
          Icons.verified_user_outlined,
          'Nothing unusual this week',
          'If you see a phone below that you don’t know, change your password.',
        ),
    };
    final worrying = guessing != null || stranger != null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: guessing != null ? scheme.error : scheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: guessing != null ? scheme.error : null,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '$body A new password logs out every other phone.',
              style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
            ),
            if (worrying) ...[
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PasswordScreen()),
                ),
                child: const Text('Change password'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _phone(Activity a) => a.deviceName ?? 'Unknown phone';

class _LoginTile extends StatelessWidget {
  const _LoginTile(this.entry);

  final Activity entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, title) = switch (entry.type) {
      'registered' => (Icons.person_add_alt_1_outlined, 'Signed up'),
      'login' => (Icons.login, 'Logged in'),
      'login_failed' => (Icons.key_off_outlined, 'Wrong password'),
      'password_guessing' => (Icons.password, 'Many wrong passwords'),
      'password_changed' => (Icons.lock_reset, 'Password changed'),
      _ => (Icons.info_outline, entry.title),
    };
    final color = entry.unusual ? scheme.error : null;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          if (entry.newPhone) _Label('New phone', scheme.tertiaryContainer, scheme.onTertiaryContainer),
          if (entry.thisPhone) _Label('This phone', scheme.primaryContainer, scheme.onPrimaryContainer),
        ],
      ),
      subtitle: Text('${_phone(entry)}\n${formatWhen(context, entry.createdAt)}'
          '${entry.ip == null ? '' : ', IP ${entry.ip}'}'),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, this.fill, this.color);

  final String text;
  final Color fill, color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
      );
}
