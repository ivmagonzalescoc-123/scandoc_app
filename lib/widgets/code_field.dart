import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The box for the 6-digit code from an email.
class CodeField extends StatelessWidget {
  const CodeField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    this.enabled = true,
    this.error,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onChanged;
  final bool enabled;
  final String? error;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: true,
        enabled: enabled,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        style: const TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w700,
          letterSpacing: 14,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        decoration: InputDecoration(
          hintText: '000000',
          hintStyle: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.35)),
          errorText: error,
          errorMaxLines: 3,
        ),
        onChanged: (_) => onChanged(),
      );
}

/// "Send a new code", which can be tapped a minute after the last one was sent.
class ResendButton extends StatefulWidget {
  const ResendButton({super.key, required this.onResend, this.enabled = true});

  /// Sends the code and tells whether that worked.
  final Future<bool> Function() onResend;
  final bool enabled;

  @override
  State<ResendButton> createState() => _ResendButtonState();
}

class _ResendButtonState extends State<ResendButton> {
  static const _wait = 60;

  Timer? _timer;
  int _seconds = _wait;

  @override
  void initState() {
    super.initState();
    _countDown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _countDown() {
    _timer?.cancel();
    _seconds = _wait;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _seconds--);
      if (_seconds <= 0) timer.cancel();
    });
  }

  Future<void> _resend() async {
    if (await widget.onResend() && mounted) setState(_countDown);
  }

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: _seconds > 0 || !widget.enabled ? null : _resend,
        child: Text(_seconds > 0 ? 'Send a new code in $_seconds s' : 'Send a new code'),
      );
}
