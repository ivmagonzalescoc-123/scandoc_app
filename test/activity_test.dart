import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/admin/activity_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _device = 'e' * 64;

final _entry = {
  'id': 7, 'type': 'modified_app', 'unusual': true, 'user': {'id': 2, 'name': 'Eve Reyes'}, 'email': 'eve@example.com',
  'ip': '112.198.1.1', 'device': _device, 'device_name': 'Samsung SM-A546E, Android 14', 'app_version': '0.2.0',
  'created_at': '2026-12-24T03:00:00Z',
};

Map<String, dynamic> _page(List<Object> data) =>
    {'data': data, 'meta': {'current_page': 1, 'last_page': 1, 'total': data.length}};

void main() {
  late List<http.Request> sent;

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    sent = [];
    int? block;
    final boss = {
      'id': 1, 'name': 'Boss', 'email': 'boss@example.com', 'role': 'moderator',
      'membership': {'plan': 'free', 'period': null, 'expires_at': null},
    };
    Map<String, dynamic> blocked() => {
          'id': 5, 'type': 'device', 'value': _device, 'label': 'Samsung SM-A546E, Android 14', 'created_by': 'Boss',
          'expires_at': null, 'created_at': '2026-12-24T03:00:00Z',
        };
    final api = Api(client: MockClient((req) async {
      sent.add(req);
      final path = req.url.path.split('/api').last;
      if (path == '/admin/blocks' && req.method == 'POST') {
        block = 5;
        return http.Response(jsonEncode(blocked()), 201);
      }
      if (req.method == 'DELETE') {
        block = null;
        return http.Response('', 204);
      }
      final Object body = switch (path) {
        '/admin/activity/summary' => {
            'sign_ups': [for (var i = 1; i <= 14; i++) {'date': '2026-12-${i + 10}', 'count': i == 14 ? 3 : i % 3}],
            'logins_today': 4, 'active_devices': 9, 'unusual': 8, 'blocks': 0, 'latest_unusual': [_entry],
          },
        '/admin/activity' => _page([_entry]),
        '/admin/activity/7' => {
            'activity': _entry, 'accounts_on_address': 12, 'accounts_on_device': 1, 'address_block': null, 'device_block': block,
          },
        '/admin/blocks' => _page([if (block != null) blocked()]),
        _ => boss,
      };
      return http.Response(jsonEncode(body), 200);
    }));
    final store = MembershipStore(api, await SharedPreferences.getInstance(), 't', ApiUser.fromJson(boss), null);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: store, child: const MaterialApp(home: ActivityScreen())));
    await tester.pumpAndSettle();
  }

  testWidgets('the overview counts sign-ups per day', (tester) async {
    await pump(tester);
    expect(find.text('16'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Dec 11: 1, Dec 12: 2, .*Today: 3')), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(SignUpChart), matching: find.byType(GestureDetector)).at(1));
    await tester.pump();
    expect(find.text('Dec 12'), findsOneWidget);
  });

  testWidgets('staff find an entry, block its phone and unblock it', (tester) async {
    await pump(tester);
    await tester.tap(find.text('See all 8'));
    await tester.pumpAndSettle();
    expect(sent.last.url.queryParameters['filter'], 'unusual');
    await tester.enterText(find.byType(TextField), '112.198');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(sent.last.url.queryParameters['search'], '112.198');

    await tester.tap(find.text('Eve Reyes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('not the one you published'), findsOneWidget);
    await tester.tap(find.text('Block this address'));
    await tester.pumpAndSettle();
    expect(find.textContaining('12 accounts used this address'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(sent.any((r) => r.method == 'POST'), isFalse);

    await tester.tap(find.text('Block this phone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Until I unblock it'));
    await tester.pumpAndSettle();
    expect(sent.any((r) => r.method == 'POST' && r.body == '{"type":"device","value":"$_device","days":null}'), isTrue);
    await tester.tap(find.text('Unblock this phone'));
    await tester.pumpAndSettle();
    expect(sent.any((r) => r.method == 'DELETE' && r.url.path.endsWith('/admin/blocks/5')), isTrue);
    expect(find.text('Block this phone'), findsOneWidget);
  });
}
