import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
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
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers how many pages were asked for, as if every scan is cancelled.
class _Scanner extends CunningDocumentScannerPlatform {
  final limits = <int>[];

  /// Keeps the scanner open until this is done.
  Completer<void>? open;

  @override
  Future<void> cleanCache() async {}

  @override
  Future<ScanResult?> scanDocuments({
    int noOfPages = 100,
    ScannerSource scannerSource = ScannerSource.camera,
    ScanOutput output = ScanOutput.images,
    AndroidScannerMode androidScannerMode = AndroidScannerMode.full,
    IosScannerOptions? iosScannerOptions,
  }) async {
    limits.add(noOfPages);
    await open?.future;
    return null;
  }
}

Map<String, dynamic> _user({bool premium = true}) => {
      'id': 1,
      'name': 'Ana Cruz',
      'email': 'ana@example.com',
      'role': 'user',
      'membership': {'plan': premium ? 'premium' : 'free', 'period': premium ? 'permanent' : null, 'expires_at': null},
    };

Map<String, dynamic> _login(int id, String type, Duration ago, {String? phone, bool isNew = false, bool here = false}) => {
      'id': id,
      'type': type,
      'unusual': type == 'password_guessing',
      'ip': '112.198.1.$id',
      'device_name': phone,
      'new_phone': isNew,
      'this_phone': here,
      'created_at': DateTime.now().subtract(ago).toUtc().toIso8601String(),
    };

void main() {
  late _Scanner scanner;
  late List<Map<String, dynamic>> logins;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    CunningDocumentScannerPlatform.instance = scanner = _Scanner();
    logins = [];
  });

  Future<MembershipStore> start(WidgetTester tester, {Map<String, dynamic>? user}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final api = Api(client: MockClient((req) async {
      if (req.url.path.endsWith('/me/logins')) {
        final meta = {'current_page': 1, 'last_page': 1, 'total': logins.length};
        return http.Response(jsonEncode({'data': logins, 'meta': meta}), 200);
      }
      return req.url.path.endsWith('/logout') ? http.Response('', 204) : http.Response(jsonEncode(user), 200);
    }));
    final prefs = await SharedPreferences.getInstance();
    final membership = MembershipStore(api, prefs, user == null ? null : 't', user == null ? null : ApiUser.fromJson(user), null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => DocumentsStore(Storage(Directory.systemTemp), [])),
        ChangeNotifierProvider.value(value: membership),
        ChangeNotifierProvider(create: (_) => NewsStore(membership, prefs)),
      ],
      child: MaterialApp(theme: lightTheme, home: const HomeScreen()),
    ));
    await tester.pumpAndSettle();
    return membership;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  final plus = find.byTooltip('Scan');
  Future<void> scan(WidgetTester tester) async {
    await tester.tap(plus);
    await tester.pumpAndSettle();
  }

  bool limited(WidgetTester tester) => tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value;

  testWidgets('the page limit needs Premium to turn off', (tester) async {
    await start(tester);
    await tap(tester, 'Settings');
    expect(limited(tester), isTrue);
    expect(find.text('Change password'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Premium feature'), findsOneWidget);
    await tap(tester, 'Not now');
    expect(limited(tester), isTrue);
    await tap(tester, 'Documents');
    await scan(tester);
    expect(scanner.limits, [50]);
  });

  testWidgets('one scan button between the imports, for one page or many', (tester) async {
    await start(tester);
    expect(find.text('Single scan'), findsNothing);
    expect(find.text('Batch scan'), findsNothing);
    double x(Finder what) => tester.getCenter(what).dx;
    expect([x(find.text('Import photos')), x(plus), x(find.text('Import PDF'))], [lessThan(120), 180, greaterThan(240)]);

    scanner.open = Completer();
    await tester.tap(plus);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Working on your scan…').hitTestable(), findsOneWidget);
    // A second tap doesn't open a second scanner.
    await tester.tap(plus, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(scanner.limits, [50]);

    scanner.open!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Working on your scan…'), findsNothing);
    scanner.open = null;
    await scan(tester);
    expect(scanner.limits, [50, 50]);
  });

  testWidgets('turning the limit off takes ten seconds, and applies to the next scan', (tester) async {
    final membership = await start(tester, user: _user());
    await tap(tester, 'Settings');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.textContaining('runs out of memory'), findsOneWidget);
    TextButton button() => tester.widget<TextButton>(find.widgetWithText(TextButton, 'Turn off', skipOffstage: false));

    expect(find.text('Turn off (wait 10)'), findsOneWidget);
    await tester.tap(find.text('Turn off (wait 10)'));
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('Turn off (wait 1)'), findsOneWidget);
    expect(membership.limitsPages, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(button().onPressed, isNotNull);
    await tap(tester, 'Turn off');
    expect(limited(tester), isFalse);

    await tap(tester, 'Documents');
    await scan(tester);
    expect(scanner.limits, [1000]);

    // Turning it on again needs no warning.
    await tap(tester, 'Settings');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(limited(tester), isTrue);
  });

  testWidgets('closing the warning keeps the limit', (tester) async {
    final membership = await start(tester, user: _user());
    await tap(tester, 'Settings');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tap(tester, 'Keep the limit');
    expect(membership.limitsPages, isTrue);
  });

  testWidgets('the limit is back without Premium, and for the next person', (tester) async {
    final membership = await start(tester, user: _user());
    await membership.setLimitsPages(false);
    expect(membership.limitsPages, isFalse);
    final free = MembershipStore(
      Api(client: MockClient((_) async => http.Response('', 500))),
      await SharedPreferences.getInstance(),
      't',
      ApiUser.fromJson(_user(premium: false)),
      null,
    );
    expect(free.limitsPages, isTrue);

    // Logging out is under Profile.
    await tap(tester, 'Profile');
    await tester.scrollUntilVisible(find.text('Log out'), 200, scrollable: find.byType(Scrollable).hitTestable().first);
    await tester.pumpAndSettle();
    await tap(tester, 'Log out');
    await tester.tap(find.widgetWithText(TextButton, 'Log out'));
    await tester.pumpAndSettle();
    expect(membership.user, isNull);
    expect(find.text('Log in or sign up'), findsOneWidget);
    expect(find.text('Log out'), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool('scandoc.noPageLimit'), isNull);
  });

  Future<void> openLogins(WidgetTester tester) async {
    await start(tester, user: _user());
    await tap(tester, 'Settings');
    await tap(tester, 'Login activity');
  }

  testWidgets('people see where their account was used', (tester) async {
    logins = [
      _login(3, 'login', const Duration(minutes: 5), phone: 'Samsung SM-A546E', isNew: true, here: true),
      _login(2, 'login_failed', const Duration(days: 3), phone: 'Oppo A18'),
      _login(1, 'registered', const Duration(days: 40)),
    ];
    await openLogins(tester);
    // It was on this phone, so it was them.
    expect(find.text('Nothing unusual this week'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Change password'), findsNothing);
    for (final text in ['Logged in', 'New phone', 'This phone', 'Wrong password', 'Signed up']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.textContaining('Unknown phone'), findsOneWidget);
    expect(find.textContaining('IP 112.198.1.2'), findsOneWidget);
  });

  testWidgets('a login on a new phone is asked about, and leads to a new password', (tester) async {
    logins = [
      _login(2, 'login', const Duration(days: 1), phone: 'Oppo A18', isNew: true),
      _login(1, 'login', const Duration(days: 9), phone: 'Samsung SM-A546E', here: true),
    ];
    await openLogins(tester);
    expect(find.text('Was this you?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
    await tester.pumpAndSettle();
    expect(find.text('Current password'), findsOneWidget);
  });

  testWidgets('password guessing is a warning, and worse when someone got in after it', (tester) async {
    logins = [_login(7, 'password_guessing', const Duration(hours: 2), phone: 'Oppo A18')];
    await openLogins(tester);
    expect(find.text('Someone may be guessing your password'), findsOneWidget);
    expect(find.text('Many wrong passwords'), findsOneWidget);

    logins = [_login(8, 'login', const Duration(hours: 1), phone: 'Oppo A18', isNew: true), ...logins];
    await tester.fling(find.text('Many wrong passwords'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Someone may have guessed your password'), findsOneWidget);
  });
}
