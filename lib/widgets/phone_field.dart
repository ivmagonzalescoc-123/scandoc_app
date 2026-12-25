import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/api.dart';
import '../services/countries.dart';
import '../services/phone.dart';
import '../state/membership_store.dart';
import 'checked_field.dart';
import 'glass.dart';

/// A mobile number that is being typed: its country and the digits after the
/// calling code.
class PhoneController extends TextEditingController {
  /// Starts with [number], or empty in the country where this phone is.
  PhoneController([String? number]) {
    if (number != null) {
      final (country, digits) = readPhone(number, philippines);
      _country = country;
      text = groupDigits(digits);
    } else {
      thisCountry().then((found) {
        // Not when someone was faster and typed or chose already.
        if (!_disposed && text.isEmpty && _country == philippines) country = found;
      });
    }
  }

  bool _disposed = false;
  Country _country = philippines;
  Country get country => _country;

  set country(Country country) {
    if (country == _country) return;
    _country = country;
    final (_, digits) = readPhone(text, country);
    final grouped = groupDigits(digits);
    value = TextEditingValue(text: grouped, selection: TextSelection.collapsed(offset: grouped.length));
    notifyListeners();
  }

  /// The country of a number that was pasted or filled in.
  void _read(Country country) {
    if (country == _country) return;
    _country = country;
    notifyListeners();
  }

  String get digits => text.replaceAll(' ', '');

  /// The whole number, like +639171234567, or null while it is empty.
  String? get number => digits.isEmpty ? null : '+${country.code}$digits';

  String? get problem => digits.isEmpty ? null : country.problem(digits);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Asks for a mobile number. The flag and calling code in front can be tapped
/// to choose another country. It takes no more digits than that country has.
class PhoneField extends StatelessWidget {
  const PhoneField({
    super.key,
    required this.controller,
    required this.label,
    this.error,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
  });

  final PhoneController controller;
  final String label;
  final String? error;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;

  TextEditingValue _format(TextEditingValue before, TextEditingValue now) {
    final cursor = now.selection.isValid ? now.selection.end : now.text.length;
    // One more digit than fits, also in the middle, changes nothing.
    final full = before.text.replaceAll(' ', '').length >= controller.country.max;
    if (full && cursor > 0 && now.text.replaceRange(cursor - 1, cursor, '') == before.text) return before;

    final (country, digits) = readPhone(now.text, controller.country);
    controller._read(country);
    // The cursor stays in front of the same digits.
    final after = RegExp(r'\d').allMatches(now.text.substring(cursor)).length;
    final front = math.max(0, digits.length - after);
    final grouped = groupDigits(digits);
    return TextEditingValue(
      text: grouped,
      selection: TextSelection.collapsed(
        offset: front == digits.length ? grouped.length : groupDigits(digits.substring(0, front)).length,
      ),
    );
  }

  Future<void> _choose(BuildContext context) async {
    final chosen = await Navigator.of(context).push(
      MaterialPageRoute<Country>(builder: (_) => CountryScreen(chosen: controller.country)),
    );
    if (chosen == null) return;
    controller.country = chosen;
    onChanged?.call(controller.text);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final country = controller.country;
          return CheckedField(
            controller: controller,
            check: (_) => controller.problem,
            formatters: [TextInputFormatter.withFunction(_format)],
            keyboard: TextInputType.phone,
            action: onSubmitted == null ? TextInputAction.next : TextInputAction.done,
            autofocus: autofocus,
            onSubmitted: onSubmitted,
            autofill: AutofillHints.telephoneNumber,
            onChanged: onChanged,
            decoration: InputDecoration(
              labelText: label,
              hintText: country.example,
              floatingLabelBehavior: FloatingLabelBehavior.always,
              errorText: error,
              prefixIcon: Semantics(
                button: true,
                label: 'Country: ${country.name}, +${country.code}',
                excludeSemantics: true,
                onTap: () => _choose(context),
                child: InkWell(
                  onTap: () => _choose(context),
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(country.flag, style: const TextStyle(fontSize: 20, height: 1.2)),
                        const SizedBox(width: 6),
                        Text('+${country.code}', style: Theme.of(context).textTheme.bodyLarge),
                        const Icon(Icons.arrow_drop_down, size: 20),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}

/// Lets people add, change or remove the mobile number of their account.
Future<void> editPhone(BuildContext context, ApiUser user) => showGlassSheet<void>(
      context,
      title: user.phone == null ? 'Add your mobile number' : 'Mobile number',
      builder: (_) => [_PhoneForm(user.phone)],
    );

class _PhoneForm extends StatefulWidget {
  const _PhoneForm(this.now);

  /// The number of the account, if it has one.
  final String? now;

  @override
  State<_PhoneForm> createState() => _PhoneFormState();
}

class _PhoneFormState extends State<_PhoneForm> {
  late final _phone = PhoneController(widget.now);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  bool get _canSave => !_busy && _phone.number != null && _phone.number != widget.now && _phone.problem == null;

  Future<void> _save(String? number) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<MembershipStore>().updatePhone(number);
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(number == null ? 'Number removed' : 'Number saved')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = (e is ApiException ? e.fieldErrors['phone']?.first : null) ?? '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'A number is optional and belongs to one account only. You still log in with your email.',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.4),
            ),
            const SizedBox(height: 20),
            PhoneField(
              controller: _phone,
              label: 'Mobile number',
              error: _error,
              autofocus: widget.now == null,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: () {
                if (_canSave) _save(_phone.number);
              },
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _canSave ? () => _save(_phone.number) : null,
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Save number'),
            ),
            if (widget.now != null) ...[
              const SizedBox(height: 8),
              TextButton(onPressed: _busy ? null : () => _save(null), child: const Text('Remove my number')),
            ],
          ],
        ),
      );
}

/// Every country, with a box to search by name or calling code.
class CountryScreen extends StatefulWidget {
  const CountryScreen({super.key, required this.chosen});

  final Country chosen;

  @override
  State<CountryScreen> createState() => _CountryScreenState();
}

class _CountryScreenState extends State<CountryScreen> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final search = _search.trim().toLowerCase();
    final code = search.replaceFirst('+', '');
    final found = search.isEmpty
        // The one that is chosen now comes first.
        ? [widget.chosen, for (final c in countries) if (c != widget.chosen) c]
        : [
            for (final c in countries)
              if (c.name.toLowerCase().contains(search) || c.iso.toLowerCase() == search || (code.isNotEmpty && c.code.startsWith(code))) c,
          ];
    return AppScaffold(
      appBar: AppBar(title: const Text('Country')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              autocorrect: false,
              decoration: const InputDecoration(hintText: 'Search by name or code', prefixIcon: Icon(Icons.search)),
              onChanged: (text) => setState(() => _search = text),
            ),
          ),
          Expanded(
            child: found.isEmpty
                ? const Padding(padding: EdgeInsets.all(32), child: Text('No country found. Check the spelling.'))
                : ListView.builder(
                    itemCount: found.length,
                    itemBuilder: (context, i) {
                      final country = found[i];
                      return ListTile(
                        leading: Text(country.flag, style: const TextStyle(fontSize: 24)),
                        title: Text(country.name),
                        trailing: Text('+${country.code}', style: Theme.of(context).textTheme.bodyLarge),
                        selected: country == widget.chosen,
                        onTap: () => Navigator.pop(context, country),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
