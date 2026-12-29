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

/// The parts of the news staff can delete, by their address on the server.
enum NewsKind {
  discounts('discounts'),
  memos('memos'),
  banners('banners'),
  releases('releases'),
  freePremium('free-premium');

  const NewsKind(this.path);

  final String path;
}

typedef UserDetails = ({
  ManagedUser user,
  Map<String, PlanPrice> prices,
  List<SubscriptionEvent> events,
  List<UserDevice> devices,
  List<Activity> activities,

  /// What staff called the free Premium this person has now, if any.
  String? freePremium,
});

class AuthResult {
  AuthResult(this.token, this.user);
  final String token;
  final ApiUser user;
}

/// Who gets free Premium, as the API wants it. [from] and [until] are for
/// sign-up dates, [days] for active accounts.
Map<String, Object> freePremiumGroup(Audience audience, {DateTime? from, DateTime? until, int? days}) => {
      'audience': audience.key,
      if (audience == Audience.registered) ...{
        'registered_from': ?from?.toUtc().toIso8601String(),
        'registered_until': ?until?.toUtc().toIso8601String(),
      },
      if (audience == Audience.active) 'active_days': ?days,
    };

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
    Map<String, String> fields = const {},
    bool describePhone = true,
    Duration timeout = _timeout,
  }) async {
    if (kReleaseMode && !apiUrl.startsWith('https://')) {
      throw ApiException(0, 'This build has no secure server address. Rebuild it with --dart-define=API_URL=https://…');
    }
    final url = Uri.parse('$apiUrl$path');
    final http.BaseRequest request = file != null
        ? (http.MultipartRequest(method, url)
          ..files.add(file)
          ..fields.addAll(fields))
        : http.Request(method, url);
    request.headers.addAll({
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
      if (describePhone && (token == null || shareDevice) && device.isNotEmpty) ...{...device, 'X-Premium-Uses': '$premiumUses'},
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

  /// Emails a code to choose a new password. The server doesn't tell whether
  /// the email has an account.
  Future<PendingReset> requestPasswordReset(String email) async {
    final data = await _request('POST', '/auth/password/forgot', body: {'email': email});
    return PendingReset(data['reset'] as String, data['email'] as String);
  }

  /// Also logs out every other device.
  Future<AuthResult> confirmPasswordReset(String reset, String code, String password, String deviceName) async =>
      _auth(
        await _request('POST', '/auth/password/reset', body: {
          'reset': reset,
          'code': code,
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

  /// [phone] is like +639171234567, or null to remove the number.
  Future<ApiUser> updatePhone(String token, String? phone) async =>
      _user(await _request('PUT', '/me/phone', token: token, body: {'phone': phone}));

  /// The user's own logins and wrong passwords, newest first.
  Future<PagedList<Activity>> logins(String token, {int page = 1}) async => PagedList.fromJson(
        await _request('GET', '/me/logins?page=$page', token: token) as Map<String, dynamic>,
        Activity.fromJson,
      );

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

  /// Asked for without an account too, and then it doesn't describe this phone.
  Future<Map<String, dynamic>> news(String? token) async =>
      jsonDecode((await _send('GET', '/news', token: token, describePhone: token != null)).body) as Map<String, dynamic>;

  Future<Uint8List> bannerPicture(int id) async =>
      (await _send('GET', '/banners/$id', describePhone: false)).bodyBytes;

  Future<ApiUser> cancelSubscription(String token) async =>
      _user(await _request('DELETE', '/subscription', token: token));

  Future<ApiUser> redeemVoucher(String token, String code) async =>
      _user(await _request('POST', '/voucher', token: token, body: {'code': code}));

  // Admins and moderators only; the server checks the role on every call.

  Future<Overview> overview(String token) async =>
      Overview.fromJson(await _request('GET', '/admin/overview', token: token) as Map<String, dynamic>);

  /// Either the staff or the members, newest first or by when they were
  /// last seen.
  Future<PagedList<ManagedUser>> users(
    String token, {
    required bool staff,
    String search = '',
    String filter = 'all',
    bool byLastSeen = false,
    int page = 1,
  }) async {
    final query = Uri(queryParameters: {
      'group': staff ? 'staff' : 'members',
      'search': search,
      'filter': filter,
      'sort': byLastSeen ? 'last_seen' : 'registered',
      'page': '$page',
    }).query;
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
      prices: PlanPrice.all(data['prices']),
      events: [for (final e in data['events'] as List) SubscriptionEvent.fromJson(e as Map<String, dynamic>)],
      freePremium: data['free_premium'] as String?,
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

  /// [status] and [period] are 'all' or one of the choices in the voucher list.
  Future<PagedList<Voucher>> vouchers(
    String token, {
    String status = 'all',
    String period = 'all',
    int page = 1,
  }) async =>
      PagedList.fromJson(
        await _request('GET', '/admin/vouchers?${_voucherQuery(status, period)}&page=$page', token: token)
            as Map<String, dynamic>,
        Voucher.fromJson,
      );

  /// Every code to share that matches, up to [maxExport], newest first.
  Future<List<Voucher>> exportVouchers(String token, {required String status, required String period}) async => [
        for (final v in await _request('GET', '/admin/vouchers/export?${_voucherQuery(status, period)}', token: token)
            as List)
          Voucher.fromJson(v as Map<String, dynamic>),
      ];

  static const maxExport = 5000;

  String _voucherQuery(String status, String period) =>
      Uri(queryParameters: {'status': status, if (period != 'all') 'period': period}).query;

  /// Gives everyone in [userIds] Premium right away, without a code.
  Future<Voucher> giveVoucher(String token, {required String period, required List<int> userIds}) async =>
      Voucher.fromJson(await _request('POST', '/admin/vouchers', token: token, body: {
        'period': period,
        'user_ids': userIds,
      }) as Map<String, dynamic>);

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

  Future<PagedList<Discount>> discounts(String token, {int page = 1}) => _news(token, NewsKind.discounts, page, Discount.fromJson);
  Future<PagedList<Memo>> memos(String token, {int page = 1}) => _news(token, NewsKind.memos, page, Memo.fromJson);
  Future<PagedList<PromoBanner>> banners(String token, {int page = 1}) =>
      _news(token, NewsKind.banners, page, PromoBanner.fromJson);
  Future<PagedList<AppRelease>> releases(String token, {int page = 1}) =>
      _news(token, NewsKind.releases, page, AppRelease.fromJson);

  Future<PagedList<T>> _news<T>(String token, NewsKind kind, int page, T Function(Map<String, dynamic>) item) async =>
      PagedList.fromJson(
        await _request('GET', '/admin/${kind.path}?page=$page', token: token) as Map<String, dynamic>,
        item,
      );

  /// [period] is null for every plan. Without [endsAt] it goes on until it is
  /// turned off.
  Future<void> createDiscount(
    String token, {
    required String name,
    required int percent,
    required String? period,
    required bool firstTimeOnly,
    DateTime? startsAt,
    DateTime? endsAt,
  }) =>
      _request('POST', '/admin/discounts', token: token, body: {
        'name': name,
        'percent': percent,
        'period': period,
        'first_time_only': firstTimeOnly,
        'starts_at': startsAt?.toUtc().toIso8601String(),
        'ends_at': endsAt?.toUtc().toIso8601String(),
      });

  Future<Discount> setDiscountDisabled(String token, int id, bool disabled) async => Discount.fromJson(
        await _request('PATCH', '/admin/discounts/$id', token: token, body: {'disabled': disabled})
            as Map<String, dynamic>,
      );

  Future<void> createMemo(String token, String title, String body) =>
      _request('POST', '/admin/memos', token: token, body: {'title': title, 'body': body});

  Future<void> createBanner(String token, Uint8List jpeg, {String link = '', int? days}) => _send(
        'POST',
        '/admin/banners',
        token: token,
        file: http.MultipartFile.fromBytes('picture', jpeg, filename: 'banner.jpg'),
        fields: {if (link.isNotEmpty) 'link': link, if (days != null) 'days': '$days'},
      );

  Future<void> createRelease(String token, {required String version, required String link, String notes = ''}) =>
      _request('POST', '/admin/releases',
          token: token, body: {'version': version, 'link': link, 'notes': notes.isEmpty ? null : notes});

  Future<void> deleteNews(String token, NewsKind kind, int id) =>
      _request('DELETE', '/admin/${kind.path}/$id', token: token);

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

  Future<PagedList<FreePremium>> freePremiums(String token, {int page = 1}) =>
      _news(token, NewsKind.freePremium, page, FreePremium.fromJson);

  /// How many accounts [group] has, which comes from [freePremiumGroup].
  Future<int> countFreePremium(String token, Map<String, Object> group) async {
    final query = Uri(queryParameters: {for (final MapEntry(:key, :value) in group.entries) key: '$value'}).query;
    final answer = await _request('GET', '/admin/free-premium/count?$query', token: token);
    return (answer as Map<String, dynamic>)['people'] as int;
  }

  /// Turns Premium on for a group. Without [endsAt] it goes on until it is
  /// turned off.
  Future<void> createFreePremium(
    String token, {
    required String name,
    required Map<String, Object> group,
    DateTime? startsAt,
    DateTime? endsAt,
  }) =>
      _request('POST', '/admin/free-premium', token: token, body: {
        'name': name,
        ...group,
        'starts_at': ?startsAt?.toUtc().toIso8601String(),
        'ends_at': ?endsAt?.toUtc().toIso8601String(),
      });

  Future<FreePremium> setFreePremiumDisabled(String token, int id, bool disabled) async => FreePremium.fromJson(
        await _request('PATCH', '/admin/free-premium/$id', token: token, body: {'disabled': disabled})
            as Map<String, dynamic>,
      );

  /// The ads that are on.
  Future<Set<AdKind>> ads(String token) async =>
      AdKind.on(await _request('GET', '/admin/ads', token: token) as Map<String, dynamic>);

  Future<Set<AdKind>> setAd(String token, AdKind ad, {required bool on}) async => AdKind.on(
        await _request('PATCH', '/admin/ads/${ad.key}', token: token, body: {'enabled': on}) as Map<String, dynamic>,
      );

  Future<Revenue> revenue(String token) async =>
      Revenue.fromJson(await _request('GET', '/admin/revenue', token: token) as Map<String, dynamic>);
}
