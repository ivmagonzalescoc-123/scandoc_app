import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/scanner.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _user(String? avatar) => {
      'id': 1,
      'name': 'Ana Cruz',
      'email': 'ana@example.com',
      'role': 'user',
      'avatar_version': avatar,
      'membership': {'plan': 'free', 'period': null, 'expires_at': null},
    };

void main() {
  final photo = img.encodeJpg(img.Image(width: 8, height: 8));
  late List<http.Request> sent;
  String? version;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    sent = [];
    version = null;
  });

  Future<MembershipStore> store() async {
    final api = Api(client: MockClient((req) async {
      sent.add(req);
      switch ('${req.method} ${req.url.path.split('/api').last}') {
        case 'GET /me/avatar':
          return http.Response.bytes(photo, 200, headers: {'content-type': 'image/jpeg'});
        case 'POST /me/avatar':
          version = 'v2';
        case 'DELETE /me/avatar':
          version = null;
        case 'PUT /me/password':
          final ok = (jsonDecode(req.body) as Map)['current_password'] == 'old-secret';
          return ok
              ? http.Response('', 204)
              : http.Response(
                  '{"message":"x","errors":{"current_password":["The current password is incorrect."]}}', 422);
      }
      return http.Response(jsonEncode(_user(version)), 200);
    }));
    return MembershipStore(api, await SharedPreferences.getInstance(), 't', ApiUser.fromJson(_user(null)), null);
  }

  test('the photo is uploaded, kept for offline use, and removed', () async {
    final membership = await store();
    await membership.updateAvatar(photo);
    expect(membership.avatar, photo);
    final upload = sent.firstWhere((r) => r.method == 'POST');
    expect(upload.headers['content-type'], startsWith('multipart/form-data'));
    expect(latin1.decode(upload.bodyBytes), contains('name="photo"; filename="photo.jpg"'));

    expect((await store()).avatar, photo, reason: 'cached');

    await membership.updateAvatar(null);
    expect(membership.avatar, isNull);
    expect((await store()).avatar, isNull);
  });

  test('a photo set on another device is downloaded once', () async {
    version = 'v1';
    final membership = await store();
    await membership.refresh();
    await membership.refresh();
    expect(membership.avatar, photo);
    // The constructor also checks, so two downloads may overlap, never more.
    final before = sent.where((r) => r.url.path.endsWith('/me/avatar')).length;
    await membership.refresh();
    expect(sent.where((r) => r.url.path.endsWith('/me/avatar')).length, before);
  });

  test('photos are cut to a small square JPEG', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final Uint8List out = await squarePhoto(img.encodeJpg(img.Image(width: 900, height: 500)));
    final image = img.decodeJpg(out)!;
    expect((image.width, image.height), (256, 256));
    expect(out.length, lessThan(60 * 1024));
  });

  testWidgets('changing the password needs the current one', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final membership = await store();
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => DocumentsStore(Storage(Directory.systemTemp), [])),
        ChangeNotifierProvider.value(value: membership),
        ChangeNotifierProvider(create: (_) => NewsStore(membership, prefs)),
      ],
      child: const MaterialApp(home: HomeScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change password'));
    await tester.pumpAndSettle();

    Future<void> submit(String current, String next, String again) async {
      await tester.enterText(find.byType(TextField).at(0), current);
      await tester.enterText(find.byType(TextField).at(1), next);
      await tester.enterText(find.byType(TextField).at(2), again);
      await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
      await tester.pumpAndSettle();
    }

    await submit('old-secret', 'new-secret', 'different');
    expect(find.text('The new passwords don’t match'), findsOneWidget);
    expect(sent.any((r) => r.method == 'PUT'), isFalse);
    await submit('wrong', 'new-secret', 'new-secret');
    expect(find.text('The current password is incorrect.'), findsOneWidget);
    await submit('old-secret', 'new-secret', 'new-secret');
    expect(find.textContaining('Password changed'), findsOneWidget);
    expect(find.text('New password'), findsNothing);
  });

  test('the account is stored encrypted, also after an update', () async {
    final premium = {..._user(null), 'membership': {'plan': 'premium', 'period': 'permanent', 'expires_at': null}};
    SharedPreferences.setMockInitialValues({'scandoc.user.v1': jsonEncode(premium), 'scandoc.syncedAt': 1});
    FlutterSecureStorage.setMockInitialValues({'scandoc.token': 't'});
    final offline = Api(client: MockClient((_) async => throw http.ClientException('offline')));

    expect((await MembershipStore.load(offline)).isPremium, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
    expect((await MembershipStore.load(offline)).isPremium, isTrue);

    // Someone editing the preferences gets nothing.
    FlutterSecureStorage.setMockInitialValues({
      'scandoc.token': 't',
      'scandoc.account': jsonEncode({'user': _user(null), 'synced_at': 1}),
    });
    await prefs.setString('scandoc.user.v1', jsonEncode(premium));
    expect((await MembershipStore.load(offline)).isPremium, isFalse);
  });

  test('turning the clock back does not bring Premium back', () async {
    final offline = Api(client: MockClient((_) async => throw http.ClientException('offline')));
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final premium = ApiUser.fromJson({
      ..._user(null),
      'membership': {'plan': 'premium', 'period': 'monthly', 'expires_at': now.add(const Duration(days: 5)).toIso8601String()},
    });
    bool active(DateTime synced) => MembershipStore(offline, prefs, 't', premium, synced).isPremium;
    expect(active(now), isTrue);
    expect(active(now.add(const Duration(hours: 20))), isTrue);
    expect(active(now.add(const Duration(days: 30))), isFalse);
  });
}
