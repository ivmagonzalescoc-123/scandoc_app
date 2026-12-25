import 'package:flutter/services.dart';

import 'countries.dart';

/// A country that mobile numbers can be from.
class Country {
  const Country(this.iso, this.name, this.code, this.min, this.max, [this.trunk = '']);

  /// Two letters, like PH.
  final String iso;
  final String name;

  /// The calling code without the plus, like 63.
  final String code;

  /// How many digits come after the calling code.
  final int min, max;

  /// Written first inside the country only, like the 0 of 0917.
  final String trunk;

  /// An emoji. Phones that don't have it show the two letters.
  String get flag => String.fromCharCodes([for (final letter in iso.codeUnits) letter + 0x1F1E6 - 0x41]);

  /// How a number looks, for the country most people are from.
  String? get example => iso == 'PH' ? '917 123 4567' : null;

  /// What is wrong with a number of these [digits], or null.
  String? problem(String digits) {
    if (iso == 'PH' && !digits.startsWith('9')) return 'Start with 9, like 917 123 4567.';
    if (digits.length >= min && digits.length <= max) return null;
    return 'Enter ${min == max ? 'all $min' : '$min to $max'} digits after +$code.';
  }
}

final philippines = countries.firstWhere((c) => c.iso == 'PH');

/// Where this phone is, from its mobile network, SIM or time zone. It isn't
/// located for this, and it isn't sent anywhere.
Future<Country> thisCountry() async {
  try {
    final iso = await const MethodChannel('scandoc/device').invokeMethod<String>('country');
    return countries.firstWhere((c) => c.iso == iso, orElse: () => philippines);
  } on PlatformException {
    return philippines;
  } on MissingPluginException {
    return philippines;
  }
}

/// The countries that a shared calling code stands for.
const _main = {'US', 'RU', 'GB', 'IT', 'NO', 'AU', 'MA', 'RE', 'FI', 'GP', 'CW'};

/// Reads a number as people type, paste or autofill it: 0917 123 4567,
/// +63 917 123 4567 or 639171234567 all give 9171234567. A number with another
/// country's code changes the country.
(Country, String) readPhone(String text, Country country) {
  var digits = text.replaceAll(RegExp(r'\D'), '');
  final international = text.trimLeft().startsWith('+') || digits.startsWith('00');
  if (international) {
    digits = digits.replaceFirst(RegExp('^0+'), '');
    if (!digits.startsWith(country.code)) {
      final matches = countries.where((c) => digits.startsWith(c.code)).toList()
        ..sort((a, b) => b.code.length != a.code.length
            ? b.code.length - a.code.length
            : (_main.contains(b.iso) ? 1 : 0) - (_main.contains(a.iso) ? 1 : 0));
      if (matches.isEmpty) return (country, _cut(digits, country.max));
      country = matches.first;
    }
    digits = digits.substring(country.code.length);
  } else if (country.iso == 'PH') {
    // The code without its plus, also while typing: no number here starts with 6.
    digits = digits.replaceFirst(RegExp('^630*(?=9)'), '');
  } else if (digits.startsWith(country.code) &&
      digits.length > country.max &&
      digits.length >= country.code.length + country.min) {
    digits = digits.substring(country.code.length);
  }
  while (country.trunk.isNotEmpty && digits.startsWith(country.trunk)) {
    digits = digits.substring(country.trunk.length);
  }
  return (country, _cut(digits, country.max));
}

String _cut(String digits, int most) => digits.length > most ? digits.substring(0, most) : digits;

/// +639171234567 -> +63 917 123 4567.
String showPhone(String number) {
  final (country, digits) = readPhone(number, philippines);
  return '+${country.code} ${groupDigits(digits)}';
}

/// 9171234567 -> 917 123 4567, which is easier to check.
String groupDigits(String digits) => [
      if (digits.isNotEmpty) digits.substring(0, digits.length.clamp(0, 3)),
      if (digits.length > 3) digits.substring(3, digits.length.clamp(3, 6)),
      if (digits.length > 6) digits.substring(6),
    ].join(' ');
