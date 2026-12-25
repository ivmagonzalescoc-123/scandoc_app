import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/upgrade_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/widgets/voucher.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _user(String plan) => '{"id":1,"name":"Ana","email":"ana@example.com","role":"user",'
    '"membership":{"plan":"$plan","period":${plan == 'free' ? null : '"yearly"'},"expires_at":'
    '${plan == 'free' ? null : '"2999-01-01T00:00:00Z"'}}}';

void main() {
  test('codes are shown in groups of four', () {
    expect(groupCode('ABCDEFGH2345'), 'ABCD-EFGH-2345');
    expect(groupCode('ABCDE'), 'ABCD-E');
  });

  testWidgets('Premium is bought from the developer and unlocked with the code', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final codes = <String>[];
    final api = Api(client: MockClient((req) async {
      codes.add(req.body);
      return req.body.contains('GOOD')
          ? http.Response(_user('premium'), 200)
          : http.Response('{"message":"x","errors":{"code":["This voucher code isn’t valid."]}}', 422,
              headers: {'content-type': 'application/json; charset=utf-8'});
    }));
    final free = ApiUser.fromJson({
      'id': 1, 'name': 'Ana', 'email': 'ana@example.com', 'role': 'user',
      'membership': {'plan': 'free', 'period': null, 'expires_at': null},
    });
    final prefs = await SharedPreferences.getInstance();
    final store = MembershipStore(api, prefs, 't', free, null);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider(create: (_) => NewsStore(store, prefs)),
        ],
        child: const MaterialApp(home: UpgradeScreen()),
      ),
    );
    // Before the server was reached: the prices for someone new.
    await tester.scrollUntilVisible(find.text('₱1,238 / year'), 200);
    expect(find.text('₱129 / month'), findsOneWidget);
    expect(find.text('₱1,548'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Get Premium with a voucher'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get Premium with a voucher'));
    await tester.pumpAndSettle();

    expect(find.text('Ivan Louiz Gonzales'), findsOneWidget);
    expect(find.text('Contact on Facebook'), findsOneWidget);
    expect(find.text('dev'), findsOneWidget);
    expect(find.textContaining('a yearly Premium voucher'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'bad');
    await tester.pump();
    await tester.tap(find.text('Redeem'));
    await tester.pumpAndSettle();
    expect(find.text('This voucher code isn’t valid.'), findsOneWidget);
    expect(store.isPremium, isFalse);

    await tester.enterText(find.byType(TextField), 'good-code');
    await tester.pump();
    await tester.tap(find.text('Redeem'));
    await tester.pumpAndSettle();
    expect(codes.last, '{"code":"GOOD-CODE"}');
    expect(find.text('Voucher added'), findsOneWidget);
    expect(store.isPremium, isTrue);
  });
}
