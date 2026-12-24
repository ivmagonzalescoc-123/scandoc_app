import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

Map<String, dynamic> _voucher(int id, {required int used, required int max}) => {
      'id': id,
      'code': 'ABCDEFGH234$id',
      'period': 'monthly',
      'max_uses': max,
      'used_count': used,
      'expires_at': null,
      'disabled': false,
      'redeemable': used < max,
    };

void main() {
  late List<http.Request> sent;

  Future<MembershipStore> pump(WidgetTester tester, String role, {int status = 200}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    sent = [];
    String? period;
    final api = Api(client: MockClient((req) async {
      sent.add(req);
      if (status != 200) return http.Response('{"message":"No."}', status);
      if (req.url.path.endsWith('/membership')) period = (jsonDecode(req.body) as Map)['plan'] as String;
      if (req.method == 'POST' && req.url.path.endsWith('/vouchers')) {
        return http.Response(jsonEncode(_voucher(3, used: 0, max: 2)), 201);
      }
      final Object body = switch (req.url.path.split('/api').last) {
        '/me' => _user(1, 'Boss', role: role),
        '/admin/overview' => {'users': 12, 'new_this_week': 3, 'premium': 4, 'disabled': 1},
        '/admin/users' => {
            'data': [_user(2, 'Ana')],
            'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
          },
        '/admin/users/2' when req.method == 'GET' => {'user': _user(2, 'Ana', period: period), 'events': <Object>[]},
        '/admin/users/2/password' => {'password': 'Kq7mXw2pRt9b'},
        '/admin/vouchers' => {
            'data': [_voucher(1, used: 2, max: 5), _voucher(2, used: 1, max: 1)],
            'meta': {'current_page': 1, 'last_page': 1, 'total': 2},
          },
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

  testWidgets('a moderator changes a name and copies a new random password', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await pump(tester, 'moderator');
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Users').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'First name'), ' Ana ');
    await tester.enterText(find.widgetWithText(TextField, 'Last name'), 'Cruz');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sent.any((r) => r.method == 'PATCH' && r.body == '{"first_name":"Ana","last_name":"Cruz"}'), isTrue);

    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();
    expect(sent.any((r) => r.url.path.endsWith('/password')), isFalse);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(find.text('Kq7mXw2pRt9b'), findsOneWidget);
    await tester.tap(find.text('Copy password'));
    await tester.pumpAndSettle();
    expect(copied, 'Kq7mXw2pRt9b');
  });

  testWidgets('vouchers show their state, and new ones get the chosen limits', (tester) async {
    await pump(tester, 'moderator');
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Vouchers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vouchers'));
    await tester.pumpAndSettle();
    expect(find.text('ABCD-EFGH-2341'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Fully used'), findsOneWidget);

    await tester.tap(find.text('New voucher'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 year'));
    await tester.tap(find.byTooltip('One more'));
    await tester.tap(find.text('30 days'));
    await tester.pump();
    await tester.tap(find.text('Create voucher'));
    await tester.pump();
    expect(sent.any((r) => r.method == 'POST' && r.body == '{"period":"yearly","max_uses":2,"valid_days":30}'), isTrue);
    await tester.pumpAndSettle();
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
