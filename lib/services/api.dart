import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models.dart';
import '../terms.dart';

/// The server could not be reached (no internet, server down, or timeout).
class NetworkException implements Exception {
  @override
  String toString() =>
      'You’re offline or the server can’t be reached. Connect to the internet and try again.';
}

/// The server answered with an error status.
class ApiException implements Exception {
  ApiException(this.status, this.message, [this.fieldErrors = const {}]);

  final int status;
  final String message;
  final Map<String, List<String>> fieldErrors;

  @override
  String toString() => message;
}

typedef FullName = ({String first, String last});

typedef UserDetails = ({
  ManagedUser user,
  List<SubscriptionEvent> events,
  List<UserDevice> devices,
  List<Activity> activities,
});

class AuthResult {
  AuthResult(this.token, this.user);
  final String token;
  final ApiUser user;
}

/// Client for the ScanDoc Laravel API. Only used for accounts and membership;
/// everything else in the app works offline.
class Api {
  Api({http.Client? client, this.device = const {}}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Describes this phone. Sent when logging in and signing up, where the user
  /// agrees to it, and later only while [shareDevice] is on.
  final Map<String, String> device;
  bool shareDevice = false;

  /// How often Premium tools were used since logging in.
  int premiumUses = 0;

  /// A free server sleeps when unused and can take a minute to start.
  static const _timeout = Duration(seconds: 90);

  Future<dynamic> _request(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
    http.MultipartFile? file,
    Duration timeout = _timeout,
  }) async {
    final res = await _send(method, path, token: token, body: body, file: file, timeout: timeout);
    return res.statusCode == 204 ? null : jsonDecode(res.body);
  }

  /// Sends a request and turns every failure into an exception.
  Future<http.Response> _send(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
    http.MultipartFile? file,
    Duration timeout = _timeout,
  }) async {
    if (kReleaseMode && !apiUrl.startsWith('https://')) {
      throw ApiException(0, 'This build has no secure server address. Rebuild it with --dart-define=API_URL=https://…');
    }
    final url = Uri.parse('$apiUrl$path');
    final http.BaseRequest request = file != null
        ? (http.MultipartRequest(method, url)..files.add(file))
        : http.Request(method, url);
    request.headers.addAll({
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
      if ((token == null || shareDevice) && device.isNotEmpty) ...{...device, 'X-Premium-Uses': '$premiumUses'},
    });
    if (body != null) (request as http.Request).body = jsonEncode(body);

    http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(request).timeout(timeout));
    } on SocketException {
      throw NetworkException();
    } on TimeoutException {
      throw NetworkException();
    } on http.ClientException {
      throw NetworkException();
    }

    if (res.statusCode >= 400) {
      dynamic data;
      try {
        data = jsonDecode(res.body);
      } on FormatException {
        data = null;
      }
      final errors = <String, List<String>>{};
      if (data is Map && data['errors'] is Map) {
        (data['errors'] as Map).forEach((k, v) => errors['$k'] = List<String>.from(v as List));
      }
      final first = errors.values.isNotEmpty ? errors.values.first.first : null;
      final fallback = res.statusCode == 429
          ? 'Too many attempts. Please wait a minute and try again.'
          : 'Something went wrong. Please try again.';
      throw ApiException(res.statusCode, first ?? (data is Map ? data['message'] as String? : null) ?? fallback, errors);
    }
    return res;
  }

  AuthResult _auth(dynamic data) =>
      AuthResult(data['token'] as String, ApiUser.fromJson(data['user'] as Map<String, dynamic>));

  ApiUser _user(dynamic data) => ApiUser.fromJson(data as Map<String, dynamic>);

  /// Returns the account, or a sign-up that waits for the code from the email.
  /// The server skips the code while no Gmail account is connected to it.
  Future<({AuthResult? account, PendingSignUp? pending})> register(SignUpDetails details, String deviceName) async {
    final data = await _request('POST', '/auth/register', body: {
      'first_name': details.firstName,
      'last_name': details.lastName,
      'phone': details.phone,
      'email': details.email,
      'password': details.password,
      'terms_version': termsVersion,
      'device_name': deviceName,
    });
    return data['sign_up'] == null
        ? (account: _auth(data), pending: null)
        : (account: null, pending: PendingSignUp(data['sign_up'] as String, details));
  }

  Future<AuthResult> verify(String signUp, String code, String deviceName) async => _auth(
        await _request('POST', '/auth/register/verify',
            body: {'sign_up': signUp, 'code': code, 'device_name': deviceName}),
      );

  Future<AuthResult> login(String email, String password, String deviceName) async => _auth(
        await _request('POST', '/auth/login', body: {
          'email': email,
          'password': password,
          'device_name': deviceName,
          'terms_version': termsVersion,
        }),
      );

  Future<ApiUser> acceptTerms(String token) async =>
      _user(await _request('POST', '/me/terms', token: token, body: {'terms_version': termsVersion}));

  Future<void> logout(String token) =>
      _request('POST', '/auth/logout', token: token, timeout: const Duration(seconds: 15));

  Future<ApiUser> me(String token) async => _user(await _request('GET', '/me', token: token));

  Future<ApiUser> updateName(String token, FullName name) async =>
      _user(await _request('PATCH', '/me', token: token, body: {'first_name': name.first, 'last_name': name.last}));

  /// Also logs out every other device.
  Future<void> changePassword(String token, String current, String password) =>
      _request('PUT', '/me/password', token: token, body: {'current_password': current, 'password': password});

  /// The profile photo, as a JPEG.
  Future<Uint8List> avatar(String token) async => (await _send('GET', '/me/avatar', token: token)).bodyBytes;

  Future<ApiUser> uploadAvatar(String token, Uint8List jpeg) async => _user(
        await _request('POST', '/me/avatar',
            token: token, file: http.MultipartFile.fromBytes('photo', jpeg, filename: 'photo.jpg')),
      );

  Future<ApiUser> removeAvatar(String token) async => _user(await _request('DELETE', '/me/avatar', token: token));

  Future<ApiUser> cancelSubscription(String token) async =>
      _user(await _request('DELETE', '/subscription', token: token));

  Future<ApiUser> redeemVoucher(String token, String code) async =>
      _user(await _request('POST', '/voucher', token: token, body: {'code': code}));

  // Admins and moderators only; the server checks the role on every call.

  Future<Overview> overview(String token) async =>
      Overview.fromJson(await _request('GET', '/admin/overview', token: token) as Map<String, dynamic>);

  Future<PagedList<ManagedUser>> users(String token, {String search = '', String filter = 'all', int page = 1}) async {
    final query = Uri(queryParameters: {'search': search, 'filter': filter, 'page': '$page'}).query;
    return PagedList.fromJson(
      await _request('GET', '/admin/users?$query', token: token) as Map<String, dynamic>,
      ManagedUser.fromJson,
    );
  }

  Future<UserDetails> userDetails(String token, int id) async {
    final data = await _request('GET', '/admin/users/$id', token: token);
    return (
      devices: [for (final d in data['devices'] as List? ?? []) UserDevice.fromJson(d as Map<String, dynamic>)],
      activities: [for (final a in data['activities'] as List? ?? []) Activity.fromJson(a as Map<String, dynamic>)],
      user: _managed(data['user']),
      events: [for (final e in data['events'] as List) SubscriptionEvent.fromJson(e as Map<String, dynamic>)],
    );
  }

  ManagedUser _managed(dynamic data) => ManagedUser.fromJson(data as Map<String, dynamic>);

  Future<ManagedUser> setName(String token, int id, FullName name) async => _managed(
        await _request('PATCH', '/admin/users/$id',
            token: token, body: {'first_name': name.first, 'last_name': name.last}),
      );

  Future<ActivitySummary> activitySummary(String token) async => ActivitySummary.fromJson(
        await _request('GET', '/admin/activity/summary?utc_offset=${DateTime.now().timeZoneOffset.inMinutes}',
            token: token) as Map<String, dynamic>,
      );

  Future<PagedList<Activity>> activity(String token, {String search = '', String filter = 'all', int page = 1}) async {
    final query = Uri(queryParameters: {'search': search, 'filter': filter, 'page': '$page'}).query;
    return PagedList.fromJson(
      await _request('GET', '/admin/activity?$query', token: token) as Map<String, dynamic>,
      Activity.fromJson,
    );
  }

  Future<ActivityDetails> activityDetails(String token, int id) async =>
      ActivityDetails.fromJson(await _request('GET', '/admin/activity/$id', token: token) as Map<String, dynamic>);

  Future<PagedList<Block>> blocks(String token, {int page = 1}) async => PagedList.fromJson(
        await _request('GET', '/admin/blocks?page=$page', token: token) as Map<String, dynamic>,
        Block.fromJson,
      );

  /// [days] is null to block until someone removes it.
  Future<Block> block(String token, {required bool device, required String value, int? days}) async => Block.fromJson(
        await _request('POST', '/admin/blocks',
            token: token, body: {'type': device ? 'device' : 'ip', 'value': value, 'days': days}) as Map<String, dynamic>,
      );

  Future<void> unblock(String token, int id) => _request('DELETE', '/admin/blocks/$id', token: token);

  /// Gives the user a random password and returns it. The server never shows it
  /// again. Also logs the user out everywhere.
  Future<String> resetPassword(String token, int id) async =>
      (await _request('POST', '/admin/users/$id/password', token: token))['password'] as String;

  Future<ManagedUser> setDisabled(String token, int id, bool disabled) async =>
      _managed(await _request('PATCH', '/admin/users/$id/status', token: token, body: {'disabled': disabled}));

  /// [plan] is 'free' or a period: 'weekly', 'monthly', 'yearly', 'permanent'.
  Future<ManagedUser> setPlan(String token, int id, String plan) async =>
      _managed(await _request('PATCH', '/admin/users/$id/membership', token: token, body: {'plan': plan}));

  Future<PagedList<SubscriptionEvent>> subscriptions(String token, {int page = 1}) async => PagedList.fromJson(
        await _request('GET', '/admin/subscriptions?page=$page', token: token) as Map<String, dynamic>,
        SubscriptionEvent.fromJson,
      );

  Future<PagedList<Voucher>> vouchers(String token, {int page = 1}) async => PagedList.fromJson(
        await _request('GET', '/admin/vouchers?page=$page', token: token) as Map<String, dynamic>,
        Voucher.fromJson,
      );

  Future<Voucher> createVoucher(String token, {required String period, required int maxUses, int? validDays}) async =>
      Voucher.fromJson(await _request('POST', '/admin/vouchers', token: token, body: {
        'period': period,
        'max_uses': maxUses,
        'valid_days': validDays,
      }) as Map<String, dynamic>);

  Future<Voucher> setVoucherDisabled(String token, int id, bool disabled) async => Voucher.fromJson(
        await _request('PATCH', '/admin/vouchers/$id', token: token, body: {'disabled': disabled})
            as Map<String, dynamic>,
      );

  // Admins only.

  Future<ManagedUser> setRole(String token, int id, String role) async =>
      _managed(await _request('PATCH', '/admin/users/$id/role', token: token, body: {'role': role}));

  Future<ManagedUser> createUser(
    String token, {
    required FullName name,
    required String email,
    required String password,
    required String role,
  }) async =>
      _managed(await _request('POST', '/admin/users', token: token, body: {
        'first_name': name.first,
        'last_name': name.last,
        'email': email.trim().toLowerCase(),
        'password': password,
        'role': role,
      }));

  Future<Revenue> revenue(String token) async =>
      Revenue.fromJson(await _request('GET', '/admin/revenue', token: token) as Map<String, dynamic>);
}
