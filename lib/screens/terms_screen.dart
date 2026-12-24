import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/membership_store.dart';
import '../terms.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

void openTerms(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TermsScreen()));

/// The full Terms and Privacy Policy. Works offline.
class TermsScreen extends StatelessWidget {
  const TermsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppScaffold(
      appBar: AppBar(title: const Text('Terms and Privacy')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 32 + MediaQuery.paddingOf(context).bottom),
        children: [
          Text('In effect since $termsDate', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
          for (final part in termsAndPrivacy) ...[
            const SizedBox(height: 28),
            Semantics(header: true, child: Text(part.title, style: theme.textTheme.headlineSmall)),
            for (final (title, text) in part.sections) ...[
              const SizedBox(height: 20),
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              SelectableText(text, style: const TextStyle(height: 1.5)),
            ],
          ],
        ],
      ),
    );
  }
}

/// The short version of the terms.
class TermsSummary extends StatelessWidget {
  const TermsSummary({super.key});

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (final line in termsSummary)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(Icons.check, size: 20, color: Theme.of(context).colorScheme.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(line, style: const TextStyle(height: 1.45))),
                ],
              ),
            ),
        ],
      );
}

/// [before], followed by a link to the full text.
class TermsLink extends StatefulWidget {
  const TermsLink(this.before, {super.key, this.align = TextAlign.start});

  final String before;
  final TextAlign align;

  @override
  State<TermsLink> createState() => _TermsLinkState();
}

class _TermsLinkState extends State<TermsLink> {
  late final _tap = TapGestureRecognizer()..onTap = () => openTerms(context);

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(
          text: '${widget.before} ',
          children: [
            TextSpan(
              text: 'Terms and Privacy Policy',
              recognizer: _tap,
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
              ),
            ),
          ],
        ),
        textAlign: widget.align,
        style: const TextStyle(height: 1.4),
      );
}

/// Asks people who logged in before these terms existed, or before they changed.
/// They can always log out instead and keep using their documents.
class AgreeScreen extends StatefulWidget {
  const AgreeScreen({super.key});

  @override
  State<AgreeScreen> createState() => _AgreeScreenState();
}

class _AgreeScreenState extends State<AgreeScreen> {
  Future<void> _agree() async {
    final membership = context.read<MembershipStore>();
    try {
      await withProgress(context, 'Saving…', membership.acceptTerms);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not save this', '$e');
    }
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 32, 20, 16),
                  children: [
                    Text('Before you go on', style: Theme.of(context).textTheme.headlineMedium),
                    const SizedBox(height: 8),
                    const Text('ScanDoc now has Terms and a Privacy Policy. In short:', style: TextStyle(height: 1.4)),
                    const SizedBox(height: 20),
                    const TermsSummary(),
                    const SizedBox(height: 4),
                    const TermsLink('Read the full'),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton(onPressed: _agree, child: const Text('I agree')),
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: () => context.read<MembershipStore>().signOut(),
                      child: const Text('Log out and keep my documents'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}
