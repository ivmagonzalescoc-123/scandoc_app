import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'membership_store.dart';

/// What admins and moderators announce: prices, memos, promotion pictures and
/// new versions. Checked when the app opens. The last answer is kept, so it is
/// there at once the next time, also offline.
class NewsStore extends ChangeNotifier {
  NewsStore(this._membership, this._prefs, {this.pictureFolder}) {
    try {
      final cached = _prefs.getString(_newsKey);
      if (cached != null) _news = News.fromJson(jsonDecode(cached) as Map<String, dynamic>);
    } catch (_) {
      // From another version of the app: wait for a new answer.
    }
    _closed = {...?_prefs.getStringList(_closedKey)};
    _read = {...?_prefs.getStringList(_readKey)};
  }

  static const _newsKey = 'scandoc.news';
  static const _closedKey = 'scandoc.closedBanners';
  static const _readKey = 'scandoc.readMemos';

  /// Coming back from the scanner or another app sooner is not opening it.
  static const _awayLongEnough = Duration(minutes: 30);

  final MembershipStore _membership;
  final SharedPreferences _prefs;

  /// Where promotion pictures are kept. Null downloads them again every time.
  final Directory? pictureFolder;
  final _pictures = <int, Uint8List>{};
  News _news = const News();
  late Set<String> _closed, _read;
  AppLifecycleListener? _lifecycle;
  DateTime? _hiddenAt;
  String _person = '';
  int _asked = 0;
  bool _updateShown = false;
  final _memosShown = <int>{};

  /// Starts checking for news.
  void start() {
    _person = _who;
    _membership.addListener(_personChanged);
    _lifecycle = AppLifecycleListener(
      onHide: () => _hiddenAt = DateTime.now(),
      onResume: () {
        final hidden = _hiddenAt;
        if (hidden == null || DateTime.now().difference(hidden) < _awayLongEnough) return;
        _updateShown = false;
        notifyListeners();
        refresh();
      },
    );
    unawaited(_loadPictures());
    refresh();
  }

  @override
  void dispose() {
    _membership.removeListener(_personChanged);
    _lifecycle?.dispose();
    super.dispose();
  }

  /// Memos and prices depend on who is logged in and whether they had Premium.
  String get _who => '${_membership.user?.id} ${_membership.isPremium}';

  void _personChanged() {
    if (_who == _person) return;
    _person = _who;
    refresh();
  }

  Future<void> refresh() async {
    final asked = ++_asked;
    try {
      final json = await _membership.fetchNews();
      if (asked != _asked) return;
      _news = News.fromJson(json);
      await _prefs.setString(_newsKey, jsonEncode(json));
    } catch (_) {
      return; // Offline: keep the last news.
    }
    notifyListeners();
    await _loadPictures();
  }

  /// What Premium costs this person, by period.
  Map<String, PlanPrice> get prices => _news.prices;

  /// Newest first. Only for people with an account.
  List<Memo> get memos => _membership.user == null ? const [] : _news.memos;

  bool isUnread(Memo memo) => !_read.contains('${memo.id}');
  int get unread => memos.where(isUnread).length;

  void markRead(Iterable<Memo> memos) {
    final before = _read.length;
    _read.addAll([for (final m in memos) '${m.id}']);
    if (_read.length == before) return;
    _prefs.setStringList(_readKey, _read.toList());
    notifyListeners();
  }

  /// The promotions to show, once their pictures are here.
  List<(PromoBanner, Uint8List)> get banners => [
        for (final b in _openBanners)
          if (_pictures[b.id] case final picture?) (b, picture),
      ];

  Iterable<PromoBanner> get _openBanners => _news.banners.where((b) => !b.ended && !_closed.contains('${b.id}'));

  /// Hides a promotion on this phone for good.
  void closeBanner(PromoBanner banner) {
    _closed.add('${banner.id}');
    _prefs.setStringList(_closedKey, _closed.toList());
    notifyListeners();
  }

  /// The version this phone has, or empty if it isn't known.
  String get installed => _membership.appVersion;

  /// A newer version, once every time the app is opened.
  AppRelease? takeUpdate() {
    final release = _news.release;
    if (_updateShown || release == null || !isNewerVersion(release.version, installed)) return null;
    _updateShown = true;
    return release;
  }

  /// The newest memo if it wasn't read yet. Old ones only wait in the list.
  Memo? takeMemo() {
    final memo = memos.firstOrNull;
    if (memo == null || !isUnread(memo) || DateTime.now().difference(memo.createdAt).inDays >= 7) return null;
    return _memosShown.add(memo.id) ? memo : null;
  }

  Future<Uint8List> picture(PromoBanner banner) async =>
      _pictures[banner.id] ?? await _membership.bannerPicture(banner.id);

  Future<void> _loadPictures() async {
    final folder = pictureFolder;
    try {
      await folder?.create(recursive: true);
      await for (final file in folder?.list() ?? const Stream<FileSystemEntity>.empty()) {
        final id = file.uri.pathSegments.last.split('.').first;
        if (!_news.banners.any((b) => '${b.id}' == id)) await file.delete();
      }
    } on Exception {
      // Old pictures stay a while longer.
    }
    for (final banner in _openBanners.toList()) {
      if (_pictures.containsKey(banner.id)) continue;
      try {
        final file = folder == null ? null : File('${folder.path}/${banner.id}.jpg');
        if (file != null && await file.exists()) {
          _pictures[banner.id] = await file.readAsBytes();
        } else {
          final picture = await _membership.bannerPicture(banner.id);
          _pictures[banner.id] = picture;
          await file?.writeAsBytes(picture, flush: true);
        }
        notifyListeners();
      } on Exception {
        // Only a promotion: try again the next time.
      }
    }
  }
}

/// Compares versions like 0.10.0 and 0.9.2. False if either can't be read.
bool isNewerVersion(String offered, String installed) {
  List<int>? parts(String version) {
    final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)').firstMatch(version);
    return match == null ? null : [for (var i = 1; i <= 3; i++) int.parse(match[i]!)];
  }

  final a = parts(offered), b = parts(installed);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}
