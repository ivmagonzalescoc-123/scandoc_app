import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config.dart';
import '../../models.dart';
import '../../services/ads.dart';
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

  Future<void> _preview(BuildContext context) async {
    try {
      await withProgress(context, 'Loading the ad…', OpeningAd.preview);
    } catch (e) {
      if (context.mounted) showMessage(context, 'No ad to show', '$e');
    }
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
                child: Column(
                  children: [
                    turn(
                      AdKind.appOpen,
                      Icons.open_in_full,
                      'Opening ad',
                      whenOn: 'On: a full ad with “Continue to app”',
                      whenOff: 'Off: the app opens without an ad',
                    ),
                    // Not with real ads: an admin who taps their own can lose the account.
                    if (testAds)
                      ListTile(
                        leading: const Icon(Icons.play_circle_outline),
                        title: const Text('Try it now'),
                        subtitle: const Text('Shows a test ad on this phone'),
                        onTap: () => _preview(context),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'You don’t get this ad yourself, and neither do other staff and people with Premium. To see it like everyone '
                'else, log out, close ScanDoc in your recent apps and open it again. It only shows when ScanDoc starts, not '
                'when someone comes back to it.',
                style: muted,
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
                'Log out to try the others: staff have everything of Premium, so you don’t need to watch any.',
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
