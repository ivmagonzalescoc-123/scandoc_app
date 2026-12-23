import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/auth_screen.dart';
import '../screens/upgrade_screen.dart';
import '../state/membership_store.dart';

const premiumColor = Color(0xFFD97706);

class PremiumBadge extends StatelessWidget {
  const PremiumBadge({super.key, this.small = false});

  final bool small;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 6 : 8, vertical: small ? 2 : 3),
      decoration: BoxDecoration(color: premiumColor, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.workspace_premium, size: small ? 11 : 13, color: Colors.white),
          const SizedBox(width: 4),
          Text(
            'PREMIUM',
            style: TextStyle(
              color: Colors.white,
              fontSize: small ? 10 : 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          letterSpacing: 0.6,
          fontWeight: FontWeight.w600,
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(text.toUpperCase(), style: style)),
          ?trailing,
        ],
      ),
    );
  }
}

void showMessage(BuildContext context, String title, [String? body]) {
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: body == null ? null : Text(body),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? body,
  required String action,
  bool destructive = false,
  String cancel = 'Cancel',
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: body == null ? null : Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(cancel)),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: destructive ? TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error) : null,
          child: Text(action),
        ),
      ],
    ),
  );
  return result ?? false;
}

Future<String?> promptText(BuildContext context, {required String title, required String initial}) {
  final controller = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Save')),
      ],
    ),
  ).whenComplete(controller.dispose);
}

/// Shows a blocking progress dialog while [task] runs.
Future<T> withProgress<T>(BuildContext context, String label, Future<T> Function() task) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 16),
            Expanded(child: Text(label)),
          ],
        ),
      ),
    ),
  );
  try {
    return await task();
  } finally {
    navigator.pop();
  }
}

/// Asks for a voucher code and adds its Premium to the account.
Future<void> redeemVoucher(BuildContext context) async {
  final membership = context.read<MembershipStore>();
  final code = await promptText(context, title: 'Voucher code', initial: '');
  if (code == null || code.trim().isEmpty || !context.mounted) return;
  try {
    await withProgress(context, 'Checking the voucher…', () => membership.redeemVoucher(code));
    if (context.mounted) showMessage(context, 'Voucher added', 'You’re on Premium. Enjoy!');
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not use this voucher', '$e');
  }
}

void openUpgradeOrLogin(BuildContext context) {
  final loggedIn = context.read<MembershipStore>().user != null;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => loggedIn ? const UpgradeScreen() : const AuthScreen(thenUpgrade: true),
    ),
  );
}

/// Runs [action] for premium members; otherwise leads to login and/or the plans.
void requirePremium(BuildContext context, String feature, VoidCallback action) async {
  final membership = context.read<MembershipStore>();
  if (membership.hasFullAccess) return action();
  final loggedIn = membership.user != null;
  final go = await confirm(
    context,
    title: 'Premium feature',
    body: loggedIn
        ? '$feature is available with ScanDoc Premium.'
        : '$feature is available with ScanDoc Premium. Log in or create an account to upgrade (needs internet).',
    action: loggedIn ? 'See plans' : 'Log in',
    cancel: 'Not now',
  );
  if (go && context.mounted) openUpgradeOrLogin(context);
}
