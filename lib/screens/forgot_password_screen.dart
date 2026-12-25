import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../checks.dart';
import '../models.dart';
import '../services/api.dart';
import '../state/membership_store.dart';
import '../widgets/checked_field.dart';
import '../widgets/code_field.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'terms_screen.dart';

/// Emails a code, then asks for it together with a new password. Pops with the
/// account, which is then logged in.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.email = ''});

  final String email;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  late final _email = TextEditingController(text: widget.email.trim());
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _codeFocus = FocusNode();

  /// Null until a code was sent.
  PendingReset? _reset;
  String? _emailError, _codeError, _passwordError;
  bool _saving = false;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  Future<bool> _send() async {
    if (_email.text.trim().isEmpty) return false;
    FocusScope.of(context).unfocus();
    final membership = context.read<MembershipStore>();
    try {
      final reset = await withProgress(
        context,
        'Sending the code. This can take up to a minute…',
        () => membership.requestPasswordReset(_email.text),
      );
      if (!mounted) return false;
      final again = _reset != null;
      setState(() {
        _reset = reset;
        _emailError = _codeError = null;
        _code.clear();
      });
      if (again) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('New code sent')));
      return true;
    } catch (e) {
      if (mounted) setState(() => _reset == null ? _emailError = '$e' : _codeError = '$e');
      return false;
    }
  }

  bool get _canSave => _code.text.length == 6 && _password.text.isNotEmpty && !_saving;

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _codeError = null;
      _passwordError = _password.text.length < 8 ? 'Use at least 8 characters' : null;
    });
    if (_passwordError != null) return;

    setState(() => _saving = true);
    try {
      final user = await context.read<MembershipStore>().resetPassword(_reset!, _code.text, _password.text);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
      Navigator.of(context).pop(user);
      messenger.showSnackBar(const SnackBar(content: Text('Password changed. Other devices were logged out.')));
    } catch (e) {
      if (!mounted) return;
      final fields = e is ApiException ? e.fieldErrors : const <String, List<String>>{};
      setState(() {
        _saving = false;
        _passwordError = fields['password']?.first;
        _codeError = _passwordError == null ? '$e' : null;
        if (fields.containsKey('code')) _code.clear();
      });
      if (fields.containsKey('code')) _codeFocus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: _reset == null ? _askEmail(context) : _askPassword(context, _reset!),
        ),
      );

  List<Widget> _askEmail(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Text('Forgot your password?', style: theme.textTheme.headlineMedium),
      const SizedBox(height: 8),
      Text(
        'Enter the email of your account. We’ll send a code to choose a new password.',
        style: TextStyle(color: theme.colorScheme.onSurfaceVariant, height: 1.45),
      ),
      const SizedBox(height: 24),
      CheckedField(
        controller: _email,
        check: checkEmail,
        formatters: emailOnly,
        autofocus: _email.text.isEmpty,
        keyboard: TextInputType.emailAddress,
        autofill: AutofillHints.email,
        decoration: InputDecoration(labelText: 'Email', errorText: _emailError),
        onChanged: (_) => setState(() => _emailError = null),
        onSubmitted: checkEmail(_email.text) == null ? _send : null,
      ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _email.text.trim().isEmpty || checkEmail(_email.text) != null ? null : _send,
        child: const Text('Send code'),
      ),
    ];
  }

  List<Widget> _askPassword(BuildContext context, PendingReset reset) {
    final theme = Theme.of(context);
    return [
      Text('Choose a new password', style: theme.textTheme.headlineMedium),
      const SizedBox(height: 8),
      Text.rich(
        TextSpan(
          text: 'If ',
          children: [
            TextSpan(
              text: reset.email,
              style: TextStyle(fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface),
            ),
            const TextSpan(
              text: ' has an account, we sent it a 6-digit code. It works for 10 minutes. Look in Spam if you don’t see it.',
            ),
          ],
        ),
        style: TextStyle(color: theme.colorScheme.onSurfaceVariant, height: 1.45),
      ),
      const SizedBox(height: 24),
      CodeField(
        controller: _code,
        focusNode: _codeFocus,
        enabled: !_saving,
        error: _codeError,
        onChanged: () {
          setState(() => _codeError = null);
          if (_code.text.length == 6) _codeFocus.nextFocus();
        },
      ),
      const SizedBox(height: 16),
      PasswordField(
        controller: _password,
        label: 'New password',
        helper: 'At least 8 characters',
        error: _passwordError,
        autofill: AutofillHints.newPassword,
        onChanged: (_) => setState(() => _passwordError = null),
        onSubmitted: _save,
      ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _canSave ? _save : null,
        child: _saving
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Text('Save and log in'),
      ),
      const SizedBox(height: 16),
      const TermsLink('By logging in you agree to the', align: TextAlign.center),
      const SizedBox(height: 8),
      ResendButton(enabled: !_saving, onResend: _send),
      TextButton(
        onPressed: _saving
            ? null
            : () => setState(() {
                  _reset = null;
                  _codeError = null;
                  _code.clear();
                }),
        child: const Text('Use another email'),
      ),
    ];
  }
}
