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
import 'package:scandoc/screens/admin/vouchers_screen.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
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

Map<String, dynamic> _voucher(int id, {required int used, required int max, List<String>? givenTo}) => {
      'id': id,
      'code': 'ABCDEFGH${'$id'.padLeft(4, '2')}',
      'given_to': givenTo,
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
      if (req.method == 'POST' && req.body.contains('user_ids')) {
        return http.Response(jsonEncode(_voucher(4, used: 1, max: 1, givenTo: ['Ana'])), 201);
      }
      if (req.method == 'PATCH' && req.url.path.endsWith('/vouchers/1')) {
        return http.Response(jsonEncode({..._voucher(1, used: 2, max: 5), 'disabled': true, 'redeemable': false}), 200);
      }
      if (req.url.path.endsWith('/admin/vouchers') && req.url.queryParameters['period'] == 'weekly') {
        // Three pages of 30.
        final page = int.parse(req.url.queryParameters['page']!);
        return http.Response(
          jsonEncode({
            'data': [for (var i = 0; i < 30; i++) _voucher(100 * page + i, used: 0, max: 1)],
            'meta': {'current_page': page, 'last_page': 3, 'total': 90},
          }),
          200,
        );
      }
      if (req.method == 'POST' && req.url.path.endsWith('/vouchers')) {
        return http.Response(jsonEncode(_voucher(3, used: 0, max: 2)), 201);
      }
      final Object body = switch (req.url.path.split('/api').last) {
        '/me' => _user(1, 'Boss', role: role),
        '/admin/overview' => {'users': 12, 'new_this_week': 3, 'premium': 4, 'disabled': 1},
        '/admin/users' when req.url.queryParameters['filter'] == 'free' => {
            'data': [
              for (var i = 0; i < 30; i++) _user(1000 * int.parse(req.url.queryParameters['page']!) + i, 'Free $i of ${req.url.queryParameters['page']}'),
            ],
            'meta': {'current_page': int.parse(req.url.queryParameters['page']!), 'last_page': 3, 'total': 90},
          },
        '/admin/users' when req.url.queryParameters['group'] == 'staff' => {
            'data': [
              {..._user(9, 'Owner', role: 'admin'), 'main_admin': true, 'can_manage': false},
            ],
            'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
          },
        '/admin/users/9' => {
            'user': {..._user(9, 'Owner', role: 'admin'), 'main_admin': true, 'can_manage': false},
            'events': <Object>[],
          },
        '/admin/users' => {
            'data': [
              {..._user(2, 'Ana'), 'last_seen_at': '2026-12-20T00:00:00Z'},
            ],
            'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
          },
        '/admin/users/2' when req.method == 'GET' => {'user': _user(2, 'Ana', period: period), 'events': <Object>[]},
        '/admin/users/2/password' => {'password': 'Kq7mXw2pRt9b'},
        '/admin/vouchers' => {
            'data': [_voucher(1, used: 2, max: 5), _voucher(2, used: 1, max: 1)],
            'meta': {'current_page': 1, 'last_page': 1, 'total': 2},
          },
        '/admin/vouchers/export' => [_voucher(1, used: 2, max: 5), _voucher(5, used: 0, max: 1)],
        _ => _user(2, 'Ana', period: period),
      };
      return http.Response(jsonEncode(body), 200);
    }));
    final prefs = await SharedPreferences.getInstance();
    final store = MembershipStore(
        api, prefs, 't', ApiUser.fromJson(_user(1, 'Boss', role: role)), null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => DocumentsStore(Storage(Directory.systemTemp), [])),
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider(create: (_) => NewsStore(store, prefs)),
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
    // First what this person would pay.
    expect(find.textContaining('Yearly ₱1,238 (First-time subscribers, 20% off)'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upgrade to Premium'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Permanent'));
    await tester.pumpAndSettle();
    expect(find.text('Permanent Premium'), findsOneWidget);
    expect(sent.any((r) => r.method == 'PATCH' && r.body == '{"plan":"permanent"}'), isTrue);
  });

  testWidgets('members and staff have their own tabs, and nobody can change the main admin', (tester) async {
    await pump(tester, 'admin');
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Users').last);
    await tester.pumpAndSettle();
    expect(sent.last.url.query, 'group=members&search&filter=all&sort=registered&page=1');
    expect(find.textContaining('Registered Dec 1, 2026'), findsOneWidget);
    expect(find.text('Owner'), findsNothing);

    await tester.tap(find.text('Date registered'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last seen, latest first'));
    await tester.pumpAndSettle();
    expect(sent.last.url.query, contains('sort=last_seen'));
    expect(find.textContaining('Last seen Dec 20'), findsOneWidget);

    await tester.tap(find.text('Staff'));
    await tester.pumpAndSettle();
    expect(sent.last.url.query, contains('group=staff'));
    expect(find.text('Main admin'), findsOneWidget);
    await tester.tap(find.text('Owner'));
    await tester.pumpAndSettle();
    expect(find.text('Reset password'), findsNothing);
    await tester.scrollUntilVisible(find.textContaining('This is the main admin'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Disable account'), findsNothing);
    expect(find.text('Change role'), findsNothing);
  });

  testWidgets('a long list keeps its place after opening an account', (tester) async {
    await pump(tester, 'admin');
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Users').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Free'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Free 20 of 2'), 500, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Free 20 of 2'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Free 20 of 2'), findsOneWidget);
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

  Future<void> openVouchers(WidgetTester tester) async {
    await pump(tester, 'moderator');
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Vouchers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vouchers'));
    await tester.pumpAndSettle();
  }

  testWidgets('vouchers show their state, and new ones get the chosen limits', (tester) async {
    await openVouchers(tester);
    expect(find.text('ABCD-EFGH-2221'), findsOneWidget);
    expect(find.textContaining('Active · Used 2 of 5', findRichText: true), findsOneWidget);
    // Once as a category, once on the voucher.
    expect(find.text('Fully used', findRichText: true), findsNWidgets(2));

    await tester.tap(find.text('New voucher'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 year').last);
    await tester.tap(find.byTooltip('One more'));
    await tester.tap(find.text('30 days'));
    await tester.pump();
    await tester.ensureVisible(find.text('Create voucher'));
    await tester.tap(find.text('Create voucher'));
    await tester.pump();
    expect(sent.any((r) => r.method == 'POST' && r.body == '{"period":"yearly","max_uses":2,"valid_days":30}'), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Voucher ready'), findsOneWidget);
  });

  testWidgets('vouchers are filtered, and a long list keeps loading', (tester) async {
    await openVouchers(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Active'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Weekly'));
    await tester.pumpAndSettle();
    expect(sent.last.url.query, 'status=active&period=weekly&page=1');
    expect(find.text('90 vouchers'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('ABCD-EFGH-2329'), 600, scrollable: find.byType(Scrollable).last);
    expect(sent.where((r) => r.url.query.contains('period=weekly')).map((r) => r.url.queryParameters['page']), ['1', '2', '3']);
  });

  testWidgets('a voucher is turned off without reloading the list', (tester) async {
    await openVouchers(tester);
    final before = sent.length;
    await tester.tap(find.text('ABCD-EFGH-2221'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Turned off', findRichText: true), findsOneWidget);
    expect(sent.skip(before).map((r) => '${r.method} ${r.body}'), ['PATCH {"disabled":true}']);
  });

  testWidgets('all codes of a category are copied together', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await openVouchers(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Partly used'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export codes'));
    await tester.pumpAndSettle();
    expect(sent.last.url.toString(), endsWith('/admin/vouchers/export?status=partly_used'));
    expect(find.text('Export 2 codes'), findsOneWidget);
    await tester.tap(find.text('Copy the codes'));
    await tester.pumpAndSettle();
    expect(copied, 'ABCD-EFGH-2221\nABCD-EFGH-2225');
  });

  testWidgets('Premium is given to chosen people without a code', (tester) async {
    await openVouchers(tester);
    await tester.tap(find.text('New voucher'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chosen people'));
    await tester.pumpAndSettle();
    expect(find.text('Create voucher'), findsNothing);
    await tester.tap(find.text('Choose people'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose 1 person'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Give Premium to 1 person'));
    await tester.pumpAndSettle();
    expect(sent.any((r) => r.method == 'POST' && r.body == '{"period":"monthly","user_ids":[2]}'), isTrue);
    expect(find.text('Premium given to Ana'), findsOneWidget);
  });

  test('exported vouchers are a table', () {
    final voucher = Voucher.fromJson({..._voucher(1, used: 2, max: 5), 'expires_at': '2027-01-15T12:00:00Z'});
    expect(voucherTable([voucher]), 'Code,Premium,Status,Used,People,Use by\r\nABCD-EFGH-2221,1 month,Active,2,5,2027-01-15');
  });

  testWidgets('coming back from the scanner does not ask the server again', (tester) async {
    await pump(tester, 'user');
    int checks() => sent.where((r) => r.url.path.endsWith('/me')).length;
    expect(checks(), 1);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(checks(), 1);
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
