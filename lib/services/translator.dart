import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

export 'package:google_mlkit_translation/google_mlkit_translation.dart' show TranslateLanguage;

/// The language is not there yet. [slow] when Android still downloads it.
class LanguageDownloadException implements Exception {
  const LanguageDownloadException({this.slow = false});

  final bool slow;

  String get title => slow ? 'Still downloading' : 'The language was not downloaded';

  @override
  String toString() => slow
      ? 'Your internet is slow at the moment. The download goes on by itself, so come back in a few minutes.'
      : 'Check your internet connection and the free space on your phone (about 30 MB for each language), then try again.';
}

/// Languages the app can read from a scan: those with Latin letters.
final readableLanguages = [
  for (final l in translateLanguages)
    if (!_otherLetters.contains(l)) l,
];

/// Every language, with the ones used most here first.
final translateLanguages = [
  TranslateLanguage.english,
  TranslateLanguage.tagalog,
  ...[
    for (final l in TranslateLanguage.values)
      if (l != TranslateLanguage.english && l != TranslateLanguage.tagalog) l,
  ]..sort((a, b) => languageName(a).compareTo(languageName(b))),
];

const _otherLetters = {
  TranslateLanguage.arabic,
  TranslateLanguage.belarusian,
  TranslateLanguage.bengali,
  TranslateLanguage.bulgarian,
  TranslateLanguage.chinese,
  TranslateLanguage.georgian,
  TranslateLanguage.greek,
  TranslateLanguage.gujarati,
  TranslateLanguage.hebrew,
  TranslateLanguage.hindi,
  TranslateLanguage.japanese,
  TranslateLanguage.kannada,
  TranslateLanguage.korean,
  TranslateLanguage.macedonian,
  TranslateLanguage.marathi,
  TranslateLanguage.persian,
  TranslateLanguage.russian,
  TranslateLanguage.tamil,
  TranslateLanguage.telugu,
  TranslateLanguage.thai,
  TranslateLanguage.ukrainian,
  TranslateLanguage.urdu,
};

/// Written from right to left.
bool readsFromRight(TranslateLanguage language) => const {
      TranslateLanguage.arabic,
      TranslateLanguage.hebrew,
      TranslateLanguage.persian,
      TranslateLanguage.urdu,
    }.contains(language);

String languageName(TranslateLanguage language) => switch (language) {
      TranslateLanguage.tagalog => 'Filipino',
      TranslateLanguage.haitian => 'Haitian Creole',
      _ => language.name[0].toUpperCase() + language.name.substring(1),
    };

/// Which of these still have to be downloaded, once.
Future<List<TranslateLanguage>> missingLanguages(List<TranslateLanguage> languages) async {
  final models = OnDeviceTranslatorModelManager();
  return [
    for (final l in languages)
      if (!await models.isModelDownloaded(l.bcpCode)) l,
  ];
}

Future<void> downloadLanguage(TranslateLanguage language) async {
  try {
    // Without internet Android keeps waiting for it, so ask first.
    await InternetAddress.lookup('google.com').timeout(const Duration(seconds: 10));
    final done = await OnDeviceTranslatorModelManager()
        .downloadModel(language.bcpCode, isWifiRequired: false)
        .timeout(
          const Duration(minutes: 5),
          onTimeout: () => throw const LanguageDownloadException(slow: true),
        );
    if (!done) throw const LanguageDownloadException();
  } on PlatformException {
    throw const LanguageDownloadException();
  } on TimeoutException {
    throw const LanguageDownloadException();
  } on SocketException {
    throw const LanguageDownloadException();
  }
}

/// Translates on the phone, with Google's tool. One paragraph at a time, because
/// it is made for short texts.
Future<List<String>> translateParagraphs(
  List<String> paragraphs, {
  required TranslateLanguage from,
  required TranslateLanguage to,
}) async {
  final translator = OnDeviceTranslator(sourceLanguage: from, targetLanguage: to);
  try {
    return [for (final p in paragraphs) await translator.translateText(p)];
  } finally {
    await translator.close();
  }
}
