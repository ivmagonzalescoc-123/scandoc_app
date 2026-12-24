import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/auth_screen.dart';
import '../screens/upgrade_screen.dart';
import '../state/membership_store.dart';
import '../theme.dart';

export '../theme.dart' show premiumText;

const premiumColor = Brand.premium;

class PremiumBadge extends StatelessWidget {
  const PremiumBadge({super.key, this.small = false});

  final bool small;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 6 : 8, vertical: small ? 2 : 3),
      decoration: BoxDecoration(color: const Color(0xFFB45309), borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.workspace_premium, size: small ? 11 : 13, color: Colors.white),
          const SizedBox(width: 4),
          Text(
            'Premium',
            style: TextStyle(
              color: Colors.white,
              fontSize: small ? 11 : 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// A small mark on tools that need Premium.
class PremiumLock extends StatelessWidget {
  const PremiumLock({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: const BoxDecoration(color: Color(0xFFB45309), shape: BoxShape.circle),
        child: const Icon(Icons.lock, size: 10, color: Colors.white, semanticLabel: 'Premium'),
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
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

/// A password box with a button to show what was typed.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.helper,
    this.error,
    this.autofill,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? helper, error, autofill;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        obscureText: _hidden,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: widget.autofill == null ? null : [widget.autofill!],
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: widget.helper,
          errorText: widget.error,
          suffixIcon: IconButton(
            onPressed: () => setState(() => _hidden = !_hidden),
            icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            tooltip: _hidden ? 'Show password' : 'Hide password',
          ),
        ),
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted == null ? null : (_) => widget.onSubmitted!(),
      );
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
