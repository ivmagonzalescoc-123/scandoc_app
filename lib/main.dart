import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/home_screen.dart';
import 'screens/introduction_screen.dart';
import 'screens/opening_screen.dart';
import 'services/ads.dart';
import 'services/api.dart';
import 'services/device.dart';
import 'services/storage.dart';
import 'state/documents_store.dart';
import 'state/membership_store.dart';
import 'state/news_store.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Opening(load: _load));
}

/// Loads saved documents and the cached account, so the app opens straight into
/// its offline state.
Future<Widget> _load() async {
  final storage = await Storage.open();
  final documents = await DocumentsStore.load(storage);
  final membership = await MembershipStore.load(Api(device: await deviceHeaders()));
  final preferences = await SharedPreferences.getInstance();

  final news = NewsStore(
    membership,
    preferences,
    pictureFolder: Directory('${(await getApplicationCacheDirectory()).path}/banners'),
  )..start();
  final introduce = needsIntroduction(preferences, used: documents.documents.isNotEmpty || membership.user != null);

  // The loading screen stays behind it. Not for people who never saw ScanDoc.
  if (!introduce && news.opensWithAd) await OpeningAd.show();

  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: documents),
      ChangeNotifierProvider.value(value: membership),
      ChangeNotifierProvider.value(value: news),
    ],
    child: ScanDocApp(introduce: introduce),
  );
}

class ScanDocApp extends StatelessWidget {
  const ScanDocApp({super.key, this.introduce = false});

  /// Whether to start with the introduction for first-timers.
  final bool introduce;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ScanDoc',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      home: introduce ? const IntroductionScreen(next: HomeScreen()) : const HomeScreen(),
    );
  }
}
