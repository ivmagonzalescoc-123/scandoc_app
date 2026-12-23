import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _user(int id, String name, {String role = 'user', String? period}) => {
      'id': id,
      'name': name,
      'email': '${name.toLowerCase()}@example.com',
      'role': role,
      'membership': {'plan': period == null ? 'free' : 'premium', 'period': period, 'expires_at': null},
      'disabled': false,
      'can_manage': true,
      'created_at': '2026-12-01T00:00:00Z',
    };

void main() {
  late List<http.Request> sent;

  Future<MembershipStore> pump(WidgetTester tester, String role, {int status = 200}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    sent = [];
    String? period;
    final api = Api(client: MockClient((req) async {
      sent.add(req);
      if (status != 200) return http.Response('{"message":"No."}', status);
      if (req.url.path.endsWith('/membership')) period = (jsonDecode(req.body) as Map)['plan'] as String;
      final Object body = switch (req.url.path.split('/api').last) {
        '/me' => _user(1, 'Boss', role: role),
        '/admin/overview' => {'users': 12, 'new_this_week': 3, 'premium': 4, 'disabled': 1},
        '/admin/users' => {
            'data': [_user(2, 'Ana')],
            'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
          },
        '/admin/users/2' => {'user': _user(2, 'Ana', period: period), 'events': <Object>[]},
        _ => _user(2, 'Ana', period: period),
      };
      return http.Response(jsonEncode(body), 200);
    }));
    final store = MembershipStore(
        api, await SharedPreferences.getInstance(), 't', ApiUser.fromJson(_user(1, 'Boss', role: role)), null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => DocumentsStore(Storage(Directory.systemTemp), [])),
        ChangeNotifierProvider.value(value: store),
      ],
      child: const MaterialApp(home: HomeScreen()),
    ));
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('regular users have no Admin tab', (tester) async {
    final store = await pump(tester, 'user');
    expect(find.text('Admin'), findsNothing);
    expect(store.isStaff, isFalse);
  });

  testWidgets('moderators get the tools but not revenue', (tester) async {
    final store = await pump(tester, 'moderator');
    expect(store.hasFullAccess, isTrue);
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Vouchers'), findsOneWidget);
    expect(find.text('Revenue'), findsNothing);
  });

  testWidgets('an admin finds a user and makes Premium permanent', (tester) async {
    await pump(tester, 'admin');
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Revenue'), findsOneWidget);
    await tester.tap(find.text('Users').last);
    await tester.pumpAndSettle();
    expect(find.text('Add account'), findsOneWidget);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upgrade to Premium'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Permanent'));
    await tester.pumpAndSettle();
    expect(find.text('Permanent Premium'), findsOneWidget);
    expect(sent.any((r) => r.method == 'PATCH' && r.body == '{"plan":"permanent"}'), isTrue);
  });

  testWidgets('a disabled account is logged out', (tester) async {
    final store = await pump(tester, 'moderator', status: 401);
    expect(store.user, isNull);
    expect(find.text('Admin'), findsNothing);
  });

  test('permanent Premium has no end date and survives the offline cache', () {
    final user = ApiUser.fromJson(_user(1, 'Ana', role: 'moderator', period: 'permanent'));
    final cached = ApiUser.fromJson(user.toJson());
    expect(cached.isPremium, isTrue);
    expect(cached.isStaff, isTrue);
  });
}
