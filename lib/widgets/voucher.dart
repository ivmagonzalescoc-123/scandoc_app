import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import 'common.dart';
import 'glass.dart';
import 'ticket.dart';

/// Splits a code in groups of four. The server ignores the dashes.
String groupCode(String code) => code.replaceAllMapped(RegExp(r'.{4}(?=.)'), (m) => '${m[0]}-');

/// Asks for a voucher code and adds its Premium to the account. Below the code
/// is who to contact to buy one, for [plan] if it was chosen.
Future<void> redeemVoucher(BuildContext context, {String plan = ''}) async {
  final added = await showGlassSheet<bool>(
    context,
    title: 'Redeem a voucher',
    builder: (_) => [_RedeemForm(plan)],
  );
  if (added == true && context.mounted) showMessage(context, 'Voucher added', 'You’re on Premium. Enjoy!');
}

class _RedeemForm extends StatefulWidget {
  const _RedeemForm(this.plan);

  final String plan;

  @override
  State<_RedeemForm> createState() => _RedeemFormState();
}

class _RedeemFormState extends State<_RedeemForm> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _redeem() async {
    if (_busy || _code.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<MembershipStore>().redeemVoucher(_code.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TicketPiece(
            tear: TearSide.bottom,
            gradient: Brand.bed,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Voucher code',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _code,
                    enabled: !_busy,
                    textAlign: TextAlign.center,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9 -]')),
                      LengthLimitingTextInputFormatter(20),
                      TextInputFormatter.withFunction((_, now) => now.copyWith(text: now.text.toUpperCase())),
                    ],
                    style: const TextStyle(
                      color: Brand.navy,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5,
                    ),
                    decoration: const InputDecoration(
                      fillColor: Colors.white,
                      hintText: 'XXXX-XXXX-XXXX',
                      hintStyle: TextStyle(color: Color(0xFF6B7A95), fontWeight: FontWeight.w500),
                    ),
                    onChanged: (_) => setState(() => _error = null),
                    onSubmitted: (_) => _redeem(),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.error_outline, size: 18, color: Colors.white),
                          const SizedBox(width: 6),
                          Expanded(child: Text(_error!, style: const TextStyle(color: Colors.white))),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy || _code.text.trim().isEmpty ? null : _redeem,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFB45309),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: Colors.white24,
                      disabledForegroundColor: Colors.white70,
                    ),
                    child: Text(_busy ? 'Checking…' : 'Redeem'),
                  ),
                ],
              ),
            ),
          ),
          TicketPiece(
            tear: TearSide.top,
            perforated: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'No code yet? Contact the developer on Facebook to buy '
                    '${widget.plan.isEmpty ? 'one' : 'a ${widget.plan.toLowerCase()} Premium voucher'}.',
                    style: TextStyle(color: muted),
                  ),
                  const SizedBox(height: 14),
                  const DeveloperContact(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The developer's name with a link to their Facebook profile.
class DeveloperContact extends StatelessWidget {
  const DeveloperContact({super.key});

  Future<void> _open(BuildContext context) async {
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(developerFacebook), mode: LaunchMode.externalApplication);
    } on PlatformException {
      // Shown below.
    }
    if (!opened && context.mounted) showMessage(context, 'Could not open Facebook', developerFacebook);
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const DevBadge(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(developerName, style: Theme.of(context).textTheme.titleMedium),
                    Text(
                      'Developer of ScanDoc',
                      style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () => _open(context),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1666D8), foregroundColor: Colors.white),
            icon: const Icon(Icons.facebook),
            label: const Text('Contact on Facebook'),
          ),
        ],
      );
}

/// A code symbol with a small "dev" under it.
class DevBadge extends StatelessWidget {
  const DevBadge({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(gradient: Brand.bed, borderRadius: BorderRadius.circular(14)),
          child: const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.code, size: 22, color: Colors.white),
              Text(
                'dev',
                textScaler: TextScaler.noScaling,
                style: TextStyle(color: Colors.white, fontSize: 11, height: 1, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      );
}
