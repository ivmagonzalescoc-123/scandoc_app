import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/home_screen.dart';
import 'services/api.dart';
import 'services/device.dart';
import 'services/storage.dart';
import 'state/documents_store.dart';
import 'state/membership_store.dart';
import 'state/news_store.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Load saved documents and the cached account before the first frame,
  // so the app opens straight into its offline state.
  final storage = await Storage.open();
  final documents = await DocumentsStore.load(storage);
  final membership = await MembershipStore.load(Api(device: await deviceHeaders()));

  final news = NewsStore(
    membership,
    await SharedPreferences.getInstance(),
    pictureFolder: Directory('${(await getApplicationCacheDirectory()).path}/banners'),
  )..start();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: documents),
        ChangeNotifierProvider.value(value: membership),
        ChangeNotifierProvider.value(value: news),
      ],
      child: const ScanDocApp(),
    ),
  );
}

class ScanDocApp extends StatelessWidget {
  const ScanDocApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ScanDoc',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      home: const HomeScreen(),
    );
  }
}
