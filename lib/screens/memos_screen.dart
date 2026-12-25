import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/news_store.dart';
import '../widgets/glass.dart';

/// The memos from admins and moderators. Opening it marks them all as read.
class MemosScreen extends StatefulWidget {
  const MemosScreen({super.key});

  @override
  State<MemosScreen> createState() => _MemosScreenState();
}

class _MemosScreenState extends State<MemosScreen> {
  /// Unread when the screen opened, so they still stand out.
  late final Set<int> _unread;

  @override
  void initState() {
    super.initState();
    final news = context.read<NewsStore>();
    _unread = {for (final m in news.memos) if (news.isUnread(m)) m.id};
    WidgetsBinding.instance.addPostFrameCallback((_) => news.markRead(news.memos));
  }

  @override
  Widget build(BuildContext context) {
    final memos = context.watch<NewsStore>().memos;
    return AppScaffold(
      appBar: AppBar(title: const Text('Memos')),
      body: memos.isEmpty
          ? const Center(child: Text('No memos yet.'))
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: memos.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) => MemoCard(memos[i], unread: _unread.contains(memos[i].id)),
            ),
    );
  }
}

class MemoCard extends StatelessWidget {
  const MemoCard(this.memo, {super.key, this.unread = false, this.trailing});

  final Memo memo;
  final bool unread;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        title: Text(memo.title, style: TextStyle(fontWeight: unread ? FontWeight.w800 : FontWeight.w600)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Text(memo.body, style: TextStyle(color: theme.colorScheme.onSurface, height: 1.4)),
            const SizedBox(height: 6),
            Text(
              '${unread ? 'New, ' : ''}${MaterialLocalizations.of(context).formatMediumDate(memo.createdAt)}',
              style: TextStyle(fontSize: 13, color: unread ? theme.colorScheme.primary : null),
            ),
          ],
        ),
        trailing: trailing,
      ),
    );
  }
}
