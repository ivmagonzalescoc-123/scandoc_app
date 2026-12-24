import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models.dart';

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

class AuthResult {
  AuthResult(this.token, this.user);
  final String token;
  final ApiUser user;
}

/// Client for the ScanDoc Laravel API. Only used for accounts and membership;
/// everything else in the app works offline.
class Api {
  Api({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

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

  Future<AuthResult> register(String name, String email, String password, String deviceName) async => _auth(
        await _request('POST', '/auth/register',
            body: {'name': name, 'email': email, 'password': password, 'device_name': deviceName}),
      );

  Future<AuthResult> login(String email, String password, String deviceName) async => _auth(
        await _request('POST', '/auth/login', body: {'email': email, 'password': password, 'device_name': deviceName}),
      );

  Future<void> logout(String token) =>
      _request('POST', '/auth/logout', token: token, timeout: const Duration(seconds: 15));

  Future<ApiUser> me(String token) async => _user(await _request('GET', '/me', token: token));

  Future<ApiUser> updateName(String token, String name) async =>
      _user(await _request('PATCH', '/me', token: token, body: {'name': name}));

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

  Future<ApiUser> subscribe(String token, String period) async =>
      _user(await _request('POST', '/subscription', token: token, body: {'period': period}));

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

  Future<({ManagedUser user, List<SubscriptionEvent> events})> userDetails(String token, int id) async {
    final data = await _request('GET', '/admin/users/$id', token: token);
    return (
      user: _managed(data['user']),
      events: [for (final e in data['events'] as List) SubscriptionEvent.fromJson(e as Map<String, dynamic>)],
    );
  }

  ManagedUser _managed(dynamic data) => ManagedUser.fromJson(data as Map<String, dynamic>);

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
    required String name,
    required String email,
    required String password,
    required String role,
  }) async =>
      _managed(await _request('POST', '/admin/users', token: token, body: {
        'name': name.trim(),
        'email': email.trim().toLowerCase(),
        'password': password,
        'role': role,
      }));

  Future<Revenue> revenue(String token) async =>
      Revenue.fromJson(await _request('GET', '/admin/revenue', token: token) as Map<String, dynamic>);
}
