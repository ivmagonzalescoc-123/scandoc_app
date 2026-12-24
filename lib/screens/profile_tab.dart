import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../models.dart';
import '../services/api.dart';
import '../services/scanner.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/voucher.dart';
import 'auth_screen.dart';
import 'password_screen.dart';
import 'terms_screen.dart';

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  bool _cancelling = false;

  Future<void> _editName(ApiUser user) async {
    final name = await promptName(context, user);
    if (name == null || !mounted) return;
    try {
      await context.read<MembershipStore>().updateName(name);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not update name', '$e');
    }
  }

  Future<void> _editPhoto(bool hasPhoto) async {
    final remove = !hasPhoto
        ? false
        : await showGlassSheet<bool>(
            context,
            title: 'Profile photo',
            builder: (sheet) => [
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose another photo'),
                onTap: () => Navigator.pop(sheet, false),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Remove photo'),
                onTap: () => Navigator.pop(sheet, true),
              ),
            ],
          );
    if (remove == null || !mounted) return;
    final membership = context.read<MembershipStore>();
    try {
      final photo = remove ? null : await pickAvatar();
      if ((photo == null && !remove) || !mounted) return;
      await withProgress(context, 'Saving your photo…', () => membership.updateAvatar(photo));
    } catch (e) {
      if (mounted) {
        showMessage(context, 'Could not save the photo',
            e is NetworkException || e is ApiException ? '$e' : 'That picture could not be read. Try another one.');
      }
    }
  }

  Future<void> _cancel() async {
    final ok = await confirm(
      context,
      title: 'Cancel Premium?',
      body: 'Your documents stay on this device, but Premium tools will be locked and new PDFs will include the watermark.',
      action: 'Cancel Premium',
      cancel: 'Keep Premium',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _cancelling = true);
    try {
      await context.read<MembershipStore>().cancel();
    } catch (e) {
      if (mounted) showMessage(context, 'Could not cancel', '$e');
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  Future<void> _signOut(bool premium) async {
    final ok = await confirm(
      context,
      title: 'Log out?',
      body: premium
          ? 'Your documents stay on this device. Premium features stay locked until you log in again.'
          : 'Your documents stay on this device.',
      action: 'Log out',
      destructive: true,
    );
    if (ok && mounted) await context.read<MembershipStore>().signOut();
  }

  @override
  Widget build(BuildContext context) {
    final membership = context.watch<MembershipStore>();
    final docs = context.watch<DocumentsStore>().documents;
    final user = membership.user;
    final premium = membership.isPremium && !freeForAll;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final loc = MaterialLocalizations.of(context);
    final pageCount = docs.fold<int>(0, (sum, d) => sum + d.pages.length);
    final initials = (user?.name ?? '')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();

    final content = ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        Text('Profile', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 20),
        if (user != null) ...[
          Row(
            children: [
              _Avatar(
                photo: membership.avatar,
                initials: initials.isEmpty ? '?' : initials,
                onTap: () => _editPhoto(membership.avatar != null),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(user.name, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    if (user.isStaff) Text(periodLabel(user.role), style: TextStyle(color: muted)),
                    // Staff have every feature without a plan.
                    if (premium || !membership.hasFullAccess) const SizedBox(height: 4),
                    if (premium || !membership.hasFullAccess)
                      premium ? const PremiumBadge(small: true) : Text('Free plan', style: TextStyle(color: muted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const SectionTitle('Account'),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('Name'),
                  subtitle: Text(user.name),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _editName(user),
                ),
                const Divider(height: 1),
                ListTile(title: const Text('Email'), subtitle: Text(user.email)),
                if (user.phone != null) ...[
                  const Divider(height: 1),
                  ListTile(title: const Text('Mobile number'), subtitle: Text(user.phone!)),
                ],
                const Divider(height: 1),
                ListTile(
                  title: const Text('Change password'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const PasswordScreen()),
                  ),
                ),
              ],
            ),
          ),
          if (membership.syncedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Last checked online ${loc.formatShortDate(membership.syncedAt!)} '
                '${loc.formatTimeOfDay(TimeOfDay.fromDateTime(membership.syncedAt!))}. Pull down to check again.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
        ] else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Using ScanDoc offline', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(
                    freeForAll
                        ? 'Every feature is free and works without an account.'
                        : 'You don’t need an account to scan, save and share. With one you can get Premium, which keeps '
                            'working offline after you log in.',
                    style: TextStyle(color: muted, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const AuthScreen()),
                    ),
                    child: const Text('Log in or sign up'),
                  ),
                ],
              ),
            ),
          ),
        if (premium || !membership.hasFullAccess) ...[
          const SizedBox(height: 24),
          const SectionTitle('Membership'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: premium
                    ? [
                        Row(
                          children: [
                            Icon(Icons.workspace_premium, color: premiumText(context)),
                            const SizedBox(width: 8),
                            Text(
                              '${periodLabel(user!.period)} Premium',
                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          user.isPermanent ? 'Never expires' : 'Active until ${loc.formatMediumDate(user.expiresAt!)}',
                          style: TextStyle(color: muted),
                        ),
                        const SizedBox(height: 16),
                        if (!user.isPermanent) ...[
                          OutlinedButton(
                            onPressed: () => redeemVoucher(context),
                            child: const Text('Redeem a voucher'),
                          ),
                          const SizedBox(height: 8),
                        ],
                        OutlinedButton(
                          onPressed: _cancelling ? null : _cancel,
                          style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
                          child: _cancelling
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Text('Cancel Premium'),
                        ),
                      ]
                    : [
                        Text('Free plan', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text(
                          'PDFs have a small watermark, which you can remove from a document by watching an ad. '
                          'Premium adds every filter, reordering pages and joining PDFs into one.',
                          style: TextStyle(color: muted, height: 1.4),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => openUpgradeOrLogin(context),
                          style: premiumButton,
                          icon: const Icon(Icons.workspace_premium),
                          label: const Text('Upgrade to Premium'),
                        ),
                        if (user != null)
                          TextButton(
                            onPressed: () => redeemVoucher(context),
                            child: const Text('Redeem a voucher'),
                          ),
                      ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        const SectionTitle('On this device'),
        Row(
          children: [
            Expanded(child: _Stat(docs.length, docs.length == 1 ? 'Document' : 'Documents')),
            const SizedBox(width: 16),
            Expanded(child: _Stat(pageCount, pageCount == 1 ? 'Page' : 'Pages')),
          ],
        ),
        const SizedBox(height: 24),
        Card(
          child: ListTile(
            title: const Text('Terms and Privacy Policy'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openTerms(context),
          ),
        ),
        if (user != null) ...[
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () => _signOut(premium),
            icon: const Icon(Icons.logout),
            label: const Text('Log out'),
          ),
        ],
      ],
    );

    return SafeArea(
      bottom: false,
      child: user == null ? content : RefreshIndicator(onRefresh: membership.refresh, child: content),
    );
  }
}

/// The profile photo, or the user's initials, with a button to change it.
class _Avatar extends StatelessWidget {
  const _Avatar({required this.photo, required this.initials, required this.onTap});

  final Uint8List? photo;
  final String initials;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: photo == null ? 'Add a profile photo' : 'Change profile photo',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 84,
          height: 84,
          child: Stack(
            children: [
              Container(
                width: 80,
                height: 80,
                clipBehavior: Clip.antiAlias,
                decoration: const BoxDecoration(shape: BoxShape.circle, gradient: Brand.bed),
                alignment: Alignment.center,
                child: photo == null
                    ? Text(
                        initials,
                        style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700),
                      )
                    : Image.memory(photo!, width: 80, height: 80, fit: BoxFit.cover, gaplessPlayback: true),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.surface, width: 2),
                  ),
                  child: Icon(Icons.photo_camera, size: 15, color: scheme.onPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Card(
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
}
