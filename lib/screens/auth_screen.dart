import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/api.dart';
import '../state/membership_store.dart';
import 'upgrade_screen.dart';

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
  bool _loading = false;
  bool _slow = false;
  String? _error;
  bool _offline = false;
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _canSubmit =>
      _email.text.trim().isNotEmpty && _password.text.isNotEmpty && (!_signup || _name.text.trim().isNotEmpty);

  Future<void> _submit() async {
    if (!_canSubmit || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final membership = context.read<MembershipStore>();
    final slowTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _slow = true);
    });
    try {
      final user = _signup
          ? await membership.signUp(_name.text, _email.text, _password.text)
          : await membership.signIn(_email.text, _password.text);
      if (!mounted) return;
      if (widget.thenUpgrade && !user.isPremium) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const UpgradeScreen()),
        );
      } else {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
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
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'You can scan and save PDFs without an account. Log in to upgrade to Premium and unlock everything. '
            'This step needs an internet connection.',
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
            }),
          ),
          const SizedBox(height: 16),
          AutofillGroup(
            child: Column(
              children: [
                if (_signup) ...[
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder()),
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _email,
                  decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.email],
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    helperText: _signup ? 'At least 8 characters' : null,
                    border: const OutlineInputBorder(),
                  ),
                  autofillHints: [_signup ? AutofillHints.newPassword : AutofillHints.password],
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                ),
              ],
            ),
          ),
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
