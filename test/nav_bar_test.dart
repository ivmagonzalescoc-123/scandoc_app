import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scandoc/theme.dart';
import 'package:scandoc/widgets/nav_bar.dart';

void main() {
  var behind = 0, scans = 0;

  Future<void> pump(WidgetTester tester, {Size size = const Size(360, 800), double text = 1, bool four = true, bool action = false}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    behind = scans = 0;
    var tab = 0;
    await tester.pumpWidget(MaterialApp(
      theme: lightTheme,
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(text), padding: const EdgeInsets.only(bottom: 24)),
        child: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            extendBody: true,
            body: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => behind++),
            bottomNavigationBar: NavBar(
              index: tab,
              onSelected: (i) => setState(() => tab = i),
              action: action ? (icon: Icons.document_scanner, label: 'Scan', onTap: () => scans++) : null,
              items: [
                (icon: Icons.description_outlined, selectedIcon: Icons.description, label: 'Documents'),
                (icon: Icons.account_circle_outlined, selectedIcon: Icons.account_circle, label: 'Profile'),
                if (four) (icon: Icons.settings_outlined, selectedIcon: Icons.settings, label: 'Settings'),
                (icon: Icons.shield_outlined, selectedIcon: Icons.shield, label: 'Admin'),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  testWidgets('only the icon and color of the open tab change', (tester) async {
    await pump(tester);
    final at = tester.getCenter(find.byIcon(Icons.shield_outlined));
    expect(tester.getCenter(find.byIcon(Icons.description)).dy, at.dy);
    expect(tester.widget<Icon>(find.byIcon(Icons.description)).color, Brand.beam);

    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byIcon(Icons.shield)), at);
    expect(tester.widget<Icon>(find.byIcon(Icons.shield)).color, Brand.beam);
    expect(tester.widget<Icon>(find.byIcon(Icons.description_outlined)).color, isNot(Brand.beam));
  });

  testWidgets('the page can be tapped right above the bar, but not through it', (tester) async {
    await pump(tester);
    final top = tester.getTopLeft(find.byType(NavBar)).dy;
    await tester.tapAt(Offset(180, top - 4));
    expect(behind, 1);
    await tester.tapAt(Offset(180, top + 4));
    expect(behind, 1);
  });

  testWidgets('the Scan button comes after the first tab, and never opens as one', (tester) async {
    await pump(tester, action: true);
    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
    expect(scans, 1);
    expect(find.byIcon(Icons.description), findsOneWidget, reason: 'The first tab is still open.');
    final names = [for (final name in ['Documents', 'Scan', 'Profile', 'Settings', 'Admin']) tester.getCenter(find.text(name)).dx];
    expect(names, orderedEquals([...names]..sort()));
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.account_circle), findsOneWidget);
    expect(scans, 1);
  });

  testWidgets('fits a small phone with large text', (tester) async {
    await pump(tester, size: const Size(320, 560), text: 2, action: true);
    for (final (label, icon) in const [
      ('Profile', Icons.account_circle),
      ('Settings', Icons.settings),
      ('Admin', Icons.shield),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.byIcon(icon), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
