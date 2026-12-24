import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/api.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

/// Changes the password. The current one is needed, and the server checks it.
class PasswordScreen extends StatefulWidget {
  const PasswordScreen({super.key});

  @override
  State<PasswordScreen> createState() => _PasswordScreenState();
}

class _PasswordScreenState extends State<PasswordScreen> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();
  String? _currentError, _nextError, _againError;
  bool _saving = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _currentError = _current.text.isEmpty ? 'Enter your current password' : null;
      _nextError = _next.text.length < 8 ? 'Use at least 8 characters' : null;
      _againError = _again.text != _next.text ? 'The new passwords don’t match' : null;
    });
    if (_saving || _currentError != null || _nextError != null || _againError != null) return;

    setState(() => _saving = true);
    try {
      await context.read<MembershipStore>().changePassword(_current.text, _next.text);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('Password changed. Other devices were logged out.')));
    } on ApiException catch (e) {
      if (!mounted) return;
      final current = e.fieldErrors['current_password']?.first, next = e.fieldErrors['password']?.first;
      setState(() {
        _currentError = current;
        _nextError = next;
      });
      if (current == null && next == null) showMessage(context, 'Could not change the password', '$e');
    } catch (e) {
      if (mounted) showMessage(context, 'Could not change the password', '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Change password')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            AutofillGroup(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      PasswordField(
                        controller: _current,
                        label: 'Current password',
                        error: _currentError,
                        autofill: AutofillHints.password,
                      ),
                      const SizedBox(height: 14),
                      PasswordField(
                        controller: _next,
                        label: 'New password',
                        helper: 'At least 8 characters',
                        error: _nextError,
                        autofill: AutofillHints.newPassword,
                      ),
                      const SizedBox(height: 14),
                      PasswordField(
                        controller: _again,
                        label: 'New password again',
                        error: _againError,
                        autofill: AutofillHints.newPassword,
                        onSubmitted: _save,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Change password'),
            ),
          ],
        ),
      );
}
