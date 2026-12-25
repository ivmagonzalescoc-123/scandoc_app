import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/auth_screen.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/screens/settings_tab.dart';
import 'package:scandoc/screens/terms_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/terms.dart';
import 'package:scandoc/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _user({bool agreed = true, String plan = 'free'}) => {
      'id': 1, 'name': 'Ana Cruz', 'first_name': 'Ana', 'last_name': 'Cruz', 'phone': '+639171234567',
      'email': 'ana@example.com', 'role': 'user', 'terms_accepted': agreed,
      'membership': {'plan': plan, 'period': plan == 'free' ? null : 'permanent', 'expires_at': null},
    };

http.Response _json(Object body, int status) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  late List<http.Request> sent;
  late bool needsCode;

  Future<MembershipStore> pump(WidgetTester tester, {ApiUser? user, bool agreed = true, Widget? home}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    sent = [];
    var accepted = agreed;
    final api = Api(
      device: const {'X-Device-Id': 'phone'},
      client: MockClient((req) async {
        sent.add(req);
        final body = req.body.isEmpty ? const {} : jsonDecode(req.body) as Map;
        switch (req.url.path.split('/api').last) {
          case '/auth/register' when body['phone'] == '12':
            return _json({'message': 'x', 'errors': {'phone': ['Enter a mobile number like 0917 123 4567.']}}, 422);
          case '/auth/register' when needsCode:
            return _json({'sign_up': 'token-${sent.length}', 'email': body['email']}, 202);
          case '/auth/register/verify' when body['code'] != '123456':
            return _json({'message': 'x', 'errors': {'code': ['That code isn’t right.']}}, 422);
          case '/auth/register' || '/auth/register/verify':
            return _json({'token': 't', 'user': _user()}, 201);
          case '/auth/login':
            return _json({'token': 't', 'user': _user()}, 200);
          case '/auth/password/forgot':
            return _json({'reset': 'reset-${sent.length}', 'email': body['email']}, 202);
          case '/auth/password/reset' when body['code'] != '123456':
            return _json({'message': 'x', 'errors': {'code': ['That code isn’t right.']}}, 422);
          case '/auth/password/reset' when body['password'] == 'password1':
            return _json({'message': 'x', 'errors': {'password': ['This password appeared in a data leak.']}}, 422);
          case '/auth/password/reset':
            return _json({'token': 't', 'user': _user()}, 200);
          case '/me/terms':
            accepted = true;
        }
        return _json(_user(agreed: accepted, plan: user?.plan ?? 'free'), 200);
      }),
    );
    final prefs = await SharedPreferences.getInstance();
    final store = MembershipStore(api, prefs, user == null ? null : 't', user, null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => DocumentsStore(Storage(Directory.systemTemp), [])),
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider(create: (_) => NewsStore(store, prefs)),
      ],
      child: MaterialApp(home: home ?? const HomeScreen()),
    ));
    await tester.pumpAndSettle();
    return store;
  }

  setUp(() => needsCode = true);

  Future<void> fillIn(WidgetTester tester, {String phone = '0917 123 4567'}) async {
    Navigator.of(tester.element(find.byType(HomeScreen))).push(MaterialPageRoute<void>(builder: (_) => const AuthScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();
    for (final (label, text) in [
      ('First name', 'Ana'), ('Last name', 'Cruz'), ('Mobile number', phone), ('Email', 'Ana@example.com '), ('Password', 'secret-pass'),
    ]) {
      await tester.enterText(find.widgetWithText(TextField, label), text);
    }
    await tester.pump();
  }

  Finder create() => find.widgetWithText(FilledButton, 'Create account');

  testWidgets('signing up needs the agreement, then the code from the email', (tester) async {
    final store = await pump(tester);
    await fillIn(tester);
    expect(tester.widget<FilledButton>(create()).onPressed, isNull);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(create());
    await tester.pumpAndSettle();
    expect(jsonDecode(sent.last.body), {
      'first_name': 'Ana', 'last_name': 'Cruz', 'phone': '0917 123 4567', 'email': 'ana@example.com',
      'password': 'secret-pass', 'terms_version': termsVersion, 'device_name': 'Android device',
    });
    expect(find.text('Check your email'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, '111111');
    await tester.pumpAndSettle();
    expect(find.text('That code isn’t right.'), findsOneWidget);
    expect(store.user, isNull);

    // A new code belongs to a new sign-up.
    expect(find.textContaining('Send a new code in'), findsOneWidget);
    for (var i = 0; i < 61; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(find.text('Send a new code'));
    await tester.pumpAndSettle();
    final token = 'token-${sent.length}';
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.pumpAndSettle();
    expect((jsonDecode(sent.lastWhere((r) => r.url.path.endsWith('verify')).body) as Map)['sign_up'], token);

    expect(find.text('Welcome, Ana'), findsOneWidget);
    expect(store.user?.phone, '+639171234567');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsNothing);
    expect(find.text('Welcome, Ana'), findsNothing);
  });

  testWidgets('without codes on the server the welcome comes at once, also without animations', (tester) async {
    needsCode = false;
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester);
    await fillIn(tester);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(create());
    await tester.pumpAndSettle();
    expect(find.text('Welcome, Ana'), findsOneWidget);
  });

  testWidgets('a mistake is shown at its box', (tester) async {
    await pump(tester);
    await fillIn(tester, phone: '12');
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(create());
    await tester.pumpAndSettle();
    final box = tester.widget<TextField>(find.widgetWithText(TextField, 'Mobile number'));
    expect(box.decoration!.errorText, 'Enter a mobile number like 0917 123 4567.');
    expect(find.byIcon(Icons.error_outline), findsNothing);
  });

  testWidgets('a forgotten password is replaced with the code from the email', (tester) async {
    final store = await pump(tester);
    Navigator.of(tester.element(find.byType(HomeScreen))).push(MaterialPageRoute<void>(builder: (_) => const AuthScreen()));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'Ana@example.com ');
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    // The email is already filled in.
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(jsonDecode(sent.last.body), {'email': 'ana@example.com'});
    final token = 'reset-${sent.length}';

    final save = find.widgetWithText(FilledButton, 'Save and log in');
    Future<void> submit(String code, String password) async {
      await tester.enterText(find.byType(TextField).first, code);
      await tester.enterText(find.widgetWithText(TextField, 'New password'), password);
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
    }

    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await submit('123456', 'short');
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    expect(sent.last.url.path, endsWith('/auth/password/forgot'));
    await submit('111111', 'brand-new-pass');
    expect(find.text('That code isn’t right.'), findsOneWidget);
    // The code is kept when only the password is refused.
    await submit('123456', 'password1');
    expect(find.text('This password appeared in a data leak.'), findsOneWidget);
    expect(find.text('123456'), findsOneWidget);
    expect(store.user, isNull);

    await submit('123456', 'brand-new-pass');
    expect(jsonDecode(sent.lastWhere((r) => r.url.path.endsWith('/auth/password/reset')).body), {
      'reset': token, 'code': '123456', 'password': 'brand-new-pass', 'device_name': 'Android device',
      'terms_version': termsVersion,
    });
    expect(store.user?.email, 'ana@example.com');
    expect(find.byType(AuthScreen), findsNothing);
    expect(find.text('Password changed. Other devices were logged out.'), findsOneWidget);
  });

  testWidgets('people from before the terms agree first, and only then is the phone described', (tester) async {
    final store = await pump(tester, user: ApiUser.fromJson(_user(agreed: false)), agreed: false);
    expect(find.text('Before you go on'), findsOneWidget);
    expect(sent.any((r) => r.headers.containsKey('X-Device-Id')), isFalse);
    await tester.tap(find.text('I agree'));
    await tester.pumpAndSettle();
    expect(find.text('Before you go on'), findsNothing);
    expect(find.text('Profile'), findsOneWidget);
    await store.refresh();
    expect(sent.last.headers['X-Device-Id'], 'phone');
  });

  testWidgets('declining the terms logs out and keeps the documents', (tester) async {
    final store = await pump(tester, user: ApiUser.fromJson(_user(agreed: false)), agreed: false);
    await tester.tap(find.text('Log out and keep my documents'));
    await tester.pumpAndSettle();
    expect(store.user, isNull);
    expect(find.text('Before you go on'), findsNothing);
    expect(find.text('Profile'), findsOneWidget);
  });

  testWidgets('the use of Premium tools is counted until logging out', (tester) async {
    final store = await pump(tester, user: ApiUser.fromJson(_user(plan: 'premium')));
    final context = tester.element(find.byType(HomeScreen));
    requirePremium(context, 'x', () {});
    requirePremium(context, 'x', () {});
    await store.refresh();
    expect(sent.last.headers['X-Premium-Uses'], '2');
    await store.signOut();
    await store.signIn('ana@example.com', 'secret-pass');
    expect(sent.last.headers['X-Premium-Uses'], '0');
  });

  testWidgets('the full terms can be read without an account', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final link = find.text('Terms and Privacy Policy');
    Finder scrollable(Type screen) => find.descendant(of: find.byType(screen), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(link, 200, scrollable: scrollable(SettingsTab));
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.text('Terms and Conditions'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Your rights'), 400, scrollable: scrollable(TermsScreen));
  });
}
