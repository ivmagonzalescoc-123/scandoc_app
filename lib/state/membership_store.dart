import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models.dart';
import '../services/api.dart';

/// The app works fully offline. The network is only used to sign up, log in,
/// upgrade, and re-check the account. The last known account is cached on the
/// device, encrypted, so Premium keeps working offline until its paid period ends.
class MembershipStore extends ChangeNotifier {
  MembershipStore(this._api, this._prefs, this._token, this._user, this._syncedAt) {
    final avatar = _prefs.getString(_avatarKey);
    if (_user != null && avatar != null) {
      _avatar = base64Decode(avatar);
      _avatarVersion = _prefs.getString(_avatarVersionKey);
    }
    _api.shareDevice = _user?.termsAccepted ?? false;
    _api.premiumUses = _prefs.getInt(_premiumUsesKey) ?? 0;
    _lifecycle = AppLifecycleListener(onResume: () {
      // Closing the scanner or a share sheet counts as coming back too.
      if (DateTime.now().difference(_checkedAt).abs() >= _checkAgainAfter) refresh();
    });
    refresh();
  }

  static const _tokenKey = 'scandoc.token';
  static const _accountKey = 'scandoc.account';
  // Until version 0.1 these were in the preferences, readable as plain text.
  static const _oldUserKey = 'scandoc.user.v1';
  static const _oldSyncedKey = 'scandoc.syncedAt';
  static const _avatarKey = 'scandoc.avatar';
  static const _avatarVersionKey = 'scandoc.avatarVersion';
  static const _premiumUsesKey = 'scandoc.premiumUses';
  static const _noPageLimitKey = 'scandoc.noPageLimit';
  static const _secure = FlutterSecureStorage();

  final Api _api;
  final SharedPreferences _prefs;
  String? _token;
  ApiUser? _user;
  DateTime? _syncedAt;
  Uint8List? _avatar;
  String? _avatarVersion;
  late final AppLifecycleListener _lifecycle;

  /// When the server was last asked about the account.
  DateTime _checkedAt = DateTime.now();
  static const _checkAgainAfter = Duration(minutes: 1);

  /// Signed-in user from the last successful sync, or null without an account.
  ApiUser? get user => _user;

  /// The profile photo, kept on the device so it shows offline.
  Uint8List? get avatar => _avatar;

  /// Has a paid membership. Setting the phone's clock back does not make an
  /// ended one last longer; a day of difference can be an honest mistake.
  bool get isPremium => (_user?.isPremium ?? false) && !_clockTurnedBack;

  bool get _clockTurnedBack =>
      _syncedAt != null && DateTime.now().isBefore(_syncedAt!.subtract(const Duration(days: 1)));

  /// Is an admin or moderator.
  bool get isStaff => _user?.isStaff ?? false;

  /// Has every Premium feature.
  bool get hasFullAccess => freeForAll || isPremium || isStaff;

  /// Whether one scan stops at a number of pages. Only Premium can turn this
  /// off, so it is on again when Premium ends.
  bool get limitsPages => !hasFullAccess || !(_prefs.getBool(_noPageLimitKey) ?? false);

  Future<void> setLimitsPages(bool on) async {
    await (on ? _prefs.remove(_noPageLimitKey) : _prefs.setBool(_noPageLimitKey, true));
    notifyListeners();
  }

  /// Counts the use of a Premium tool. The server compares it with who has
  /// Premium, to find changed copies of the app.
  void notePremiumUse() {
    if (_user == null || freeForAll) return;
    _prefs.setInt(_premiumUsesKey, ++_api.premiumUses);
  }

  /// Whether to ask the user to agree to the Terms and Privacy Policy.
  bool get mustAcceptTerms => _user != null && !_user!.termsAccepted;

  /// When the account was last confirmed with the server.
  DateTime? get syncedAt => _syncedAt;

  static Future<MembershipStore> load(Api api) async {
    final prefs = await SharedPreferences.getInstance();
    final token = await _secure.read(key: _tokenKey);
    final account = await _secure.read(key: _accountKey);
    var cached = account == null ? null : jsonDecode(account) as Map<String, dynamic>;
    final old = prefs.getString(_oldUserKey);
    if (old != null) {
      if (cached == null && token != null) {
        cached = {'user': jsonDecode(old), 'synced_at': prefs.getInt(_oldSyncedKey)};
        await _secure.write(key: _accountKey, value: jsonEncode(cached));
      }
      await prefs.remove(_oldUserKey);
      await prefs.remove(_oldSyncedKey);
    }
    final synced = cached?['synced_at'] as int?;
    final user = token != null && cached != null ? ApiUser.fromJson(cached['user'] as Map<String, dynamic>) : null;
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
    _api.shareDevice = user.termsAccepted;
    notifyListeners();
    await _secure.write(key: _tokenKey, value: token);
    await _secure.write(
      key: _accountKey,
      value: jsonEncode({'user': user.toJson(), 'synced_at': _syncedAt!.millisecondsSinceEpoch}),
    );
  }

  Future<void> _clearSession() async {
    _token = null;
    _user = null;
    _avatar = null;
    _avatarVersion = null;
    _syncedAt = null;
    _api.shareDevice = false;
    _api.premiumUses = 0;
    notifyListeners();
    await _prefs.remove(_premiumUsesKey);
    // The next person on this phone has not read the warning.
    await _prefs.remove(_noPageLimitKey);
    await _secure.delete(key: _tokenKey);
    await _secure.delete(key: _accountKey);
    await _prefs.remove(_avatarKey);
    await _prefs.remove(_avatarVersionKey);
  }

  Future<void> _setAvatar(Uint8List? jpeg, String? version) async {
    _avatar = jpeg;
    _avatarVersion = version;
    notifyListeners();
    if (jpeg == null || version == null) {
      await _prefs.remove(_avatarKey);
      await _prefs.remove(_avatarVersionKey);
    } else {
      await _prefs.setString(_avatarKey, base64Encode(jpeg));
      await _prefs.setString(_avatarVersionKey, version);
    }
  }

  /// Downloads the profile photo if it was changed on another device.
  Future<void> _syncAvatar() async {
    final token = _token, version = _user?.avatarVersion;
    if (token == null || version == _avatarVersion) return;
    try {
      final jpeg = version == null ? null : await _api.avatar(token);
      if (_token == token && _user?.avatarVersion == version) await _setAvatar(jpeg, version);
    } catch (_) {
      // Only a picture: keep the old one and try again at the next check.
    }
  }

  /// Re-checks the account with the server. Offline failures are ignored.
  Future<void> refresh() async {
    final token = _token;
    if (token == null) return;
    _checkedAt = DateTime.now();
    try {
      final user = await _api.me(token);
      // The user may have logged out while a sleeping server was starting.
      if (_token == token) await _saveSession(token, user);
      await _syncAvatar();
    } on ApiException catch (e) {
      // Token revoked or account removed: continue without an account.
      if (e.status == 401 && _token == token) await _clearSession();
    } on NetworkException {
      // Offline: keep using the cached account, and ask again when coming back.
      _checkedAt = DateTime(2000);
    }
  }

  /// What staff announced, and the prices for whoever is logged in, if anyone.
  Future<Map<String, dynamic>> fetchNews() => _api.news(_token);
  Future<Uint8List> bannerPicture(int id) => _api.bannerPicture(id);

  /// The version of the app on this phone, or empty if it isn't known.
  String get appVersion => _api.device['X-App-Version'] ?? '';

  static String get _deviceName => Platform.isIOS ? 'iOS device' : 'Android device';

  Future<ApiUser> signIn(String email, String password) async {
    final res = await _api.login(email.trim().toLowerCase(), password, _deviceName);
    await _saveSession(res.token, res.user);
    unawaited(_syncAvatar());
    return res.user;
  }

  /// Creates the account, or returns the sign-up that waits for a code.
  Future<({ApiUser? user, PendingSignUp? pending})> signUp(SignUpDetails details) async {
    final (:account, :pending) = await _api.register(details, _deviceName);
    if (account != null) await _saveSession(account.token, account.user);
    return (user: account?.user, pending: pending);
  }

  Future<PendingSignUp> resendCode(PendingSignUp signUp) async =>
      (await _api.register(signUp.details, _deviceName)).pending!;

  Future<ApiUser> verifySignUp(PendingSignUp signUp, String code) async {
    final res = await _api.verify(signUp.token, code, _deviceName);
    await _saveSession(res.token, res.user);
    return res.user;
  }

  Future<PendingReset> requestPasswordReset(String email) => _api.requestPasswordReset(email.trim().toLowerCase());

  /// Sets the new password and logs in.
  Future<ApiUser> resetPassword(PendingReset reset, String code, String password) async {
    final res = await _api.confirmPasswordReset(reset.token, code, password, _deviceName);
    await _saveSession(res.token, res.user);
    unawaited(_syncAvatar());
    return res.user;
  }

  Future<void> acceptTerms() => _withToken(_api.acceptTerms);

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

  Future<void> updateName(FullName name) => _withToken((t) => _api.updateName(t, name));
  Future<void> updatePhone(String? phone) => _withToken((t) => _api.updatePhone(t, phone));
  Future<void> changePassword(String current, String password) =>
      call((api, token) => api.changePassword(token, current, password));

  /// [jpeg] is a small square photo, or null to remove it.
  Future<void> updateAvatar(Uint8List? jpeg) async {
    await _withToken((t) => jpeg == null ? _api.removeAvatar(t) : _api.uploadAvatar(t, jpeg));
    if (_user != null) await _setAvatar(jpeg, _user!.avatarVersion);
  }

  Future<void> redeemVoucher(String code) => _withToken((t) => _api.redeemVoucher(t, code.trim()));
  Future<void> cancel() => _withToken(_api.cancelSubscription);
}
