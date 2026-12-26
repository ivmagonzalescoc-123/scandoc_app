import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/office_builder.dart';
import '../services/page_text.dart';
import '../services/translator.dart';
import '../state/documents_store.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

/// Reads the text of a page and translates it on the phone.
///
/// Google asks for its badge beside every translation, a button that says
/// "Translate with Google", and the text at the end of this screen:
/// https://docs.cloud.google.com/translate/attribution
class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key, required this.docId, this.page = 0});

  final String docId;

  /// The page to start with, counted from 0.
  final int page;

  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  static const _fromKey = 'scandoc.translateFrom', _toKey = 'scandoc.translateTo';

  late int _at = widget.page;
  TranslateLanguage _from = TranslateLanguage.english, _to = TranslateLanguage.tagalog;

  /// The paragraphs of this page, or null while it is being read.
  List<String>? _text;
  String? _result;

  @override
  void initState() {
    super.initState();
    _restoreLanguages();
    _read();
  }

  Future<void> _restoreLanguages() async {
    final prefs = await SharedPreferences.getInstance();
    TranslateLanguage? saved(String key) => TranslateLanguage.values.asNameMap()[prefs.getString(key)];
    if (!mounted || _result != null) return;
    setState(() {
      _from = saved(_fromKey) ?? _from;
      _to = saved(_toKey) ?? _to;
    });
  }

  Future<void> _read() async {
    final store = context.read<DocumentsStore>();
    final doc = store.byId(widget.docId);
    if (doc == null || doc.pages.isEmpty) return;
    _at = _at.clamp(0, doc.pages.length - 1);
    final page = doc.pages[_at], root = store.storage.root.path;
    setState(() => _text = _result = null);
    var text = const <String>[];
    try {
      await recognizeText(doc.withPages([page]), root);
      text = [for (final p in joinLines(readPageText(root, page) ?? const [])) p.text];
    } catch (_) {
      // Shown as a page without text.
    }
    if (mounted && doc.pages[_at].id == page.id) setState(() => _text = text);
  }

  void _open(int page) {
    _at = page;
    _read();
  }

  void _choose({TranslateLanguage? from, TranslateLanguage? to}) {
    setState(() {
      _from = from ?? _from;
      _to = to ?? _to;
      _result = null;
    });
    SharedPreferences.getInstance().then((prefs) {
      prefs.setString(_fromKey, _from.name);
      prefs.setString(_toKey, _to.name);
    });
  }

  Future<void> _translate() async {
    final text = _text!, from = _from, to = _to;
    try {
      final missing = await missingLanguages([from, to]);
      if (!mounted) return;
      if (missing.isNotEmpty) {
        final names = missing.map(languageName).join(' and ');
        final ok = await confirm(
          context,
          title: 'Download $names?',
          body: 'About ${missing.length * 30} MB, only once. After that, translating works without internet.',
          action: 'Download',
        );
        if (!ok || !mounted) return;
        await withSteps(context, 'Downloading…', (say) async {
          for (final language in missing) {
            say('Downloading ${languageName(language)}…');
            await downloadLanguage(language);
          }
        });
        if (!mounted) return;
      }
      final result =
          await withProgress(context, 'Translating…', () => translateParagraphs(text, from: from, to: to));
      if (mounted) setState(() => _result = result.join('\n\n'));
    } on LanguageDownloadException catch (e) {
      if (mounted) showMessage(context, e.title, '$e');
    } catch (e) {
      if (mounted) showMessage(context, 'Could not translate this page', '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = context.watch<DocumentsStore>().byId(widget.docId);
    if (doc == null || doc.pages.isEmpty) {
      return AppScaffold(appBar: AppBar(), body: const Center(child: Text('This document no longer exists.')));
    }
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final text = _text, result = _result, pages = doc.pages.length;
    return AppScaffold(
      appBar: AppBar(title: const Text('Translate')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          Row(
            children: [
              Expanded(child: _language('From', _from, readableLanguages, (l) => _choose(from: l))),
              IconButton(
                // The app can't read every language it can translate to.
                onPressed: readableLanguages.contains(_to) ? () => _choose(from: _to, to: _from) : null,
                icon: const Icon(Icons.swap_horiz),
                tooltip: 'Swap languages',
              ),
              Expanded(child: _language('To', _to, translateLanguages, (l) => _choose(to: l))),
            ],
          ),
          if (pages > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: _at > 0 ? () => _open(_at - 1) : null,
                  icon: const Icon(Icons.chevron_left),
                  tooltip: 'Page before',
                ),
                Text('Page ${_at + 1} of $pages'),
                IconButton(
                  onPressed: _at < pages - 1 ? () => _open(_at + 1) : null,
                  icon: const Icon(Icons.chevron_right),
                  tooltip: 'Next page',
                ),
              ],
            ),
          const SizedBox(height: 12),
          if (text == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else if (text.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('ScanDoc could not read any text on this page. It reads languages with the letters A to Z.'),
              ),
            )
          else ...[
            FilledButton.icon(
              onPressed: result != null || _from == _to ? null : _translate,
              icon: const Icon(Icons.translate),
              label: const Text('Translate with Google'),
            ),
            if (_from == _to)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Choose two different languages.', style: TextStyle(color: muted)),
              ),
            const SizedBox(height: 16),
            if (result != null) ...[
              _TextCard(
                title: languageName(_to),
                text: result,
                direction: readsFromRight(_to) ? TextDirection.rtl : TextDirection.ltr,
                footer: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _GoogleBadge(),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: result));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context)
                                .showSnackBar(const SnackBar(content: Text('Translation copied')));
                          },
                          icon: const Icon(Icons.copy, size: 20),
                          label: const Text('Copy'),
                        ),
                        TextButton.icon(
                          onPressed: () => SharePlus.instance.share(ShareParams(text: result, subject: doc.name)),
                          icon: const Icon(Icons.share, size: 20),
                          label: const Text('Share'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            _TextCard(title: 'Text on this page', text: text.join('\n\n')),
          ],
          const SizedBox(height: 20),
          Text(
            'A translation by a computer can be wrong. Don’t rely on it for contracts, medicine or the law.',
            style: TextStyle(fontSize: 13, color: muted),
          ),
          const SizedBox(height: 8),
          Text(
            'THIS SERVICE MAY CONTAIN TRANSLATIONS POWERED BY GOOGLE. GOOGLE DISCLAIMS ALL WARRANTIES RELATED TO THE '
            'TRANSLATIONS, EXPRESS OR IMPLIED, INCLUDING ANY WARRANTIES OF ACCURACY, RELIABILITY, AND ANY IMPLIED '
            'WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.',
            style: TextStyle(fontSize: 11, color: muted),
          ),
        ],
      ),
    );
  }

  Widget _language(
    String label,
    TranslateLanguage value,
    List<TranslateLanguage> choices,
    ValueChanged<TranslateLanguage> onChanged,
  ) =>
      DropdownButtonFormField<TranslateLanguage>(
        // Built again when the languages are swapped.
        key: ValueKey((label, value)),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final l in choices)
            DropdownMenuItem(value: l, child: Text(languageName(l), overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (l) => onChanged(l!),
      );
}

class _TextCard extends StatelessWidget {
  const _TextCard({required this.title, required this.text, this.direction, this.footer});

  final String title, text;
  final TextDirection? direction;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              SelectableText(text, textDirection: direction, style: const TextStyle(height: 1.45)),
              if (footer != null) ...[const SizedBox(height: 14), footer!],
            ],
          ),
        ),
      );
}

/// Google's own picture, which may not be changed.
class _GoogleBadge extends StatelessWidget {
  const _GoogleBadge();

  @override
  Widget build(BuildContext context) => Image.asset(
        Theme.of(context).brightness == Brightness.dark
            ? 'assets/google/translate-white.png'
            : 'assets/google/translate.png',
        height: 16,
        semanticLabel: 'Powered by Google Translate',
      );
}
