import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/news_store.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'login_activity_screen.dart';
import 'upgrade_screen.dart';

/// Shows on the bell and on a tab that something is new. The same red on light
/// and dark.
const newDotColor = Color(0xFFE5252A);

class NewDot extends StatelessWidget {
  const NewDot({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'New',
        child: Container(
          width: 9,
          height: 9,
          decoration: const BoxDecoration(color: newDotColor, shape: BoxShape.circle),
        ),
      );
}

/// What happened to someone's own account, and the memos from staff to
/// everyone. A tab has a red dot until what is on it was read.
class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key, this.memos = false});

  /// Starts with the memos. Otherwise with the tab that has something new.
  final bool memos;

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> with SingleTickerProviderStateMixin {
  late final NewsStore _news = context.read<NewsStore>();
  late final TabController _tabs;

  /// How long a tab is open before what is on it counts as read. Without it
  /// nobody would see the dot of the tab this starts with.
  static const _readAfter = Duration(seconds: 2);
  Timer? _reading;
  int? _readingTab;

  /// New when they were shown, so their titles stay bold until this is closed.
  final _newNotices = <String>{};
  final _newMemos = <int>{};

  @override
  void initState() {
    super.initState();
    final onlyMemos = _news.newNotices == 0 && _news.unread > 0;
    _tabs = TabController(length: 2, vsync: this, initialIndex: widget.memos || onlyMemos ? 1 : 0)..addListener(_look);
    _news.addListener(_look);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _look();
      _news.refresh();
    });
  }

  @override
  void dispose() {
    _reading?.cancel();
    _news.removeListener(_look);
    _tabs.dispose();
    super.dispose();
  }

  void _look() {
    if (!mounted || _tabs.indexIsChanging) return;
    final memos = _tabs.index == 1;
    setState(() {
      if (memos) {
        _newMemos.addAll([for (final m in _news.memos) if (_news.isUnread(m)) m.id]);
      } else {
        _newNotices.addAll([for (final n in _news.notices) if (_news.isNew(n)) n.id]);
      }
    });
    if (_readingTab != _tabs.index) _reading?.cancel();
    _readingTab = _tabs.index;
    if ((_reading?.isActive ?? false) || (memos ? _news.unread : _news.newNotices) == 0) return;
    _reading = Timer(_readAfter, () => memos ? _news.markRead(_news.memos) : _news.markSeen());
  }

  @override
  Widget build(BuildContext context) {
    final news = context.watch<NewsStore>();
    Widget tab(String label, bool isNew) => Tab(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
              if (isNew) ...[const SizedBox(width: 6), const NewDot()],
            ],
          ),
        );
    Widget list(String empty, List<Widget> items) => RefreshIndicator(
          onRefresh: news.refresh,
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: items.isEmpty ? 1 : items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) => items.isEmpty
                ? Padding(padding: const EdgeInsets.all(48), child: Text(empty, textAlign: TextAlign.center))
                : items[i],
          ),
        );

    return AppScaffold(
      appBar: AppBar(
        title: const Text('Inbox'),
        bottom: TabBar(
          controller: _tabs,
          dividerColor: Colors.transparent,
          tabs: [tab('Notifications', news.newNotices > 0), tab('Memos', news.unread > 0)],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          list(
            'No notifications yet. Changes to your Premium and the security of your account show here.',
            [for (final n in news.notices) _NoticeCard(n, isNew: _newNotices.contains(n.id))],
          ),
          list(
            'No memos yet. Messages from the ScanDoc team show here.',
            [for (final m in news.memos) MemoCard(m, unread: _newMemos.contains(m.id))],
          ),
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard(this.notice, {required this.isNew});

  final Notice notice;
  final bool isNew;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final date = notice.date;
    final body = date == null
        ? notice.body
        : notice.body.replaceAll('{date}', MaterialLocalizations.of(context).formatShortDate(date));
    final screen = switch (notice.open) {
      'plans' => const UpgradeScreen(),
      'logins' => const LoginActivityScreen(),
      _ => null,
    };
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        leading: switch (notice.kind) {
          'premium' => Icon(Icons.workspace_premium, color: premiumText(context)),
          'security' => Icon(Icons.gpp_maybe_outlined, color: scheme.error),
          _ => const Icon(Icons.notifications_outlined),
        },
        title: _Title(notice.title, isNew: isNew),
        subtitle: _Body(body, notice.createdAt),
        trailing: screen == null ? null : const Icon(Icons.chevron_right),
        onTap: screen == null ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)),
      ),
    );
  }
}

/// A message from staff. In color, so it isn't mistaken for a notification.
class MemoCard extends StatelessWidget {
  const MemoCard(this.memo, {super.key, this.unread = false, this.trailing});

  final Memo memo;
  final bool unread;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: Color.alphaBlend(scheme.primary.withValues(alpha: 0.12), scheme.surface),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MemoSender(memo),
                  const SizedBox(height: 8),
                  _Title(memo.title, isNew: unread),
                  _Body(memo.body, memo.createdAt),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// Who wrote a memo, to put above it.
class MemoSender extends StatelessWidget {
  const MemoSender(this.memo, {super.key});

  final Memo memo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.campaign, size: 16, color: scheme.onPrimary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'From ${memo.sender}',
              style: TextStyle(color: scheme.onPrimary, fontSize: 13, height: 1.2, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text, {required this.isNew});

  final String text;
  final bool isNew;

  @override
  Widget build(BuildContext context) => Text(
        text,
        semanticsLabel: isNew ? 'New: $text' : null,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: isNew ? FontWeight.w800 : FontWeight.w600),
      );
}

class _Body extends StatelessWidget {
  const _Body(this.text, this.at);

  final String text;
  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        Text(text, style: TextStyle(color: scheme.onSurface, height: 1.4)),
        const SizedBox(height: 6),
        Text(formatWhen(context, at), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
      ],
    );
  }
}
