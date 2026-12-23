import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'screens/home_screen.dart';
import 'services/api.dart';
import 'services/storage.dart';
import 'state/documents_store.dart';
import 'state/membership_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Load saved documents and the cached account before the first frame,
  // so the app opens straight into its offline state.
  final storage = await Storage.open();
  final documents = await DocumentsStore.load(storage);
  final membership = await MembershipStore.load(Api());

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: documents),
        ChangeNotifierProvider.value(value: membership),
      ],
      child: const ScanDocApp(),
    ),
  );
}

class ScanDocApp extends StatelessWidget {
  const ScanDocApp({super.key});

  static const _seed = Color(0xFF2563EB);

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        margin: EdgeInsets.zero,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ScanDoc',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: const HomeScreen(),
    );
  }
}
