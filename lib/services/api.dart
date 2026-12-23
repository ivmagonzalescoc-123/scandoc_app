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
  static const _timeout = Duration(seconds: 15);

  Future<dynamic> _request(String method, String path, {String? token, Map<String, dynamic>? body}) async {
    if (kReleaseMode && !apiUrl.startsWith('https://')) {
      throw ApiException(0, 'This build has no secure server address. Rebuild it with --dart-define=API_URL=https://…');
    }
    final request = http.Request(method, Uri.parse('$apiUrl$path'))
      ..headers.addAll({
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      });
    if (body != null) request.body = jsonEncode(body);

    http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(request).timeout(_timeout));
    } on SocketException {
      throw NetworkException();
    } on TimeoutException {
      throw NetworkException();
    } on http.ClientException {
      throw NetworkException();
    }

    if (res.statusCode == 204) return null;
    dynamic data;
    try {
      data = jsonDecode(res.body);
    } on FormatException {
      data = null;
    }
    if (res.statusCode >= 400) {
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
    return data;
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

  Future<void> logout(String token) => _request('POST', '/auth/logout', token: token);

  Future<ApiUser> me(String token) async => _user(await _request('GET', '/me', token: token));

  Future<ApiUser> updateName(String token, String name) async =>
      _user(await _request('PATCH', '/me', token: token, body: {'name': name}));

  Future<ApiUser> subscribe(String token, String period) async =>
      _user(await _request('POST', '/subscription', token: token, body: {'period': period}));

  Future<ApiUser> cancelSubscription(String token) async =>
      _user(await _request('DELETE', '/subscription', token: token));
}
