import 'package:flutter/material.dart';

import '../theme.dart';

/// The name of the app as in the brand guide: Scan and Doc each in their own
/// color, without a background.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 27});

  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      header: true,
      // It stays one word when there is little room or the phone's text is large.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: 'Scan', style: TextStyle(color: dark ? Colors.white : Brand.midnight)),
              TextSpan(text: 'Doc', style: TextStyle(color: dark ? Brand.scanCyan : Brand.deepCyan)),
            ],
          ),
          semanticsLabel: 'ScanDoc',
          maxLines: 1,
          style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w700, fontSize: size, height: 1.3),
        ),
      ),
    );
  }
}
