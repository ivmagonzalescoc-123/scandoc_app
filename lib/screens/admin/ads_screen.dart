import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config.dart';
import '../../models.dart';
import '../../state/news_store.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import 'admin_common.dart';

/// Turns each kind of ad on and off. Admins only.
class AdsScreen extends StatelessWidget {
  const AdsScreen({super.key});

  Future<void> _turn(BuildContext context, AdKind ad, Future<void> Function() reload, {required bool on}) async {
    final saved = await runAdminAction(context, 'Saving…', (api, token) => api.setAd(token, ad, on: on));
    if (saved == null || !context.mounted) return;
    context.read<NewsStore>().refresh();
    await reload();
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(title: const Text('Ads')),
        body: AdminLoader<Set<AdKind>>(
          load: (api, token) => api.ads(token),
          builder: (context, on, reload) {
            Widget turn(AdKind ad, IconData icon, String title, {required String whenOn, required String whenOff}) =>
                SwitchListTile(
                  secondary: Icon(icon),
                  title: Text(title),
                  subtitle: Text(on.contains(ad) ? whenOn : whenOff),
                  value: on.contains(ad),
                  onChanged: (value) => _turn(context, ad, reload, on: value),
                );
            const onlyPremium = 'Off: only with Premium';
            final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.4);

            return [
              const SectionTitle('When ScanDoc opens'),
              Card(
                child: turn(
                  AdKind.appOpen,
                  Icons.open_in_full,
                  'Opening ad',
                  whenOn: 'On: a full ad with “Continue to app”',
                  whenOff: 'Off: the app opens without an ad',
                ),
              ),
              const SizedBox(height: 24),
              const SectionTitle('Watch an ad, or get Premium'),
              Card(
                child: Column(
                  children: [
                    turn(
                      AdKind.watermark,
                      Icons.branding_watermark_outlined,
                      'Remove the ScanDoc watermark',
                      whenOn: 'On: one ad for one PDF',
                      whenOff: onlyPremium,
                    ),
                    turn(
                      AdKind.markup,
                      Icons.draw_outlined,
                      'Draw and sign',
                      whenOn: 'On: one ad for each document',
                      whenOff: onlyPremium,
                    ),
                    turn(
                      AdKind.translate,
                      Icons.translate,
                      'Translate',
                      whenOn: 'On: one ad for each document',
                      whenOff: onlyPremium,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Phones hear about a change when ScanDoc is opened with internet. The opening ad then starts or stops '
                'the time after that.\n\n'
                'You don’t see any ads yourself, because staff have everything of Premium. Log out to try them.',
                style: muted,
              ),
              if (testAds) ...[
                const SizedBox(height: 12),
                Text('This version of ScanDoc shows test ads, which earn nothing.', style: muted),
              ],
            ];
          },
        ),
      );
}
