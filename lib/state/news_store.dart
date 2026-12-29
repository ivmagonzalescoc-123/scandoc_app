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
      if (cached != null) {
        final json = jsonDecode(cached) as Map<String, dynamic>;
        _newsFor = json[_forKey] as int?;
        _news = News.fromJson(json);
      }
    } catch (_) {
      // From another version of the app: wait for a new answer.
    }
    _prefs.remove('scandoc.closedBanners'); // Up to 0.4.0 promotions stayed closed for good.
    _read = {...?_prefs.getStringList(_readKey)};
  }

  static const _newsKey = 'scandoc.news';
  static const _readKey = 'scandoc.readMemos';
  static const _seenKey = 'scandoc.noticesSeen';

  /// Goes into the kept news, with the ID of the person it was for.
  static const _forKey = 'for_user';

  /// The first time, older notices are not called new.
  static const _newForDays = 7;

  /// Coming back from the scanner or another app sooner is not opening it.
  static const _awayLongEnough = Duration(minutes: 30);

  final MembershipStore _membership;
  final SharedPreferences _prefs;

  /// Where promotion pictures are kept. Null downloads them again every time.
  final Directory? pictureFolder;
  final _pictures = <int, Uint8List>{};
  News _news = const News();
  int? _newsFor;
  late Set<String> _read;

  /// Promotions closed since the app was opened or someone logged in.
  final _closed = <int>{};
  AppLifecycleListener? _lifecycle;
  DateTime? _hiddenAt;
  String _person = '';
  int? _userId;
  int _asked = 0;
  bool _updateShown = false;
  final _memosShown = <int>{};

  /// Starts checking for news.
  void start() {
    _person = _who;
    _userId = _membership.user?.id;
    _membership.addListener(_personChanged);
    _lifecycle = AppLifecycleListener(
      onHide: () => _hiddenAt = DateTime.now(),
      onResume: () {
        final hidden = _hiddenAt;
        if (hidden == null || DateTime.now().difference(hidden) < _awayLongEnough) return;
        _updateShown = false;
        _closed.clear();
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

  /// Prices and notices depend on who is logged in and on their Premium.
  String get _who => '${_membership.user?.id} ${_membership.isPremium} ${_membership.user?.freeName} '
      '${_membership.user?.premiumUntil}';

  void _personChanged() {
    if (_who == _person) return;
    _person = _who;
    final before = _userId;
    _userId = _membership.user?.id;
    if (_userId != null && _userId != before && _closed.isNotEmpty) {
      _closed.clear();
      notifyListeners();
    }
    refresh();
  }

  Future<void> refresh() async {
    final asked = ++_asked;
    final person = _membership.user?.id;
    try {
      final json = {...await _membership.fetchNews(), _forKey: person};
      if (asked != _asked) return;
      _news = News.fromJson(json);
      _newsFor = person;
      await _prefs.setString(_newsKey, jsonEncode(json));
    } catch (_) {
      return; // Offline: keep the last news.
    }
    notifyListeners();
    await _loadPictures();
  }

  /// Whether an admin turned this ad on. As far as this phone knows: a change
  /// arrives when ScanDoc is opened with internet.
  bool showsAd(AdKind ad) => _news.ads.contains(ad);

  /// Whether this person gets the ad while the app opens. Premium has no ads.
  bool get opensWithAd =>
      showsAd(AdKind.appOpen) && !_membership.hasFullAccess && !_membership.mustAcceptTerms;

  /// What Premium costs this person, by period.
  Map<String, PlanPrice> get prices => _news.prices;

  /// The free Premium that someone gets who makes an account now. Null for
  /// people who have one.
  ({String name, DateTime? until})? get freeForNewcomers {
    final free = _membership.user == null ? _news.freePremium : null;
    return free?.until?.isBefore(DateTime.now()) ?? false ? null : free;
  }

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

  /// About the account of whoever is logged in, newest first. Never those of
  /// the person who used this phone before.
  List<Notice> get notices =>
      _membership.user == null || _newsFor != _membership.user!.id ? const [] : _news.notices;

  String get _mySeenKey => '$_seenKey.${_membership.user?.id}';

  bool isNew(Notice notice) {
    final since = _prefs.getInt(_mySeenKey) ??
        DateTime.now().subtract(const Duration(days: _newForDays)).millisecondsSinceEpoch;
    return notice.createdAt.millisecondsSinceEpoch > since;
  }

  int get newNotices => notices.where(isNew).length;

  void markSeen() {
    final newest = notices.firstOrNull;
    if (newest == null || !isNew(newest)) return;
    _prefs.setInt(_mySeenKey, newest.createdAt.millisecondsSinceEpoch);
    notifyListeners();
  }

  /// The promotions to show, once their pictures are here.
  List<(PromoBanner, Uint8List)> get banners => [
        for (final b in _openBanners)
          if (_pictures[b.id] case final picture?) (b, picture),
      ];

  Iterable<PromoBanner> get _openBanners => _news.banners.where((b) => !b.ended && !_closed.contains(b.id));

  /// Hides a promotion until the app is opened again or someone logs in.
  void closeBanner(PromoBanner banner) {
    _closed.add(banner.id);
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
