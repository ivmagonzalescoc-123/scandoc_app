import 'package:flutter/services.dart';

/// What is wrong with something people typed, or null if it is right. The
/// server checks everything again; these only tell people sooner. Empty is
/// left to the button, which waits until everything is filled in.

String? checkName(String text) {
  final name = text.trim();
  return name.isEmpty || name.contains(RegExp(r'\p{L}', unicode: true)) ? null : 'Use letters.';
}

String? checkEmail(String text) {
  final email = text.trim();
  return email.isEmpty || RegExp(r'^[^\s@]+@[^\s@.]+(\.[^\s@.]+)*\.[^\s@.]{2,}$').hasMatch(email)
      ? null
      : 'Enter a full email address, like ana@gmail.com.';
}

String? checkPassword(String text, {int least = 8}) =>
    text.isEmpty || text.length >= least ? null : 'Use at least $least characters';

String? checkLink(String text) {
  final link = Uri.tryParse(text.trim());
  return text.trim().isEmpty || (link != null && link.scheme == 'https' && link.host.contains('.'))
      ? null
      : 'Enter a full link that starts with https://.';
}

String? checkVersion(String text) =>
    text.trim().isEmpty || RegExp(r'^\d+\.\d+\.\d+$').hasMatch(text.trim()) ? null : 'Enter a version like 0.3.0.';

/// Letters and what else names are written with, like O'Neil, Jr. or Ann-Marie.
final nameOnly = <TextInputFormatter>[
  FilteringTextInputFormatter.allow(RegExp(r"[\p{L}\p{M} .'’-]", unicode: true)),
  LengthLimitingTextInputFormatter(100),
];

final emailOnly = <TextInputFormatter>[
  FilteringTextInputFormatter.deny(RegExp(r'\s')),
  LengthLimitingTextInputFormatter(255),
];

/// What every keyboard can type. Other letters can be stored in more than one
/// way, and then a PDF would not open with the right password.
final pdfPasswordOnly = <TextInputFormatter>[
  FilteringTextInputFormatter.allow(RegExp('[ -~]')),
  LengthLimitingTextInputFormatter(64),
];

/// Digits, and not more than a number can have.
List<TextInputFormatter> digitsOnly(int most) =>
    [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(most)];
