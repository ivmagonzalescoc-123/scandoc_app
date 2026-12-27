import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../screens/inbox_screen.dart';
import '../services/scanner.dart';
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

/// "until January 6, 2027", or that it has no end yet.
String untilDay(BuildContext context, DateTime? until) =>
    until == null ? 'for now' : 'until ${MaterialLocalizations.of(context).formatShortDate(until)}';

/// Tells people without an account that they can have Premium for free now.
class FreePremiumOffer extends StatelessWidget {
  const FreePremiumOffer({super.key});

  @override
  Widget build(BuildContext context) {
    final free = context.select<NewsStore, ({String name, DateTime? until})?>((n) => n.freeForNewcomers);
    if (free == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        child: ListTile(
          leading: Icon(Icons.card_giftcard, color: premiumText(context)),
          title: Text(free.name, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('Premium is free ${untilDay(context, free.until)}. Make a free account to use it.'),
        ),
      ),
    );
  }
}

/// Promotion pictures, all with the shape of [bannerSize]. Several take turns, and
/// after the last comes the first. Takes no room when there are none.
class PromoBanners extends StatelessWidget {
  const PromoBanners({super.key});

  /// Wider would push the scan buttons down on a tablet.
  static const _maxWidth = 560.0;

  @override
  Widget build(BuildContext context) {
    final news = context.watch<NewsStore>();
    final banners = news.banners;
    if (banners.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: banners.length == 1
              ? AspectRatio(aspectRatio: bannerSize.aspectRatio, child: _PromoCard.of(news, banners.single))
              : _Carousel(news, banners),
        ),
      ),
    );
  }
}

class _Carousel extends StatefulWidget {
  const _Carousel(this.news, this.banners);

  final NewsStore news;
  final List<(PromoBanner, Uint8List)> banners;

  @override
  State<_Carousel> createState() => _CarouselState();
}

class _CarouselState extends State<_Carousel> {
  static const _each = Duration(seconds: 5);

  /// Far from the start, so that people can swipe back too.
  static const _rounds = 1000;

  late final _pages = PageController(initialPage: widget.banners.length * _rounds);
  late final _shown = ValueNotifier(_pages.initialPage);
  Timer? _timer;
  bool _held = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _wait();
  }

  @override
  void didUpdateWidget(_Carousel old) {
    super.didUpdateWidget(old);
    final count = widget.banners.length;
    if (count == old.banners.length) return;
    // One was closed or added: the same place in the list shows another one.
    final at = _shown.value % old.banners.length;
    final page = count * _rounds + at % count;
    _shown.value = page;
    if (_pages.hasClients) _pages.jumpToPage(page);
    _wait();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    _shown.dispose();
    super.dispose();
  }

  /// Goes on after a while, unless nothing should move by itself on this phone.
  void _wait() {
    _timer?.cancel();
    if (_held || MediaQuery.disableAnimationsOf(context) || !TickerMode.valuesOf(context).enabled) return;
    _timer = Timer(_each, _next);
  }

  void _next() {
    if (!mounted || !_pages.hasClients) return;
    final visible = WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    // Turning a page starts the next wait.
    if (!visible) return _wait();
    _pages.nextPage(duration: const Duration(milliseconds: 500), curve: Curves.easeInOutCubic);
  }

  void _hold(bool held) {
    _held = held;
    _wait();
  }

  @override
  Widget build(BuildContext context) {
    final banners = widget.banners, scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        AspectRatio(
          aspectRatio: bannerSize.aspectRatio,
          child: Listener(
            onPointerDown: (_) => _hold(true),
            onPointerUp: (_) => _hold(false),
            onPointerCancel: (_) => _hold(false),
            child: PageView.builder(
              controller: _pages,
              clipBehavior: Clip.none,
              onPageChanged: (page) {
                _shown.value = page;
                _wait();
              },
              itemBuilder: (_, page) => Padding(
                key: ValueKey(page),
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: _PromoCard.of(widget.news, banners[page % banners.length]),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder(
          valueListenable: _shown,
          builder: (_, page, _) => Semantics(
            label: 'Promotion ${page % banners.length + 1} of ${banners.length}',
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < banners.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    width: i == page % banners.length ? 18 : 6,
                    height: 6,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: i == page % banners.length ? scheme.primary : scheme.primary.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PromoCard extends StatelessWidget {
  const _PromoCard(this.banner, this.picture, {required this.onClose});

  _PromoCard.of(NewsStore news, (PromoBanner, Uint8List) b)
      : this(b.$1, b.$2, onClose: () => news.closeBanner(b.$1));

  final PromoBanner banner;
  final Uint8List picture;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final link = banner.link;
    return Stack(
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
              // Older ones can have another shape: the middle of those is shown.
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
    );
  }
}
