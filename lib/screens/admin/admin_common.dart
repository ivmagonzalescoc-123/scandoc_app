import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models.dart';
import '../../services/api.dart';
import '../../state/membership_store.dart';
import '../../widgets/common.dart';

const periods = ['weekly', 'monthly', 'yearly', 'permanent'];

/// Runs an admin action behind a progress dialog. Returns null after showing
/// the error if it failed.
Future<T?> runAdminAction<T>(BuildContext context, String label, Future<T> Function(Api api, String token) action) async {
  final membership = context.read<MembershipStore>();
  try {
    return await withProgress(context, label, () => membership.call(action));
  } catch (e) {
    if (context.mounted) showMessage(context, 'That didn’t work', '$e');
    return null;
  }
}

class LoadError extends StatelessWidget {
  const LoadError(this.error, {super.key, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Text('$error', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      );
}

/// Loads one thing from the API, with pull to refresh and a retry button.
class AdminLoader<T> extends StatefulWidget {
  const AdminLoader({super.key, required this.load, required this.builder});

  final Future<T> Function(Api api, String token) load;
  final List<Widget> Function(BuildContext context, T data, Future<void> Function() reload) builder;

  @override
  State<AdminLoader<T>> createState() => _AdminLoaderState<T>();
}

class _AdminLoaderState<T> extends State<AdminLoader<T>> {
  T? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final data = await context.read<MembershipStore>().call(widget.load);
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (_error != null) LoadError(_error!, onRetry: _load),
          if (data != null)
            ...widget.builder(context, data, _load)
          else if (_error == null)
            const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
        ],
      ),
    );
  }
}

/// A list that loads the next page when scrolled near its end. Give it a new
/// key to start over, for example when a filter changes.
class PagedListView<T> extends StatefulWidget {
  const PagedListView({
    super.key,
    required this.load,
    required this.itemBuilder,
    required this.empty,
    this.header,
    this.cards = true,
  });

  final Future<PagedList<T>> Function(Api api, String token, int page) load;
  final Widget Function(BuildContext context, T item, Future<void> Function() reload) itemBuilder;
  final String empty;

  /// Goes above the items, with how many there are on all pages together.
  final Widget Function(BuildContext context, int total)? header;

  /// Puts every item on a card.
  final bool cards;

  @override
  State<PagedListView<T>> createState() => _PagedListViewState<T>();
}

class _PagedListViewState<T> extends State<PagedListView<T>> {
  List<T> _items = [];
  int _page = 0;
  int _total = 0;
  int _generation = 0;
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _next();
  }

  /// Starts over. With [keepPlace] it loads as many pages as there were, so a
  /// long list stays where it was scrolled to.
  Future<void> _reload({bool keepPlace = false}) {
    _generation++;
    _loading = false;
    return _next(restart: true, pages: keepPlace && _page > 1 ? _page : 1);
  }

  Future<void> _next({bool restart = false, int pages = 1}) async {
    if (_loading || (!restart && !_hasMore)) return;
    final generation = _generation;
    final first = restart ? 1 : _page + 1;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final membership = context.read<MembershipStore>();
      final items = restart ? <T>[] : [..._items];
      late PagedList<T> result;
      var page = first;
      while (true) {
        result = await membership.call((api, token) => widget.load(api, token, page));
        if (!mounted || generation != _generation) return;
        items.addAll(result.items);
        if (!result.hasMore || page >= first + pages - 1) break;
        page++;
      }
      setState(() {
        _items = items;
        _page = page;
        _total = result.total;
        _hasMore = result.hasMore;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final header = _items.isEmpty ? null : widget.header;
    return RefreshIndicator(
      onRefresh: _reload,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 400 && _error == null) _next();
          return false;
        },
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: _items.length + (header == null ? 1 : 2),
          itemBuilder: (context, row) {
            if (header != null && row == 0) return header(context, _total);
            final i = header == null ? row : row - 1;
            if (i < _items.length) {
              final item = widget.itemBuilder(context, _items[i], () => _reload(keepPlace: true));
              return Padding(
                padding: EdgeInsets.only(bottom: widget.cards ? 8 : 14),
                child: widget.cards ? Card(child: item) : item,
              );
            }
            if (_error != null) return LoadError(_error!, onRetry: _items.isEmpty ? _reload : _next);
            if (_loading) {
              return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
            }
            if (_items.isEmpty) {
              return Padding(padding: const EdgeInsets.all(48), child: Text(widget.empty, textAlign: TextAlign.center));
            }
            if (_hasMore) return TextButton(onPressed: _next, child: const Text('Load more'));
            return const SizedBox(height: 88);
          },
        ),
      ),
    );
  }
}

/// Finds accounts. [onSearch] is called once the typing pauses.
class UserSearchField extends StatefulWidget {
  const UserSearchField({super.key, required this.onSearch});

  final ValueChanged<String> onSearch;

  @override
  State<UserSearchField> createState() => _UserSearchFieldState();
}

class _UserSearchFieldState extends State<UserSearchField> {
  Timer? _typing;

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Name, email or mobile number',
          ),
          autocorrect: false,
          onChanged: (text) {
            _typing?.cancel();
            _typing = Timer(const Duration(milliseconds: 400), () => widget.onSearch(text.trim()));
          },
        ),
      );
}

/// A row of choices that scrolls sideways when it doesn't fit.
class FilterChips extends StatelessWidget {
  const FilterChips({super.key, required this.choices, required this.selected, required this.onSelected});

  /// What to call each choice.
  final Map<String, String> choices;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            for (final MapEntry(:key, :value) in choices.entries)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(value),
                  selected: selected == key,
                  onSelected: (_) => onSelected(key),
                ),
              ),
          ],
        ),
      );
}

class EventTile extends StatelessWidget {
  const EventTile(this.event, {super.key, this.showUser = true, this.onTap});

  final SubscriptionEvent event;
  final bool showUser;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final until = event.expiresAt == null ? '' : ' · until ${loc.formatMediumDate(event.expiresAt!)}';
    final amount = event.amountCents ?? 0;
    return ListTile(
      leading: Icon(
        event.action == 'ended' ? Icons.remove_circle_outline : Icons.workspace_premium,
        color: event.action == 'ended' ? null : premiumText(context),
      ),
      title: Text(showUser ? event.userName : event.title),
      subtitle: Text(
        '${showUser ? '${event.title} · ' : ''}${event.how}$until\n'
        '${loc.formatMediumDate(event.createdAt)}',
      ),
      isThreeLine: true,
      trailing: amount > 0 ? Text((amount / 100).toStringAsFixed(2)) : null,
      onTap: onTap,
    );
  }
}
