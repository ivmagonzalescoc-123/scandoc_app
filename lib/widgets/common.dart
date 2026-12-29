import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../checks.dart';
import '../screens/auth_screen.dart';
import '../screens/upgrade_screen.dart';
import '../models.dart';
import '../services/api.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import 'checked_field.dart';

export '../theme.dart' show premiumButton, premiumText;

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

String formatWhen(BuildContext context, DateTime time) {
  final loc = MaterialLocalizations.of(context);
  final clock = loc.formatTimeOfDay(TimeOfDay.fromDateTime(time));
  return DateUtils.isSameDay(time, DateTime.now()) ? 'Today, $clock' : '${loc.formatShortMonthDay(time)}, $clock';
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

/// Says at the bottom what was done, with a button to undo it. It stays there
/// when another page opens, so [undo] can't count on this one.
void showUndo(ScaffoldMessengerState messenger, String text, VoidCallback undo) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(
    content: Text(text),
    persist: false,
    duration: const Duration(seconds: 6),
    action: SnackBarAction(label: 'Undo', onPressed: undo),
  ));

Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? body,
  required String action,
  bool destructive = false,
  String cancel = 'Cancel',
  bool dismissible = true,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: dismissible,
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

Future<String?> promptText(
  BuildContext context, {
  required String title,
  required String initial,
  bool multiline = false,
  int most = 100,
}) =>
    showDialog<String>(context: context, builder: (_) => _TextPrompt(title, initial, multiline, most));

class _TextPrompt extends StatefulWidget {
  const _TextPrompt(this.title, this.initial, this.multiline, this.most);

  final String title, initial;
  final bool multiline;

  /// The most characters it can have, on one line.
  final int most;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _controller = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _controller,
          autofocus: true,
          inputFormatters: widget.multiline ? null : [LengthLimitingTextInputFormatter(widget.most)],
          minLines: 1,
          maxLines: widget.multiline ? 5 : 1,
          textCapitalization: widget.multiline ? TextCapitalization.sentences : TextCapitalization.none,
          onSubmitted: widget.multiline ? null : (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, _controller.text), child: const Text('Save')),
        ],
      );
}

/// Asks for a first and last name. Returns null if cancelled or unchanged.
Future<FullName?> promptName(BuildContext context, ApiUser user) =>
    showDialog<FullName>(context: context, builder: (_) => _NamePrompt(user));

class _NamePrompt extends StatefulWidget {
  const _NamePrompt(this.user);

  final ApiUser user;

  @override
  State<_NamePrompt> createState() => _NamePromptState();
}

class _NamePromptState extends State<_NamePrompt> {
  late final _first = TextEditingController(text: widget.user.firstName ?? widget.user.name);
  late final _last = TextEditingController(text: widget.user.lastName ?? '');

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    super.dispose();
  }

  FullName get _name => (first: _first.text.trim(), last: _last.text.trim());

  bool get _canSave =>
      _name.first.isNotEmpty &&
      _name.last.isNotEmpty &&
      checkName(_name.first) == null &&
      checkName(_name.last) == null &&
      _name != (first: widget.user.firstName ?? '', last: widget.user.lastName ?? '');

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Name'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, controller) in [('First name', _first), ('Last name', _last)])
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: CheckedField(
                  controller: controller,
                  check: checkName,
                  formatters: nameOnly,
                  decoration: InputDecoration(labelText: label),
                  capitals: TextCapitalization.words,
                  onChanged: (_) => setState(() {}),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: _canSave ? () => Navigator.pop(context, _name) : null, child: const Text('Save')),
        ],
      );
}

/// A password box with a button to show what was typed.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.helper,
    this.check,
    this.error,
    this.autofill,
    this.formatters,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? helper, error, autofill;
  final String? Function(String text)? check;
  final List<TextInputFormatter>? formatters;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => CheckedField(
        controller: widget.controller,
        check: widget.check,
        obscure: _hidden,
        autofill: widget.autofill,
        formatters: widget.formatters,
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
        onSubmitted: widget.onSubmitted,
      );
}

/// A slider with its name above it.
class LabeledSlider extends StatelessWidget {
  const LabeledSlider(
    this.label, {
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onSliding,
  });

  final String label;
  final double value, min, max;
  final ValueChanged<double> onChanged;

  /// Whether a finger is on it.
  final ValueChanged<bool>? onSliding;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          SizedBox(
            height: 36,
            child: Semantics(
              label: label,
              child: Slider(
                value: value,
                min: min,
                max: max,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onChanged: onChanged,
                onChangeStart: (_) => onSliding?.call(true),
                onChangeEnd: (_) => onSliding?.call(false),
              ),
            ),
          ),
        ],
      );
}

/// Shows a blocking progress dialog while [task] runs.
Future<T> withProgress<T>(BuildContext context, String label, Future<T> Function() task) =>
    withSteps(context, label, (_) => task());

/// What [withSteps] gives its task to deal with after someone tapped Stop.
class Stopped implements Exception {
  const Stopped();
}

/// Like [withProgress], for work that can take minutes. [task] gets a function
/// that changes the text, to show how far it is. With [canStop] there is a
/// button to stop, and after that the function throws [Stopped].
Future<T> withSteps<T>(
  BuildContext context,
  String label,
  Future<T> Function(void Function(String label) say) task, {
  bool canStop = false,
}) async {
  final text = ValueNotifier(label);
  final stopped = ValueNotifier(false);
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
            Expanded(child: ValueListenableBuilder(valueListenable: text, builder: (_, label, _) => Text(label))),
          ],
        ),
        actions: canStop
            ? [
                ValueListenableBuilder(
                  valueListenable: stopped,
                  builder: (_, done, _) => TextButton(
                    onPressed: done ? null : () => stopped.value = true,
                    child: Text(done ? 'Stopping…' : 'Stop'),
                  ),
                ),
              ]
            : null,
      ),
    ),
  );
  try {
    return await task((label) {
      if (stopped.value) throw const Stopped();
      text.value = label;
    });
  } finally {
    navigator.pop();
  }
}

/// Like [withProgress], for work that goes page by page. [verb] starts the
/// text, for example "Saving". [task] gets a function for the finished pages.
Future<T> withPages<T>(
  BuildContext context,
  String verb,
  int total,
  Future<T> Function(void Function(int done) progress) task,
) {
  String label(int done) => total == 1 ? '$verb the page…' : '$verb page ${done < total ? done + 1 : total} of $total…';
  return withSteps(context, label(0), (say) => task((done) => say(label(done))));
}

/// Opens a page, and waits until it has moved off the screen again. A document
/// it shows can only be closed then.
Future<T?> openPage<T>(BuildContext context, Widget page) {
  final route = MaterialPageRoute<T>(builder: (_) => page);
  Navigator.of(context).push(route);
  return route.completed;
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

/// Runs [action] for premium members, and waits for it; otherwise leads to login
/// and/or the plans.
Future<void> requirePremium(BuildContext context, String feature, FutureOr<void> Function() action) async {
  final membership = context.read<MembershipStore>();
  if (membership.hasFullAccess) {
    membership.notePremiumUse();
    return action();
  }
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
