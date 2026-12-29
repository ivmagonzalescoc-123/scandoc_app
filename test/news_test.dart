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
import 'package:scandoc/screens/admin/banner_crop_screen.dart';
import 'package:scandoc/screens/home_screen.dart';
import 'package:scandoc/screens/inbox_screen.dart';
import 'package:scandoc/screens/upgrade_screen.dart';
import 'package:scandoc/services/ads.dart';
import 'package:scandoc/services/api.dart';
import 'package:scandoc/services/scanner.dart';
import 'package:scandoc/services/storage.dart';
import 'package:scandoc/state/documents_store.dart';
import 'package:scandoc/state/membership_store.dart';
import 'package:scandoc/state/news_store.dart';
import 'package:scandoc/widgets/news.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime.now().toUtc();
final _picture = img.encodeJpg(img.Image(width: 24, height: 10));

Map<String, dynamic> _user(String role, [int id = 1]) => {
      'id': id, 'name': 'Ana Cruz', 'email': 'ana@example.com', 'role': role, 'terms_accepted': true,
      'membership': {'plan': 'free', 'period': null, 'expires_at': null},
    };

Map<String, dynamic> _memo(int id, String title, {int daysAgo = 0}) =>
    {'id': id, 'title': title, 'body': 'Text of $title', 'from': id == 1 ? 'moderator' : 'admin', 'created_at': _now.subtract(Duration(days: daysAgo)).toIso8601String()};

Map<String, dynamic> _notice(String id, String title, {int daysAgo = 0, String? open}) => {
      'id': id, 'kind': open == 'logins' ? 'security' : 'premium', 'title': title, 'body': 'Until {date}.',
      'date': '2027-06-15T12:00:00Z', 'open': open, 'created_at': _now.subtract(Duration(days: daysAgo)).toIso8601String(),
    };

Map<String, dynamic> _price(int full, [int? price, int percent = 0, String? offer, String? endsAt]) =>
    {'full_cents': full, 'price_cents': price ?? full, 'percent': percent, 'offer': offer, 'ends_at': endsAt};

Map<String, dynamic> _discount({bool on = true}) => {
      'id': 9, 'name': 'New Year', 'percent': 30, 'period': null, 'first_time_only': false,
      'starts_at': null, 'ends_at': null, 'status': on ? 'active' : 'off', 'created_at': _now.toIso8601String(),
    };

Map<String, dynamic> _free({bool on = true}) => {
      'id': 3, 'name': 'Summer', 'audience': 'registered', 'active_days': null, 'people': 12,
      'registered_from': DateTime(2026).toUtc().toIso8601String(), 'registered_until': DateTime(2027).toUtc().toIso8601String(),
      'starts_at': _now.toIso8601String(), 'ends_at': null, 'status': on ? 'active' : 'off', 'created_at': _now.toIso8601String(),
    };

void main() {
  late List<http.Request> sent;
  late SharedPreferences prefs;
  late Map<String, dynamic> news;
  late bool offline;

  /// What the server says about the ads.
  late Map<String, bool> ads;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sent = [];
    offline = false;
    ads = {'app_open': false, 'watermark': true, 'markup': true, 'translate': true};
    news = {
      'prices': {'monthly': _price(12900), 'yearly': _price(154800)},
      'memos': <Object>[], 'banners': <Object>[], 'release': null,
    };
  });

  /// Opens the app. [role] is null without an account.
  Future<NewsStore> open(WidgetTester tester, {String? role = 'user', int id = 1, Widget home = const HomeScreen()}) async {
    tester.view.physicalSize = const Size(1080, 2700);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final api = Api(
      device: const {'X-Device-Id': 'phone', 'X-App-Version': '0.2.2'},
      client: MockClient((req) async {
        sent.add(req);
        if (offline) throw const SocketException('offline');
        final path = req.url.path.split('/api').last;
        if (path.startsWith('/banners/')) return http.Response.bytes(_picture, 200);
        if (req.method == 'DELETE') return http.Response('', 204);
        final Object body = switch (path) {
          '/news' => news,
          '/admin/overview' => {'users': 1, 'new_this_week': 1, 'premium': 0, 'disabled': 0},
          '/admin/discounts' when req.method == 'GET' => {
              'data': [_discount()], 'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
            },
          '/admin/memos' when req.method == 'GET' => {
              'data': [_memo(1, 'Old memo')], 'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
            },
          '/admin/discounts/9' => _discount(on: false),
          '/admin/free-premium/count' => {'people': 12},
          '/admin/free-premium' when req.method == 'GET' => {
              'data': [_free()], 'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
            },
          '/admin/free-premium/3' => _free(on: false),
          _ when path.startsWith('/admin/ads') => ads,
          '/me' => _user(role ?? 'user', id),
          '/auth/login' => {'token': 't', 'user': _user('user', id)},
          _ => <String, Object>{},
        };
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );
    final user = role == null ? null : ApiUser.fromJson(_user(role, id));
    final membership = MembershipStore(api, prefs, user == null ? null : 't', user, null);
    final store = NewsStore(membership, prefs);
    addTearDown(store.dispose);
    await tester.pumpWidget(MultiProvider(
      key: UniqueKey(),
      providers: [
        ChangeNotifierProvider(create: (_) => DocumentsStore(Storage(Directory.systemTemp), [])),
        ChangeNotifierProvider.value(value: membership),
        ChangeNotifierProvider.value(value: store),
      ],
      child: MaterialApp(home: home),
    ));
    store.start();
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('an update is offered at every opening, a memo only once', (tester) async {
    news['release'] = {'id': 1, 'version': '0.10.0', 'link': 'https://example.com/a.apk', 'notes': 'Faster', 'created_at': _now.toIso8601String()};
    news['memos'] = [_memo(2, 'Holiday'), _memo(1, 'Welcome', daysAgo: 30)];
    await open(tester);
    expect(find.text('Update available'), findsOneWidget);
    expect(find.textContaining('You have 0.2.2.'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.text('Text of Holiday'), findsOneWidget);
    // Who wrote it is above it.
    expect(tester.getBottomLeft(find.text('From Admin')).dy, lessThan(tester.getTopLeft(find.text('Holiday')).dy));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notifications, 1 new'), findsOneWidget);

    // Opened again without internet.
    offline = true;
    await open(tester);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.text('Text of Holiday'), findsNothing);
    await tester.tap(find.byTooltip('Notifications, 1 new'));
    await tester.pumpAndSettle();
    expect(find.text('Text of Holiday'), findsOneWidget);
    expect(find.text('Text of Welcome'), findsOneWidget);
    expect(find.text('From Moderator'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notifications'), findsOneWidget);
  });

  testWidgets('notifications and memos have their own tab, with a red dot while new', (tester) async {
    news['notices'] = [_notice('a', 'You received Premium'), _notice('b', 'Voucher redeemed', daysAgo: 9)];
    news['memos'] = [_memo(2, 'Welcome', daysAgo: 8)];
    await open(tester);
    // The one from nine days ago is not called new.
    await tester.tap(find.byTooltip('Notifications, 2 new'));
    await tester.pumpAndSettle();
    expect(find.text('Voucher redeemed'), findsOneWidget);
    expect(find.text('Until Jun 15, 2027.'), findsNWidgets(2));
    // Only on the tabs, not beside what is new.
    Finder onTab(String name) => find.descendant(of: find.widgetWithText(Tab, name), matching: find.byType(NewDot));
    expect(onTab('Notifications'), findsOneWidget);
    expect(onTab('Memos'), findsOneWidget);
    expect(find.byType(NewDot), findsNWidgets(2));
    // Leaving a tab at once is not reading it.
    await tester.tap(find.text('Memos'));
    await tester.pumpAndSettle();
    expect(find.text('Text of Welcome'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(onTab('Memos'), findsNothing);
    expect(onTab('Notifications'), findsOneWidget);
    await tester.tap(find.text('Notifications'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(NewDot), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notifications'), findsOneWidget);

    // Something newer, after opening the app again.
    news['notices'] = [_notice('c', 'Login on a new phone', open: 'logins'), ...news['notices'] as List];
    await open(tester);
    expect(find.byTooltip('Notifications, 1 new'), findsNothing, reason: 'it has the same time as the last one seen');
    news['notices'] = [
      {..._notice('d', 'Login on a new phone', open: 'logins'), 'created_at': _now.add(const Duration(minutes: 1)).toIso8601String()},
      ...news['notices'] as List,
    ];
    await open(tester);
    await tester.tap(find.byTooltip('Notifications, 1 new'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Login on a new phone').first);
    await tester.pumpAndSettle();
    expect(find.text('Login activity'), findsOneWidget);
  });

  testWidgets('nobody sees the notifications of the person before them', (tester) async {
    news['notices'] = [_notice('a', 'You received Premium')];
    final store = await open(tester);
    expect(store.notices, hasLength(1));
    offline = true;
    expect((await open(tester)).notices, hasLength(1), reason: 'kept for the same person');
    expect((await open(tester, role: null)).notices, isEmpty);
    expect((await open(tester, id: 2)).notices, isEmpty);
  });

  testWidgets('the same or an older version is not offered', (tester) async {
    news['release'] = {'id': 1, 'version': '0.2.2', 'link': 'https://example.com', 'notes': null, 'created_at': _now.toIso8601String()};
    await open(tester);
    expect(find.text('Update available'), findsNothing);
    expect(isNewerVersion('0.2.10', '0.2.9'), isTrue);
    expect(isNewerVersion('1.0.0', '0.9.9'), isTrue);
    expect(isNewerVersion('0.2.2', '0.3.0'), isFalse);
    expect(isNewerVersion('0.3.0', ''), isFalse);
  });

  testWidgets('a closed promotion is back after opening the app again or logging in', (tester) async {
    await open(tester, role: null);
    expect(tester.getSize(find.byType(PromoBanners)).height, 0);

    news['memos'] = [_memo(2, 'Holiday')];
    news['banners'] = [
      {'id': 5, 'width': 24, 'height': 10, 'link': null, 'ends_at': null},
      {'id': 6, 'width': 24, 'height': 10, 'link': null, 'ends_at': _now.subtract(const Duration(days: 1)).toIso8601String()},
    ];
    await open(tester, role: null);
    expect(find.bySemanticsLabel('Promotion'), findsOneWidget);
    // Memos are for people with an account.
    expect(find.text('Text of Holiday'), findsNothing);
    expect(find.byType(InboxBell), findsNothing);
    for (final request in sent) {
      expect(request.headers.keys, isNot(contains('X-Device-Id')), reason: '${request.url}');
      expect(request.headers.keys, isNot(contains('Authorization')));
    }

    Future<void> close() async {
      await tester.tap(find.byTooltip('Close promotion'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Promotion'), findsNothing);
    }

    await close();
    // Also for people who closed it for good in an older version.
    await prefs.setStringList('scandoc.closedBanners', ['5']);
    final store = await open(tester, role: null);
    expect(find.bySemanticsLabel('Promotion'), findsOneWidget);

    await close();
    await store.refresh();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Promotion'), findsNothing, reason: 'new news alone does not bring it back');
    await tester.element(find.byType(HomeScreen)).read<MembershipStore>().signIn('ana@example.com', 'password');
    await tester.pumpAndSettle();
    if (find.text('Text of Holiday').evaluate().isNotEmpty) {
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }
    expect(find.bySemanticsLabel('Promotion'), findsOneWidget);
  });

  testWidgets('several promotions take turns, and start again after the last', (tester) async {
    Map<String, dynamic> banner(int id, int width, int height) =>
        {'id': id, 'width': width, 'height': height, 'link': null, 'ends_at': null};
    Finder shown(int n, int of) => find.bySemanticsLabel('Promotion $n of $of');
    news['banners'] = [banner(5, 24, 10)];
    await open(tester);
    final alone = tester.getSize(find.byType(PromoBanners)).height;

    // The tall one takes no more room.
    news['banners'] = [banner(5, 24, 10), banner(6, 10, 24), banner(7, 10, 10)];
    await open(tester);
    expect(tester.getSize(find.byType(PromoBanners)).height, closeTo(alone + 14, 1));
    expect(shown(1, 3), findsOneWidget);
    Future<void> wait(int seconds) async {
      await tester.pump(Duration(seconds: seconds));
      await tester.pumpAndSettle();
    }

    for (final n in [2, 3, 1]) {
      await wait(5);
      expect(shown(n, 3), findsOneWidget);
    }
    // Back from the first to the last.
    await tester.drag(find.byType(PageView), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(shown(3, 3), findsOneWidget);
    // Not while someone holds it, or is somewhere else.
    final finger = await tester.startGesture(tester.getCenter(find.byType(PageView)));
    await wait(12);
    expect(shown(3, 3), findsOneWidget);
    await finger.up();
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    await wait(12);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(shown(3, 3), findsOneWidget);

    await tester.tap(find.byTooltip('Close promotion').hitTestable());
    await tester.pumpAndSettle();
    expect(shown(1, 2), findsOneWidget);
    await tester.tap(find.byTooltip('Close promotion').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsNothing);
    expect(find.bySemanticsLabel('Promotion'), findsOneWidget);
    expect(tester.getSize(find.byType(PromoBanners)).height, alone);
  });

  testWidgets('promotions stay where they are for people who turned animations off', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    news['banners'] = [for (final id in [5, 6]) {'id': id, 'width': 24, 'height': 10, 'link': null, 'ends_at': null}];
    await open(tester);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Promotion 1 of 2'), findsOneWidget);
  });

  testWidgets('the chosen part of a photo becomes a banner', (tester) async {
    // Red on the left, blue on the right, and much too high.
    final source = img.fill(img.Image(width: 400, height: 600), color: img.ColorRgb8(200, 0, 0));
    img.fillRect(source, x1: 200, y1: 0, x2: 399, y2: 599, color: img.ColorRgb8(0, 0, 200));
    final photo = (await tester.runAsync(() => openImage(img.encodePng(source))))!;
    Uint8List? made;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => made = await Navigator.of(context)
              .push(MaterialPageRoute<Uint8List>(builder: (_) => BannerCropScreen(photo: photo))),
          child: const Text('Open'),
        ),
      ),
    ));
    Future<img.Image> use({Offset? drag, double? slide}) async {
      made = null;
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      if (slide != null) await tester.drag(find.byType(Slider), Offset(slide, 0));
      if (drag != null) await tester.dragFrom(const Offset(400, 200), drag);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use'));
      for (var i = 0; i < 100 && made == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      return img.decodeJpg(made!)!;
    }

    bool red(img.Pixel p) => p.r > 150 && p.b < 60;
    var banner = await use();
    expect((banner.width, banner.height), (1200, 500));
    expect((red(banner.getPixel(100, 250)), red(banner.getPixel(1100, 250))), (true, false));
    // Larger, and moved as far to the right as it goes: only red is left.
    banner = await use(slide: 200, drag: const Offset(3000, 0));
    expect((banner.width, banner.height), (1200, 500));
    expect((red(banner.getPixel(10, 250)), red(banner.getPixel(1190, 250))), (true, true));
    photo.dispose();
  });

  testWidgets('an admin turns on free Premium for a group, and off again', (tester) async {
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await open(tester, role: 'moderator');
    await tap(find.text('Admin'));
    expect(find.text('Free Premium'), findsNothing);
    await open(tester, role: 'admin');
    await tap(find.text('Admin'));
    await tap(find.text('Free Premium'));
    expect(find.textContaining('For accounts made from Jan 1, 2026 to Dec 31, 2026\n12 accounts so far'), findsOneWidget);
    await tap(find.byType(Switch));
    expect(jsonDecode(sent.lastWhere((r) => r.method == 'PATCH').body), {'disabled': true});

    await tap(find.text('Turn on'));
    final start = find.widgetWithText(FilledButton, 'Turn on free Premium');
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    expect(find.textContaining('12 accounts have Premium for free, until'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Name people see'), 'Christmas');
    await tap(find.widgetWithText(ChoiceChip, 'Active accounts'));
    await tap(find.widgetWithText(ChoiceChip, 'Last 7 days'));
    expect(sent.last.url.queryParameters, {'audience': 'active', 'active_days': '7'});
    await tap(find.widgetWithText(ChoiceChip, 'By sign-up date'));
    await tap(find.widgetWithText(ChoiceChip, 'Choose a year'));
    await tap(find.widgetWithText(ListTile, '2026'));
    final group = {
      'audience': 'registered',
      'registered_from': DateTime(2026).toUtc().toIso8601String(),
      'registered_until': DateTime(2027).toUtc().toIso8601String(),
    };
    expect(sent.last.url.queryParameters, group);
    await tap(find.widgetWithText(ChoiceChip, 'Until I turn it off'));
    expect(find.textContaining('until you turn it off'), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, '1 week'));
    await tap(start);
    final now = DateTime.now();
    expect(jsonDecode(sent.lastWhere((r) => r.method == 'POST').body), {
      'name': 'Christmas', ...group, 'ends_at': DateTime(now.year, now.month, now.day + 7).toUtc().toIso8601String(),
    });
    expect(start, findsNothing);
  });

  testWidgets('an admin turns each kind of ad on and off', (tester) async {
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await open(tester, role: 'moderator');
    await tap(find.text('Admin'));
    expect(find.text('Ads'), findsNothing);
    final store = await open(tester, role: 'admin');
    expect((store.showsAd(AdKind.appOpen), store.showsAd(AdKind.watermark)), (false, true));
    await tap(find.text('Admin'));
    await tap(find.text('Ads'));
    Finder ad(String title) => find.widgetWithText(SwitchListTile, title);
    bool on(String title) => tester.widget<SwitchListTile>(ad(title)).value;
    expect([for (final t in ['Opening ad', 'Remove the ScanDoc watermark', 'Draw and sign', 'Translate']) on(t)],
        [false, true, true, true]);

    news['ads'] = ads = {...ads, 'app_open': true};
    await tap(ad('Opening ad'));
    final change = sent.lastWhere((r) => r.method == 'PATCH');
    expect((change.url.path.split('/api').last, change.body), ('/admin/ads/app_open', '{"enabled":true}'));
    expect(on('Opening ad'), isTrue);
    expect(store.showsAd(AdKind.appOpen), isTrue);
    expect(store.opensWithAd, isFalse, reason: 'staff have Premium');

    // They can still look at it, and hear why if there is none.
    final play = OpeningAd.player;
    addTearDown(() => OpeningAd.player = play);
    var shown = 0;
    OpeningAd.player = () async => shown++;
    await tap(find.text('Try it now'));
    expect((shown, find.text('No ad to show').evaluate().length), (1, 0));
    OpeningAd.player = () async => throw AdUnavailableException();
    await tap(find.text('Try it now'));
    expect(find.text('No ad to show'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    news['ads'] = ads = {...ads, 'watermark': false};
    await tap(ad('Remove the ScanDoc watermark'));
    expect(find.text('Off: only with Premium'), findsOneWidget);
    expect(store.showsAd(AdKind.watermark), isFalse);
  });

  testWidgets('free Premium unlocks everything, and newcomers hear about it', (tester) async {
    final end = _now.add(const Duration(days: 3));
    news['free_premium'] = {'name': 'Christmas', 'ends_at': end.toIso8601String()};
    await open(tester, role: null, home: const UpgradeScreen());
    await tester.scrollUntilVisible(find.textContaining('Make a free account to use it.'), 200);
    expect(find.text('Christmas'), findsOneWidget);
    news['free_premium'] = {'name': 'Christmas', 'ends_at': _now.subtract(const Duration(minutes: 1)).toIso8601String()};
    await open(tester, role: null, home: const UpgradeScreen());
    expect(find.text('Christmas'), findsNothing);

    ApiUser user(DateTime? ends, DateTime valid) => ApiUser.fromJson({
          ..._user('user'),
          'membership': {
            'plan': 'premium', 'period': 'free', 'expires_at': valid.toIso8601String(),
            'free': {'name': 'Christmas', 'ends_at': ends?.toIso8601String()},
          },
        });
    final dated = ApiUser.fromJson(jsonDecode(jsonEncode(user(end, end).toJson())) as Map<String, dynamic>);
    expect((dated.isPremium, dated.isPermanent, dated.isFree, dated.freeName), (true, false, true, 'Christmas'));
    expect(dated.premiumUntil, end.toLocal().subtract(const Duration(seconds: 1)));
    // Without an end it isn't shown as ending within a week.
    final open_ = user(null, _now.add(const Duration(days: 7)));
    expect((open_.isPremium, open_.premiumUntil), (true, null));
    expect(user(null, _now.subtract(const Duration(days: 1))).isPremium, isFalse);
  });

  testWidgets('the plans show the discount until it ends', (tester) async {
    final soon = _now.add(const Duration(days: 2)).toIso8601String();
    news['prices'] = {'monthly': _price(12900, 9000, 30, 'New Year', soon), 'yearly': _price(154800, 108400, 30, 'New Year', soon)};
    await open(tester, home: const UpgradeScreen());
    await tester.scrollUntilVisible(find.text('₱1,084 / year'), 200);
    expect(find.text('₱90 / month'), findsOneWidget);
    expect(find.text('30% off'), findsNWidgets(2));
    await tester.scrollUntilVisible(find.textContaining('New Year: ₱1,084 instead of ₱1,548, until'), 200);

    news['prices'] = {
      'monthly': _price(12900, 9000, 30, 'New Year', _now.subtract(const Duration(minutes: 1)).toIso8601String()),
      'yearly': _price(154800),
    };
    await open(tester, home: const UpgradeScreen());
    await tester.scrollUntilVisible(find.text('₱1,548 / year'), 200);
    expect(find.text('₱129 / month'), findsOneWidget);
    expect(find.textContaining('% off'), findsNothing);
  });

  testWidgets('a moderator starts a discount and sends a memo', (tester) async {
    await open(tester, role: 'moderator');
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Map<String, dynamic> posted(String path) =>
        jsonDecode(sent.lastWhere((r) => r.method == 'POST' && r.url.path.endsWith(path)).body) as Map<String, dynamic>;

    await tap(find.text('Admin'));
    await tap(find.text('Discounts'));
    expect(find.text('30% off: New Year'), findsOneWidget);
    await tap(find.byType(Switch));
    expect(jsonDecode(sent.lastWhere((r) => r.method == 'PATCH').body), {'disabled': true});

    await tap(find.text('New discount'));
    final start = find.widgetWithText(FilledButton, 'Start discount');
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Name people see'), 'Valentines');
    await tester.enterText(find.widgetWithText(TextField, 'Percent off'), '50');
    await tester.pumpAndSettle();
    expect(find.textContaining('Monthly: ₱129 becomes ₱65'), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, 'Yearly'));
    await tap(find.text('Only first-time subscribers'));
    await tap(start);
    expect(posted('/discounts'), {
      'name': 'Valentines', 'percent': 50, 'period': 'yearly', 'first_time_only': true, 'starts_at': null, 'ends_at': null,
    });
    expect(start, findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tap(find.text('Memos'));
    await tap(find.text('New memo'));
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Hello');
    await tester.enterText(find.widgetWithText(TextField, 'Message'), 'Good news');
    await tester.pumpAndSettle();
    await tap(find.text('Send to everyone'));
    expect(posted('/memos'), {'title': 'Hello', 'body': 'Good news'});
    await tap(find.byTooltip('Delete'));
    await tap(find.widgetWithText(TextButton, 'Delete'));
    expect(sent.lastWhere((r) => r.method == 'DELETE').url.path, endsWith('/admin/memos/1'));
  });

  test('pictures are kept on the phone until their promotion is gone', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final folder = await Directory.systemTemp.createTemp('scandoc_test');
    addTearDown(() => folder.delete(recursive: true));
    var downloads = 0;
    Future<NewsStore> store() async {
      final api = Api(client: MockClient((req) async {
        if (!req.url.path.contains('/banners/')) return http.Response(jsonEncode(news), 200);
        downloads++;
        return http.Response.bytes(_picture, 200);
      }));
      final store = NewsStore(MembershipStore(api, prefs, null, null, null), prefs, pictureFolder: folder);
      await store.refresh();
      return store;
    }

    news['banners'] = [{'id': 5, 'width': 24, 'height': 10, 'link': null, 'ends_at': null}];
    expect((await store()).banners.single.$2, _picture);
    expect((await store()).banners.single.$2, _picture);
    expect(downloads, 1);
    news['banners'] = <Object>[];
    expect((await store()).banners, isEmpty);
    expect(folder.listSync(), isEmpty);
  });

  testWidgets('a promotion picture is made small enough to send', (tester) async {
    await tester.runAsync(() async {
      final noise = img.noise(img.Image(width: 1200, height: 500), 90);
      final photo = await openImage(img.encodePng(noise));
      final jpeg = await bannerPicture(photo, const Rect.fromLTWH(0, 0, 1200, 500));
      photo.dispose();
      expect(jpeg.length, lessThan(600 * 1024));
      final result = img.decodeJpg(jpeg)!;
      expect((result.width, result.height), (1200, 500));
    });
  });
}
