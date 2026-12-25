import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/api.dart';
import '../state/membership_store.dart';
import '../widgets/code_field.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

/// Asks for the code from the email. Pops with the new account.
class VerifyScreen extends StatefulWidget {
  const VerifyScreen({super.key, required this.signUp});

  final PendingSignUp signUp;

  @override
  State<VerifyScreen> createState() => _VerifyScreenState();
}

class _VerifyScreenState extends State<VerifyScreen> {
  late PendingSignUp _signUp = widget.signUp;
  final _code = TextEditingController();
  final _focus = FocusNode();
  bool _checking = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking || _code.text.length != 6) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final user = await context.read<MembershipStore>().verifySignUp(_signUp, _code.text);
      if (!mounted) return;
      // "New code sent" would cover the button of the next screen.
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      Navigator.of(context).pop(user);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        // Keep the code when only the connection failed.
        if (e is ApiException) _code.clear();
        _checking = false;
      });
      _focus.requestFocus();
    }
  }

  Future<bool> _resend() async {
    final membership = context.read<MembershipStore>();
    try {
      final next = await withProgress(context, 'Sending a new code…', () => membership.resendCode(_signUp));
      if (!mounted) return false;
      setState(() {
        _signUp = next;
        _error = null;
        _code.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('New code sent')));
      return true;
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return AppScaffold(
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Text('Check your email', style: theme.textTheme.headlineMedium),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              text: 'We sent a 6-digit code to ',
              children: [
                TextSpan(text: _signUp.email, style: TextStyle(fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
                const TextSpan(text: '. It works for 10 minutes. Look in Spam if you don’t see it.'),
              ],
            ),
            style: TextStyle(color: muted, height: 1.45),
          ),
          const SizedBox(height: 24),
          CodeField(
            controller: _code,
            focusNode: _focus,
            enabled: !_checking,
            error: _error,
            onChanged: () {
              setState(() => _error = null);
              _check();
            },
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _code.text.length == 6 && !_checking ? _check : null,
            child: _checking
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Confirm email'),
          ),
          const SizedBox(height: 8),
          ResendButton(enabled: !_checking, onResend: _resend),
          TextButton(
            onPressed: _checking ? null : () => Navigator.of(context).pop(),
            child: const Text('Change my details'),
          ),
        ],
      ),
    );
  }
}
