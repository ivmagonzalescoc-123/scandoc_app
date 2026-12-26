import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scandoc/theme.dart';
import 'package:scandoc/widgets/nav_bar.dart';

void main() {
  var behind = 0;

  Future<void> pump(WidgetTester tester, {Size size = const Size(360, 800), double text = 1, bool four = true}) async {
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
            bottomNavigationBar: NotchedNavBar(
              index: tab,
              onSelected: (i) => setState(() => tab = i),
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

  testWidgets('the icon of the open tab rises into the circle', (tester) async {
    await pump(tester);
    final low = tester.getCenter(find.byIcon(Icons.shield_outlined)).dy;
    expect(tester.getCenter(find.byIcon(Icons.description)).dy, low - 16);

    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byIcon(Icons.shield)).dy, low - 16);
    expect(tester.getCenter(find.byIcon(Icons.description_outlined)).dy, low);
    // The label stays where it was, under the circle.
    expect(tester.getCenter(find.text('Admin')).dx, tester.getCenter(find.byIcon(Icons.shield)).dx);
  });

  testWidgets('the page can be tapped beside the circle, but not through it', (tester) async {
    await pump(tester, four: false);
    final circle = tester.getCenter(find.byIcon(Icons.description)) - const Offset(0, 16);
    await tester.tapAt(circle);
    expect(behind, 0);
    await tester.tapAt(Offset(300, circle.dy));
    expect(behind, 1);
  });

  testWidgets('fits a small phone with large text', (tester) async {
    await pump(tester, size: const Size(320, 560), text: 2);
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
