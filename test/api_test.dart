import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scandoc/services/api.dart';

const _user = {
  'id': 1,
  'name': 'Ana',
  'email': 'ana@example.com',
  'membership': {'plan': 'free', 'period': null, 'expires_at': null},
};

void main() {
  test('login sends credentials and parses the token and user', () async {
    late http.Request sent;
    final api = Api(
      client: MockClient((req) async {
        sent = req;
        return http.Response(jsonEncode({'token': 'abc', 'user': _user}), 200);
      }),
    );
    final res = await api.login('ana@example.com', 'secret-pass', 'Android device');
    expect(res.token, 'abc');
    expect(res.user.email, 'ana@example.com');
    expect(sent.url.path, endsWith('/auth/login'));
    expect(sent.headers['Accept'], 'application/json');
    expect(jsonDecode(sent.body)['device_name'], 'Android device');
  });

  test('validation errors surface the first field message', () async {
    final api = Api(
      client: MockClient((_) async => http.Response(
            jsonEncode({
              'message': 'The given data was invalid.',
              'errors': {
                'email': ['The email or password is incorrect.'],
              },
            }),
            422,
          )),
    );
    await expectLater(
      api.login('a@b.c', 'x', 'd'),
      throwsA(isA<ApiException>()
          .having((e) => e.status, 'status', 422)
          .having((e) => e.message, 'message', 'The email or password is incorrect.')),
    );
  });

  test('unauthorized and rate limit map to clear errors', () async {
    final unauthorized = Api(client: MockClient((_) async => http.Response('{"message":"Unauthenticated."}', 401)));
    await expectLater(unauthorized.me('t'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));

    final limited = Api(client: MockClient((_) async => http.Response('', 429)));
    await expectLater(
      limited.login('a@b.c', 'x', 'd'),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('Too many attempts'))),
    );
  });

  test('no connection becomes a NetworkException', () async {
    final api = Api(client: MockClient((_) async => throw const SocketException('Network is unreachable')));
    await expectLater(api.me('t'), throwsA(isA<NetworkException>()));
  });
}
