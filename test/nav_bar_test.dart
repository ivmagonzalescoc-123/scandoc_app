import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scandoc/theme.dart';
import 'package:scandoc/widgets/nav_bar.dart';

void main() {
  var behind = 0;

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(360, 800),
    double text = 1,
    bool four = true,
    bool five = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    behind = 0;
    var tab = 0;
    await tester.pumpWidget(MaterialApp(
      theme: lightTheme,
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(text), padding: const EdgeInsets.only(bottom: 24)),
        child: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            extendBody: true,
            body: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => behind++),
            bottomNavigationBar: IslandNavBar(
              index: tab,
              onSelected: (i) => setState(() => tab = i),
              items: [
                (icon: Icons.description_outlined, selectedIcon: Icons.description, label: 'Documents'),
                if (five) (icon: Icons.portrait_outlined, selectedIcon: Icons.portrait, label: 'ID photos'),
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

  final circle = find.byKey(const ValueKey('circle'));

  testWidgets('a circle slides to the icon of the open tab', (tester) async {
    await pump(tester);
    expect(tester.getCenter(circle), tester.getCenter(find.byIcon(Icons.description)));
    final size = tester.getSize(circle);
    expect(size.width, size.height);

    await tester.tap(find.text('Admin'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    // On its way it is long, and never leaves the bar.
    expect(tester.getSize(circle).width, greaterThan(size.width * 2));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.getSize(circle), size);
    expect(tester.getCenter(circle), tester.getCenter(find.byIcon(Icons.shield)));
    expect(find.byIcon(Icons.description_outlined), findsOneWidget);
    // The label is under the icon.
    expect(tester.getCenter(find.text('Admin')).dx, tester.getCenter(find.byIcon(Icons.shield)).dx);
  });

  testWidgets('it floats: the page can be tapped beside it, but not through it', (tester) async {
    await pump(tester, four: false);
    final bar = tester.getRect(find.byType(Material).last), icon = tester.getCenter(find.byIcon(Icons.description));
    expect(bar.left, greaterThanOrEqualTo(16));
    expect(bar.bottom, lessThan(800 - 24), reason: 'above the phone’s own buttons');
    await tester.tapAt(icon);
    await tester.tapAt(Offset(bar.left + bar.width / 6, bar.bottom - 6));
    expect(behind, 0);
    await tester.tapAt(Offset(6, icon.dy));
    expect(behind, 1);
  });

  testWidgets('fits a small phone with large text', (tester) async {
    // Staff have five tabs.
    await pump(tester, size: const Size(320, 560), text: 2, five: true);
    for (final (label, icon) in const [
      ('ID photos', Icons.portrait),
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
