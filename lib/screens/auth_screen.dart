import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/api.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'forgot_password_screen.dart';
import 'terms_screen.dart';
import 'upgrade_screen.dart';
import 'verify_screen.dart';
import 'welcome_screen.dart';

/// Log in or sign up. Needs internet; everything else in the app works offline.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.thenUpgrade = false});

  /// Continue to the plans after logging in (when the user came from an upgrade prompt).
  final bool thenUpgrade;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _signup = false;
  bool _agreed = false;
  bool _loading = false;
  bool _slow = false;
  String? _error;
  bool _offline = false;

  /// What the server said about each box, by its name there.
  Map<String, List<String>> _fieldErrors = const {};

  final _first = TextEditingController();
  final _last = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    for (final controller in [_first, _last, _phone, _email, _password]) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _canSubmit =>
      [_email, _password, if (_signup) ...[_first, _last, _phone]].every((c) => c.text.trim().isNotEmpty) &&
      (!_signup || _agreed);

  Future<void> _submit() async {
    if (!_canSubmit || _loading) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
      _fieldErrors = const {};
    });
    final membership = context.read<MembershipStore>();
    final slowTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _slow = true);
    });
    PendingSignUp? pending;
    try {
      if (_signup) {
        final result = await membership.signUp(SignUpDetails(
          firstName: _first.text.trim(),
          lastName: _last.text.trim(),
          phone: _phone.text.trim(),
          email: _email.text.trim().toLowerCase(),
          password: _password.text,
        ));
        if (!mounted) return;
        if (result.user != null) return _welcome(result.user!);
        pending = result.pending;
      } else {
        final user = await membership.signIn(_email.text, _password.text);
        if (mounted) _finish(context, user);
      }
    } catch (e) {
      if (!mounted) return;
      final fields = _signup && e is ApiException ? e.fieldErrors : const <String, List<String>>{};
      setState(() {
        _fieldErrors = fields;
        // Shown at its own box when there is one.
        _error = fields.keys.any(_boxes.contains) ? null : '$e';
        _offline = e is NetworkException;
      });
    } finally {
      slowTimer.cancel();
      if (mounted) {
        setState(() {
          _loading = false;
          _slow = false;
        });
      }
    }
    if (pending == null || !mounted) return;
    final user = await Navigator.of(context).push(
      MaterialPageRoute<ApiUser>(builder: (_) => VerifyScreen(signUp: pending!)),
    );
    if (user != null && mounted) _welcome(user);
  }

  Future<void> _forgotPassword() async {
    final user = await Navigator.of(context).push(
      MaterialPageRoute<ApiUser>(builder: (_) => ForgotPasswordScreen(email: _email.text)),
    );
    if (user != null && mounted) _finish(context, user);
  }

  static const _boxes = ['first_name', 'last_name', 'phone', 'email', 'password'];

  void _welcome(ApiUser user) => Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => WelcomeScreen(user: user, onDone: (context) => _finish(context, user)),
        ),
      );

  void _finish(BuildContext context, ApiUser user) {
    if (widget.thenUpgrade && !user.isPremium) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const UpgradeScreen()),
      );
    } else {
      Navigator.of(context).pop();
    }
  }

  Widget _box(
    TextEditingController controller,
    String label,
    String field, {
    String? hint,
    TextInputType? keyboard,
    TextCapitalization capitals = TextCapitalization.none,
    required String autofill,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            errorText: _fieldErrors[field]?.first,
            errorMaxLines: 3,
          ),
          keyboardType: keyboard,
          textCapitalization: capitals,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          autofillHints: [autofill],
          onChanged: (_) => setState(() => _fieldErrors = {..._fieldErrors}..remove(field)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppScaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'You can scan and save without an account. Log in to get Premium and use it on all your devices.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: 16),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Log in')),
              ButtonSegment(value: true, label: Text('Sign up')),
            ],
            selected: {_signup},
            onSelectionChanged: (s) => setState(() {
              _signup = s.first;
              _error = null;
              _fieldErrors = const {};
            }),
          ),
          const SizedBox(height: 16),
          AutofillGroup(
            child: Column(
              children: [
                if (_signup) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _box(_first, 'First name', 'first_name',
                            capitals: TextCapitalization.words, autofill: AutofillHints.givenName),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _box(_last, 'Last name', 'last_name',
                            capitals: TextCapitalization.words, autofill: AutofillHints.familyName),
                      ),
                    ],
                  ),
                  _box(_phone, 'Mobile number', 'phone',
                      hint: '0917 123 4567', keyboard: TextInputType.phone, autofill: AutofillHints.telephoneNumber),
                ],
                _box(_email, 'Email', 'email', keyboard: TextInputType.emailAddress, autofill: AutofillHints.email),
                PasswordField(
                  controller: _password,
                  label: 'Password',
                  helper: _signup ? 'At least 8 characters' : null,
                  error: _fieldErrors['password']?.first,
                  autofill: _signup ? AutofillHints.newPassword : AutofillHints.password,
                  onChanged: (_) => setState(() => _fieldErrors = {..._fieldErrors}..remove('password')),
                  onSubmitted: _submit,
                ),
              ],
            ),
          ),
          if (!_signup)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _loading ? null : _forgotPassword,
                child: const Text('Forgot password?'),
              ),
            ),
          if (_signup) ...[
            const SizedBox(height: 16),
            Text(
              'Admins and moderators can see your details, and when, from which IP address and on which phone you use '
              'your account. Your scans never leave this phone.',
              style: TextStyle(fontSize: 13, height: 1.4, color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            MergeSemantics(
              child: Row(
                children: [
                  Checkbox(value: _agreed, onChanged: (v) => setState(() => _agreed = v!)),
                  const Expanded(child: TermsLink('I agree to the')),
                ],
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(_offline ? Icons.wifi_off : Icons.error_outline, color: theme.colorScheme.onErrorContainer),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_error!, style: TextStyle(color: theme.colorScheme.onErrorContainer))),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _canSubmit && !_loading ? _submit : null,
            child: _loading
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(_signup ? 'Create account' : 'Log in'),
          ),
          if (!_signup) ...[
            const SizedBox(height: 16),
            const TermsLink('By logging in you agree to the', align: TextAlign.center),
          ],
          if (_slow) ...[
            const SizedBox(height: 12),
            Text(
              'Waking up the server. This can take up to a minute…',
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}
