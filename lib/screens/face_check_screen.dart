import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/face.dart';
import '../services/id_photo.dart';
import '../theme.dart';
import '../widgets/glass.dart';

/// Looks at a photo before it becomes an ID photo: the light, the face and the
/// distance, with how to do better. Pops with a [Portrait] to go on with, with
/// false to try another photo, or null when someone goes back.
class FaceCheckScreen extends StatefulWidget {
  const FaceCheckScreen({super.key, required this.photo, this.study = studyFace});

  /// This screen disposes of it, unless it goes on in the portrait.
  final ui.Image photo;
  final Future<(List<FaceShape>, FaceLight?)> Function(ui.Image photo) study;

  @override
  State<FaceCheckScreen> createState() => _FaceCheckScreenState();
}

class _FaceCheckScreenState extends State<FaceCheckScreen> with SingleTickerProviderStateMixin {
  late final _scan = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  FaceShape? _face;
  List<PhotoCheck>? _checks;
  bool _used = false;

  @override
  void initState() {
    super.initState();
    _scan.repeat(reverse: true);
    _look();
  }

  Future<void> _look() async {
    // The line goes over the face at least once, or nobody sees what happens.
    final seen = Future<void>.delayed(const Duration(milliseconds: 1100));
    List<PhotoCheck> checks;
    FaceShape? face;
    try {
      final (faces, light) = await widget.study(widget.photo);
      face = faces.firstOrNull;
      checks = checkPhoto(faces, light, Size(widget.photo.width.toDouble(), widget.photo.height.toDouble()));
    } catch (_) {
      checks = const [(title: 'The face could not be checked', good: false, tip: 'You can go on, and place the photo yourself.')];
    }
    await seen;
    if (!mounted) return;
    _scan.stop();
    setState(() {
      _face = face;
      _checks = checks;
    });
  }

  @override
  void dispose() {
    _scan.dispose();
    if (!_used) widget.photo.dispose();
    super.dispose();
  }

  void _go() {
    _used = true;
    Navigator.of(context).pop(Portrait(widget.photo, face: _face));
  }

  @override
  Widget build(BuildContext context) {
    final checks = _checks, good = checks?.every((c) => c.good) ?? false;
    final photo = widget.photo;
    return AppScaffold(
      appBar: AppBar(title: const Text('Checking your photo')),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              flex: 5,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: photo.width / photo.height,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: CustomPaint(
                        foregroundPainter: _ScanPainter(
                          _scan,
                          Size(photo.width.toDouble(), photo.height.toDouble()),
                          _face,
                          busy: checks == null,
                          good: good,
                        ),
                        child: RawImage(image: photo, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              flex: 4,
              child: checks == null
                  ? const Center(
                      child: Text(
                        'Looking at the face and the light…\nThis happens on your phone. The photo isn’t sent anywhere.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      children: [for (final check in checks) _CheckRow(check)],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Try another'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: checks == null ? null : _go,
                      child: Text(checks == null || good ? 'Continue' : 'Use it anyway'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow(this.check);

  final PhotoCheck check;

  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: check.good
            ? const Icon(Icons.check_circle, color: Color(0xFF16A34A))
            : Icon(Icons.error_outline, color: premiumText(context)),
        title: Text(check.title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: check.tip.isEmpty ? null : Text(check.tip),
      );
}

/// A line of light that goes up and down, and then a frame around the face.
class _ScanPainter extends CustomPainter {
  _ScanPainter(this.scan, this.photo, this.face, {required this.busy, required this.good}) : super(repaint: scan);

  final Animation<double> scan;
  final Size photo;
  final FaceShape? face;
  final bool busy, good;

  @override
  void paint(Canvas canvas, Size size) {
    if (busy) {
      final y = size.height * Curves.easeInOut.transform(scan.value);
      final glow = Rect.fromLTWH(0, y - 46, size.width, 92);
      canvas
        ..drawRect(
          glow,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x0000C8F5), Color(0x5500C8F5), Color(0x0000C8F5)],
            ).createShader(glow),
        )
        ..drawRect(Rect.fromLTWH(0, y - 1.2, size.width, 2.4), Paint()..color = Brand.glowCyan);
      return;
    }
    final found = face;
    if (found == null) return;
    final scale = size.width / photo.width, head = found.place;
    // Around the whole head, leaning along with it.
    canvas
      ..save()
      ..translate(head.chinX * scale, head.chinY * scale)
      ..rotate(head.lean);
    final high = head.size * scale;
    final area = Rect.fromLTRB(-high * 0.45, -high * 1.08, high * 0.45, high * 0.08);
    final corner = high * 0.2, round = high * 0.09;
    final frame = Path();
    for (final (x, y, dx, dy) in [
      (area.left, area.top, 1, 1),
      (area.right, area.top, -1, 1),
      (area.right, area.bottom, -1, -1),
      (area.left, area.bottom, 1, -1),
    ]) {
      frame
        ..moveTo(x, y + dy * corner)
        ..lineTo(x, y + dy * round)
        ..quadraticBezierTo(x, y, x + dx * round, y)
        ..lineTo(x + dx * corner, y);
    }
    for (final (width, color) in [
      (math.max(5.0, high * 0.022), const Color(0x55000000)),
      (math.max(3.0, high * 0.014), good ? const Color(0xFF4ADE80) : Brand.beam),
    ]) {
      canvas.drawPath(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = width
          ..color = color,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ScanPainter old) => old.busy != busy || old.face != face || old.good != good;
}
