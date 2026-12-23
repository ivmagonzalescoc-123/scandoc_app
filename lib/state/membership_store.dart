import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models.dart';
import '../services/api.dart';

/// The app works fully offline. The network is only used to sign up, log in,
/// upgrade, and re-check the account. The last known account is cached on the
/// device, so Premium keeps working offline until its paid period ends.
class MembershipStore extends ChangeNotifier {
  MembershipStore(this._api, this._prefs, this._token, this._user, this._syncedAt) {
    _lifecycle = AppLifecycleListener(onResume: refresh);
    refresh();
  }

  static const _tokenKey = 'scandoc.token';
  static const _userKey = 'scandoc.user.v1';
  static const _syncedKey = 'scandoc.syncedAt';
  static const _secure = FlutterSecureStorage();

  final Api _api;
  final SharedPreferences _prefs;
  String? _token;
  ApiUser? _user;
  DateTime? _syncedAt;
  late final AppLifecycleListener _lifecycle;

  /// Signed-in user from the last successful sync, or null without an account.
  ApiUser? get user => _user;
  /// Has a paid membership.
  bool get isPremium => _user?.isPremium ?? false;

  /// Is an admin or moderator.
  bool get isStaff => _user?.isStaff ?? false;

  /// May edit pages and export without the watermark.
  bool get hasFullAccess => freeForAll || isPremium || isStaff;

  /// When the account was last confirmed with the server.
  DateTime? get syncedAt => _syncedAt;

  static Future<MembershipStore> load(Api api) async {
    final prefs = await SharedPreferences.getInstance();
    final token = await _secure.read(key: _tokenKey);
    final cached = prefs.getString(_userKey);
    final synced = prefs.getInt(_syncedKey);
    final user = token != null && cached != null ? ApiUser.fromJson(jsonDecode(cached) as Map<String, dynamic>) : null;
    return MembershipStore(
      api,
      prefs,
      user == null ? null : token,
      user,
      synced == null ? null : DateTime.fromMillisecondsSinceEpoch(synced),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _saveSession(String token, ApiUser user) async {
    _token = token;
    _user = user;
    _syncedAt = DateTime.now();
    notifyListeners();
    await _secure.write(key: _tokenKey, value: token);
    await _prefs.setString(_userKey, jsonEncode(user.toJson()));
    await _prefs.setInt(_syncedKey, _syncedAt!.millisecondsSinceEpoch);
  }

  Future<void> _clearSession() async {
    _token = null;
    _user = null;
    _syncedAt = null;
    notifyListeners();
    await _secure.delete(key: _tokenKey);
    await _prefs.remove(_userKey);
    await _prefs.remove(_syncedKey);
  }

  /// Re-checks the account with the server. Offline failures are ignored.
  Future<void> refresh() async {
    final token = _token;
    if (token == null) return;
    try {
      final user = await _api.me(token);
      // The user may have logged out while a sleeping server was starting.
      if (_token == token) await _saveSession(token, user);
    } on ApiException catch (e) {
      // Token revoked or account removed: continue without an account.
      if (e.status == 401 && _token == token) await _clearSession();
    } on NetworkException {
      // Offline: keep using the cached account.
    }
  }

  static String get _deviceName => Platform.isIOS ? 'iOS device' : 'Android device';

  Future<ApiUser> signIn(String email, String password) async {
    final res = await _api.login(email.trim().toLowerCase(), password, _deviceName);
    await _saveSession(res.token, res.user);
    return res.user;
  }

  Future<ApiUser> signUp(String name, String email, String password) async {
    final res = await _api.register(name.trim(), email.trim().toLowerCase(), password, _deviceName);
    await _saveSession(res.token, res.user);
    return res.user;
  }

  Future<void> signOut() async {
    final token = _token;
    // Best effort: when offline the token is still forgotten on this device.
    if (token != null) {
      try {
        await _api.logout(token);
      } catch (_) {}
    }
    await _clearSession();
  }

  /// Runs an API call for the signed-in user, ending the session if the server
  /// no longer accepts it.
  Future<T> call<T>(Future<T> Function(Api api, String token) request) async {
    final token = _token;
    if (token == null) throw ApiException(401, 'Please log in first.');
    try {
      return await request(_api, token);
    } on ApiException catch (e) {
      if (e.status == 401) {
        if (_token == token) await _clearSession();
        throw ApiException(401, 'Your session has ended. Please log in again.');
      }
      // Access may have been taken away since the last check.
      if (e.status == 403) await refresh();
      rethrow;
    }
  }

  Future<void> _withToken(Future<ApiUser> Function(String token) request) async {
    final (token, user) = await call((_, token) async => (token, await request(token)));
    if (_token == token) await _saveSession(token, user);
  }

  Future<void> updateName(String name) => _withToken((t) => _api.updateName(t, name.trim()));
  Future<void> upgrade(String period) => _withToken((t) => _api.subscribe(t, period));
  Future<void> redeemVoucher(String code) => _withToken((t) => _api.redeemVoucher(t, code.trim()));
  Future<void> cancel() => _withToken(_api.cancelSubscription);
}
