import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../screens/inbox_screen.dart';
import '../state/news_store.dart';
import 'common.dart';

/// Opens a link from a promotion or an update outside the app.
Future<void> openLink(BuildContext context, String link) async {
  var opened = false;
  try {
    opened = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
  } on PlatformException {
    // Shown below.
  }
  if (!opened && context.mounted) showMessage(context, 'Could not open the link', link);
}

/// Tells about a newer version. "Later" asks again the next time the app opens.
Future<void> showUpdate(BuildContext context, AppRelease release, String installed) async {
  final update = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      icon: const Icon(Icons.system_update),
      title: const Text('Update available'),
      content: SingleChildScrollView(
        child: Text(
          'ScanDoc ${release.version} is ready. You have $installed.'
          '${release.notes.isEmpty ? '' : '\n\n${release.notes}'}'
          '\n\nThe download is on ${Uri.parse(release.link).host}. Your documents stay on this phone.',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Later')),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Update')),
      ],
    ),
  );
  if (update == true && context.mounted) await openLink(context, release.link);
}

Future<void> showMemo(BuildContext context, Memo memo) async {
  final news = context.read<NewsStore>();
  final others = news.unread - 1;
  final all = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [MemoSender(memo), const SizedBox(height: 12), Text(memo.title)],
      ),
      content: SingleChildScrollView(child: Text(memo.body)),
      actions: [
        if (others > 0) TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text('See $others more')),
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('OK')),
      ],
    ),
  );
  news.markRead([memo]);
  if (all == true && context.mounted) openInbox(context, memos: true);
}

void openInbox(BuildContext context, {bool memos = false}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => InboxScreen(memos: memos)));

/// A bell with a red dot while there is a new notification or memo.
class InboxBell extends StatelessWidget {
  const InboxBell({super.key});

  @override
  Widget build(BuildContext context) {
    final count = context.select<NewsStore, int>((n) => n.newNotices + n.unread);
    return IconButton(
      onPressed: () => openInbox(context),
      tooltip: count == 0 ? 'Notifications' : 'Notifications, $count new',
      icon: Badge(
        isLabelVisible: count > 0,
        smallSize: 11,
        backgroundColor: newDotColor,
        child: const Icon(Icons.notifications_outlined),
      ),
    );
  }
}

/// Promotion pictures. Takes no room when there are none.
class PromoBanners extends StatelessWidget {
  const PromoBanners({super.key});

  static const _maxHeight = 240.0;

  @override
  Widget build(BuildContext context) {
    final news = context.watch<NewsStore>();
    final banners = news.banners;
    if (banners.isEmpty) return const SizedBox.shrink();
    Widget card((PromoBanner, Uint8List) b) => _PromoCard(b.$1, b.$2, onClose: () => news.closeBanner(b.$1));

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: LayoutBuilder(
        builder: (context, box) {
          // With several, the edge of the next one shows that there are more.
          final width = banners.length == 1 ? box.maxWidth : box.maxWidth * 0.92 - 8;
          final height = banners.map((b) => width * b.$1.height / b.$1.width).reduce(math.max);
          return SizedBox(
            height: math.min(height, _maxHeight),
            child: banners.length == 1
                ? card(banners.single)
                : PageView(
                    controller: PageController(viewportFraction: 0.92),
                    padEnds: false,
                    children: [
                      for (final b in banners)
                        Padding(key: ValueKey(b.$1.id), padding: const EdgeInsets.only(right: 8), child: card(b)),
                    ],
                  ),
          );
        },
      ),
    );
  }
}

class _PromoCard extends StatelessWidget {
  const _PromoCard(this.banner, this.picture, {required this.onClose});

  final PromoBanner banner;
  final Uint8List picture;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final link = banner.link;
    return Center(
      child: AspectRatio(
        aspectRatio: banner.width / banner.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              label: 'Promotion',
              image: true,
              button: link != null,
              child: GestureDetector(
                onTap: link == null ? null : () => openLink(context, link),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.memory(picture, fit: BoxFit.cover, gaplessPlayback: true),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                onPressed: onClose,
                tooltip: 'Close promotion',
                icon: const DecoratedBox(
                  decoration: BoxDecoration(color: Color(0x990B1E4A), shape: BoxShape.circle),
                  child: Padding(padding: EdgeInsets.all(5), child: Icon(Icons.close, size: 18, color: Colors.white)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
