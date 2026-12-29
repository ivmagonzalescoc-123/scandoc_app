import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../services/scanner.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import '../widgets/document_actions.dart';
import 'introduction_screen.dart';
import 'login_activity_screen.dart';
import 'password_screen.dart';
import 'terms_screen.dart';
import 'trash_screen.dart';

/// How the app works, and the security of the account. Who someone is and what
/// they paid for is under Profile.
class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key});

  Future<void> _setPageLimit(BuildContext context, bool on) async {
    final membership = context.read<MembershipStore>();
    if (on) return membership.setLimitsPages(true);
    requirePremium(context, 'Scanning more than $maxBatchPages pages at once', () async {
      final sure = await showDialog<bool>(context: context, builder: (_) => const _NoLimitDialog());
      if (sure == true) await membership.setLimitsPages(false);
    });
  }

  Future<void> _signOut(BuildContext context) async {
    final membership = context.read<MembershipStore>();
    final premium = membership.isPremium && !freeForAll;
    final ok = await confirm(
      context,
      title: 'Log out?',
      body: premium
          ? 'Your documents stay on this device. Premium features stay locked until you log in again.'
          : 'Your documents stay on this device.',
      action: 'Log out',
      destructive: true,
    );
    if (ok) await membership.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final membership = context.watch<MembershipStore>();
    final store = context.watch<DocumentsStore>();
    final docs = store.documents, trash = store.trash;
    final pages = docs.fold<int>(0, (sum, d) => sum + d.pageCount);
    final limited = membership.limitsPages;
    void open(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 20),
          const SectionTitle('Scanning'),
          Card(
            child: SwitchListTile(
              value: limited,
              onChanged: (on) => _setPageLimit(context, on),
              title: Row(
                children: [
                  const Flexible(child: Text('Limit a scan to $maxBatchPages pages')),
                  if (!membership.hasFullAccess) ...[const SizedBox(width: 8), const PremiumLock()],
                ],
              ),
              subtitle: Text(
                limited
                    ? 'Recommended. A document can still have more pages: tap Scan more after a scan.'
                    : 'Off. If your phone gets slow or the app closes during a long scan, turn this on again.',
              ),
            ),
          ),
          if (membership.user != null) ...[
            const SizedBox(height: 24),
            const SectionTitle('Password and security'),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: const Text('Change password'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => open(const PasswordScreen()),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.devices_outlined),
                    title: const Text('Login activity'),
                    subtitle: const Text('Phones that logged in, and wrong passwords'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => open(const LoginActivityScreen()),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          const SectionTitle('About'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.slideshow_outlined),
                  title: const Text('Introduction'),
                  subtitle: const Text('The three pages from the first time'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const IntroductionScreen()),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.gavel_outlined),
                  title: const Text('Terms and Privacy Policy'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openTerms(context),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('On this phone'),
                  subtitle: Text('${countDocuments(docs.length)}, ${countPages(pages)}'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Trash'),
                  subtitle: Text(
                    trash.isEmpty
                        ? 'Deleted documents stay here for ${DocumentsStore.trashDays} days'
                        : '${countDocuments(trash.length)} you can put back',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const TrashScreen()),
                ),
                if (membership.appVersion.isNotEmpty) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.info_outline),
                    title: const Text('ScanDoc version'),
                    subtitle: Text('${membership.appVersion} (beta)'),
                  ),
                ],
              ],
            ),
          ),
          if (membership.user != null) ...[
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: () => _signOut(context),
              icon: const Icon(Icons.logout),
              label: const Text('Log out'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Explains what can go wrong. It can only be confirmed after some seconds, so
/// that people read it.
class _NoLimitDialog extends StatefulWidget {
  const _NoLimitDialog();

  @override
  State<_NoLimitDialog> createState() => _NoLimitDialogState();
}

class _NoLimitDialogState extends State<_NoLimitDialog> {
  int _wait = 10;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _wait--);
      if (_wait == 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, size: 36, color: scheme.error),
      title: const Text('Turn off the page limit?'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Scanning more than $maxBatchPages pages at once is heavy for a phone. This can happen:'),
          const SizedBox(height: 12),
          for (final (icon, text) in const [
            (Icons.hourglass_bottom, 'Your phone gets slow or lags.'),
            (Icons.memory, 'Your phone runs out of memory (RAM).'),
            (Icons.cancel_presentation_outlined, 'The app closes by itself, and you lose the pages of that scan.'),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: scheme.error),
                  const SizedBox(width: 12),
                  Expanded(child: Text(text)),
                ],
              ),
            ),
          const SizedBox(height: 6),
          const Text(
            'Safer: scan $maxBatchPages pages, then tap Scan more for the next ones. '
            'A document can have as many pages as you want.',
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep the limit')),
        TextButton(
          onPressed: _wait > 0 ? null : () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: scheme.error),
          child: Text(_wait > 0 ? 'Turn off (wait $_wait)' : 'Turn off'),
        ),
      ],
    );
  }
}
