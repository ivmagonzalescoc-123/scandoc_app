import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/documents_store.dart';

/// The chosen corners, or null corners for the whole image.
typedef CropResult = ({List<double>? corners});

const _full = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0];

/// Lets the user drag the four corners of the paper on the original scan.
/// Pops with a [CropResult], or null if cancelled.
class CropScreen extends StatefulWidget {
  const CropScreen({super.key, required this.page});

  final ScanPage page;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  late List<double> _corners = [...?widget.page.edits.corners];
  (int, int)? _size;
  bool _detecting = false;
  int? _dragging;

  @override
  void initState() {
    super.initState();
    final suggest = _corners.isEmpty;
    if (suggest) _corners = [..._full];
    _load();
    if (suggest) _detect(quiet: true);
  }

  Future<void> _load() async {
    final size = await context.read<DocumentsStore>().storage.imageSize(widget.page.original);
    if (mounted) setState(() => _size = size);
  }

  Future<void> _detect({bool quiet = false}) async {
    setState(() => _detecting = true);
    List<double>? found;
    try {
      found = await context.read<DocumentsStore>().detectCorners(widget.page);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _detecting = false;
      // Don't move corners the user has started to drag.
      if (found != null && _dragging == null && (!quiet || _isFull)) _corners = found;
    });
    if (found == null && !quiet) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('No clear paper edges found. Drag the corners instead.')));
    }
  }

  bool get _isFull {
    for (var i = 0; i < 8; i++) {
      if ((_corners[i] - _full[i]).abs() > 0.002) return false;
    }
    return true;
  }

  /// The corners must keep going round in order, or the page would be folded.
  bool get _valid {
    for (var i = 0; i < 4; i++) {
      double at(int corner, int axis) => _corners[(corner % 4) * 2 + axis];
      final ux = at(i + 1, 0) - at(i, 0), uy = at(i + 1, 1) - at(i, 1);
      final vx = at(i + 2, 0) - at(i + 1, 0), vy = at(i + 2, 1) - at(i + 1, 1);
      if (ux * vy - uy * vx <= 0.002) return false;
    }
    return true;
  }

  void _start(Offset at, Size box) {
    var best = 0;
    var distance = double.infinity;
    for (var i = 0; i < 4; i++) {
      final d = (Offset(_corners[i * 2] * box.width, _corners[i * 2 + 1] * box.height) - at).distance;
      if (d < distance) {
        distance = d;
        best = i;
      }
    }
    setState(() => _dragging = best);
  }

  void _move(Offset delta, Size box) {
    final i = _dragging;
    if (i == null) return;
    setState(() {
      _corners = [..._corners];
      _corners[i * 2] = (_corners[i * 2] + delta.dx / box.width).clamp(0.0, 1.0);
      _corners[i * 2 + 1] = (_corners[i * 2 + 1] + delta.dy / box.height).clamp(0.0, 1.0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = _size;
    return Theme(
      data: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2563EB), brightness: Brightness.dark),
        useMaterial3: true,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          title: const Text('Crop'),
          actions: [
            TextButton(
              onPressed: _valid
                  ? () => Navigator.of(context).pop<CropResult>((corners: _isFull ? null : _corners))
                  : null,
              child: const Text('Apply'),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: size == null ? const Center(child: CircularProgressIndicator()) : _editor(size),
              ),
            ),
            SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(child: TextButton.icon(
                    onPressed: _detecting ? null : _detect,
                    icon: _detecting
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.document_scanner),
                    label: const Text('Find edges'),
                  )),
                  Expanded(child: TextButton.icon(
                    onPressed: () => setState(() => _corners = [..._full]),
                    icon: const Icon(Icons.fullscreen),
                    label: const Text('Whole image'),
                  )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _editor((int, int) size) {
    final turns = widget.page.rotation ~/ 90;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Work in the image's own direction; RotatedBox turns drags to match.
        final sideways = turns.isOdd;
        final maxW = sideways ? constraints.maxHeight : constraints.maxWidth;
        final maxH = sideways ? constraints.maxWidth : constraints.maxHeight;
        final scale = math.min(maxW / size.$1, maxH / size.$2);
        final box = Size(size.$1 * scale, size.$2 * scale);
        return Center(
          child: RotatedBox(
            quarterTurns: turns,
            child: GestureDetector(
              onPanStart: (d) => _start(d.localPosition, box),
              onPanUpdate: (d) => _move(d.delta, box),
              onPanEnd: (_) => setState(() => _dragging = null),
              child: SizedBox.fromSize(
                size: box,
                child: CustomPaint(
                  foregroundPainter: _CropPainter(_corners, _dragging, _valid),
                  child: Image.file(
                    context.read<DocumentsStore>().storage.resolve(widget.page.original),
                    fit: BoxFit.fill,
                    cacheWidth: math.max(1, (box.width * MediaQuery.devicePixelRatioOf(context)).round()),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.corners, this.dragging, this.valid);

  final List<double> corners;
  final int? dragging;
  final bool valid;

  @override
  void paint(Canvas canvas, Size size) {
    final points = [
      for (var i = 0; i < 4; i++) Offset(corners[i * 2] * size.width, corners[i * 2 + 1] * size.height),
    ];
    final area = Path()..addPolygon(points, true);
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), area),
      Paint()..color = const Color(0x99000000),
    );
    final color = valid ? const Color(0xFF5B8CFF) : const Color(0xFFEF4444);
    canvas.drawPath(
      area,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = color,
    );
    for (var i = 0; i < 4; i++) {
      final r = dragging == i ? 16.0 : 11.0;
      canvas.drawCircle(points[i], r, Paint()..color = Colors.white);
      canvas.drawCircle(points[i], r - 3, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.corners != corners || old.dragging != dragging || old.valid != valid;
}
