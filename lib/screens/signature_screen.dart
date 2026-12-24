import 'package:flutter/material.dart';

import '../services/marks.dart';
import '../widgets/glass.dart';

/// The drawn lines, and whether to keep them for the next document.
typedef NewSignature = ({List<List<double>> strokes, bool save});

/// A pad to sign on with a finger. Pops with a [NewSignature], or null.
class SignatureScreen extends StatefulWidget {
  const SignatureScreen({super.key});

  @override
  State<SignatureScreen> createState() => _SignatureScreenState();
}

class _SignatureScreenState extends State<SignatureScreen> {
  List<List<Offset>> _strokes = [];
  int? _finger;
  bool _save = true;

  void _done() {
    final strokes = trimSignature(_strokes);
    if (strokes != null) {
      Navigator.pop<NewSignature>(context, (strokes: strokes, save: _save));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sign in the white area first')));
    }
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        appBar: AppBar(
          title: const Text('Your signature'),
          actions: [
            TextButton(
              onPressed: _strokes.isEmpty ? null : () => setState(() => _strokes = []),
              child: const Text('Clear'),
            ),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 1.5,
                      child: Semantics(
                        label: 'Sign here with your finger',
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: (e) {
                            if (_finger != null) return;
                            _finger = e.pointer;
                            setState(() => _strokes = [..._strokes, [e.localPosition]]);
                          },
                          onPointerMove: (e) {
                            if (e.pointer == _finger) setState(() => _strokes.last.add(e.localPosition));
                          },
                          onPointerUp: (e) => e.pointer == _finger ? _finger = null : null,
                          onPointerCancel: (e) => e.pointer == _finger ? _finger = null : null,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: CustomPaint(key: const ValueKey('pad'), painter: _PadPainter(_strokes)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Save it to use again'),
                  subtitle: const Text('Kept on this phone only'),
                  value: _save,
                  onChanged: (v) => setState(() => _save = v),
                ),
                const SizedBox(height: 8),
                FilledButton(onPressed: _strokes.isEmpty ? null : _done, child: const Text('Use this signature')),
              ],
            ),
          ),
        ),
      );
}

class _PadPainter extends CustomPainter {
  _PadPainter(this.strokes);

  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = Colors.white)
      ..drawLine(
        Offset(24, size.height * 0.74),
        Offset(size.width - 24, size.height * 0.74),
        Paint()
          ..color = const Color(0xFFB4C5D6)
          ..strokeWidth = 1.5,
      );
    drawSignature(
      canvas,
      [
        for (final s in strokes) [for (final p in s) ...[p.dx / size.width, p.dy / size.width]],
      ],
      size.width,
      const Color(0xFF111827),
    );
  }

  @override
  bool shouldRepaint(_PadPainter old) => true;
}
