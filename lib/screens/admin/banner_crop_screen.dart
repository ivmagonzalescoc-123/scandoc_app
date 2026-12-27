import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../services/scanner.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Lets staff choose which part of a photo becomes a banner: it is moved and made
/// larger behind a window that always has the shape of a banner. Pops with the
/// finished JPEG, or null if cancelled.
class BannerCropScreen extends StatefulWidget {
  const BannerCropScreen({super.key, required this.photo});

  /// Stays open until this screen has closed.
  final ui.Image photo;

  @override
  State<BannerCropScreen> createState() => _BannerCropScreenState();
}

class _BannerCropScreenState extends State<BannerCropScreen> {
  static const _largest = 5.0;

  /// The middle of the window on the photo, in its pixels.
  late Offset _middle = Offset(widget.photo.width / 2, widget.photo.height / 2);

  /// 1 shows as much of the photo as fits in the window.
  double _zoom = 1;
  double _zoomBefore = 1;

  /// How much of the photo the window shows.
  Size _part(double zoom) {
    final wide = math.min(widget.photo.width.toDouble(), widget.photo.height * bannerSize.aspectRatio) / zoom;
    return Size(wide, wide / bannerSize.aspectRatio);
  }

  Rect get _window => Rect.fromCenter(center: _middle, width: _part(_zoom).width, height: _part(_zoom).height);

  /// Never past the edges of the photo.
  void _show(Offset middle, double zoom) => setState(() {
        _zoom = zoom.clamp(1, _largest);
        final part = _part(_zoom), photo = widget.photo;
        _middle = Offset(
          middle.dx.clamp(part.width / 2, math.max(part.width / 2, photo.width - part.width / 2)),
          middle.dy.clamp(part.height / 2, math.max(part.height / 2, photo.height - part.height / 2)),
        );
      });

  Future<void> _use() async {
    try {
      final picture = await withProgress(context, 'Making the banner…', () => bannerPicture(widget.photo, _window));
      if (mounted) Navigator.pop(context, picture);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not make the banner', '$e');
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: darkTheme,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            title: const Text('Choose the part to show'),
            actions: [TextButton(onPressed: _use, child: const Text('Use'))],
          ),
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final wide = math.min(box.maxWidth - 32, box.maxHeight * 0.8 * bannerSize.aspectRatio);
                      final frame = Rect.fromCenter(
                        center: box.biggest.center(Offset.zero),
                        width: wide,
                        height: wide / bannerSize.aspectRatio,
                      );
                      return Semantics(
                        label: 'The photo behind the window of the banner',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onScaleStart: (_) => _zoomBefore = _zoom,
                          onScaleUpdate: (d) => _show(
                            _middle - d.focalPointDelta * (_window.width / frame.width),
                            _zoomBefore * d.scale,
                          ),
                          child: CustomPaint(size: Size.infinite, painter: _PhotoPainter(widget.photo, _window, frame)),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                  child: Row(
                    children: [
                      const Icon(Icons.photo_size_select_large, size: 20),
                      Expanded(
                        child: Slider(
                          value: _zoom,
                          min: 1,
                          max: _largest,
                          label: 'Size',
                          onChanged: (zoom) => _show(_middle, zoom),
                        ),
                      ),
                      const Icon(Icons.zoom_in),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 0, 24, 20),
                  child: Text(
                    'Drag the photo, and make it larger with two fingers. What is in the window goes on the home page.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class _PhotoPainter extends CustomPainter {
  const _PhotoPainter(this.photo, this.window, this.frame);

  final ui.Image photo;

  /// The part of the photo that is seen inside [frame].
  final Rect window, frame;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = frame.width / window.width;
    final whole = Rect.fromLTWH(
      frame.left - window.left * scale,
      frame.top - window.top * scale,
      photo.width * scale,
      photo.height * scale,
    );
    final shape = RRect.fromRectAndRadius(frame, const Radius.circular(16));
    canvas
      ..clipRect(Offset.zero & size)
      ..drawImageRect(
        photo,
        Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble()),
        whole,
        Paint()..filterQuality = FilterQuality.medium,
      )
      ..drawPath(
        Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRRect(shape)),
        Paint()..color = const Color(0xB3000000),
      )
      ..drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = Brand.beam,
      );
  }

  @override
  bool shouldRepaint(_PhotoPainter old) => old.window != window || old.frame != frame || old.photo != photo;
}
