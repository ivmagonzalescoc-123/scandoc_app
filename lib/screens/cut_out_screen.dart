import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/hand_cut.dart';
import '../services/id_photo.dart';
import '../services/pixels.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/segments.dart';

/// Corrects by hand what was cut out of a photo: a brush takes away, brings back,
/// or makes an edge even. With other clothes only the head is corrected, and the
/// clothes stay in front of it. Pops with the new picture, or null.
class CutOutScreen extends StatefulWidget {
  const CutOutScreen({super.key, required this.portrait, required this.look});

  final Portrait portrait;
  final PhotoLook look;

  bool get isDressed => look.attire != null && look.pictures != null;

  @override
  State<CutOutScreen> createState() => _CutOutScreenState();
}

class _CutOutScreenState extends State<CutOutScreen> {
  HandCut? _cut;
  Object? _error;

  CutTool _tool = CutTool.erase;

  /// The size is measured on the screen, so zooming in makes the brush finer.
  double _size = 34, _soft = 0.3, _strength = 1;
  bool _sizing = false, _finishing = false;

  /// What is seen behind the person: a color shows other leftovers than another.
  /// Null stands for nothing.
  late final List<Color?> _grounds = [
    if (!widget.look.isSeeThrough) widget.look.background ?? const Color(0xFFFFFFFF),
    null,
    if (widget.look.isSeeThrough) const Color(0xFFFFFFFF),
    const Color(0xFF101820),
  ];
  int _ground = 0;

  // Where the photo is on the screen, and how large.
  Size _room = Size.zero;
  double _scale = 0, _fit = 1;
  Offset _place = Offset.zero;

  final _fingers = <int, Offset>{};
  CutStroke? _live;
  double _brushed = 0;

  /// Two fingers were down. Then none of them brushes until all are gone.
  bool _zooms = false;

  /// Only the photo is drawn again while a finger moves.
  final _moved = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final portrait = widget.portrait, bare = widget.isDressed;
    try {
      final cut = await HandCut.open(
        portrait.photo,
        portrait.automatic(bare: bare)!,
        bare ? portrait.bare! : portrait.person!,
      );
      if (!mounted) return cut.dispose();
      setState(() => _cut = cut..addListener(_refresh));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    _cut
      ?..removeListener(_refresh)
      ..dispose();
    _moved.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------- Placing

  /// Shows the head and the shoulders, or the whole photo if that is smaller.
  void _start(Size room) {
    if (_scale > 0 && room == _room) return;
    final photo = widget.portrait.size, head = widget.portrait.head;
    _fit = math.min(room.width / photo.width, room.height / photo.height);
    if (_scale > 0) {
      // The screen turned: what was in the middle stays there.
      _place += room.center(Offset.zero) - _room.center(Offset.zero);
      _room = room;
      return;
    }
    _room = room;
    final seen = Rect.fromCenter(
      center: Offset(head.chinX, head.chinY - head.size * 0.25),
      width: head.size * 2.2,
      height: head.size * 2.2,
    ).intersect(Offset.zero & photo);
    _scale = math.max(_fit, math.min(room.width / seen.width, room.height / seen.height));
    _place = room.center(Offset.zero) - seen.center * _scale;
  }

  void _showAll() => setState(() {
        _scale = _fit;
        _place = _room.center(Offset.zero) - widget.portrait.size.center(Offset.zero) * _scale;
      });

  /// Moves and zooms, and never loses the photo.
  void _put(Offset place, double scale) {
    _scale = scale;
    final middle = _room.center(Offset.zero), photo = widget.portrait.size;
    final seen = (middle - place) / scale;
    _place = middle -
        Offset(seen.dx.clamp(0, photo.width).toDouble(), seen.dy.clamp(0, photo.height).toDouble()) * scale;
    _moved.value++;
  }

  Offset _onPhoto(Offset at) => (at - _place) / _scale;

  // ------------------------------------------------------------------ Brushing

  void _down(PointerDownEvent e) {
    if (_finishing) return;
    _fingers[e.pointer] = e.localPosition;
    if (_fingers.length > 1) {
      // The first finger came down to zoom, not to brush.
      if (_live != null && _brushed > 24) _keep();
      _live = null;
      _zooms = true;
    } else if (!_zooms) {
      _brushed = 0;
      _live = CutStroke(_tool, width: _size / _scale, soft: _soft, strength: _strength)..add(_onPhoto(e.localPosition));
    }
    _moved.value++;
  }

  void _move(PointerMoveEvent e) {
    final before = _fingers[e.pointer];
    if (before == null) return;
    if (_zooms) {
      final other = _fingers.entries.where((f) => f.key != e.pointer).firstOrNull?.value;
      _fingers[e.pointer] = e.localPosition;
      if (other == null) return;
      final apart = (before - other).distance, now = (e.localPosition - other).distance;
      final scale = (_scale * (apart < 8 ? 1 : now / apart)).clamp(_fit * 0.8, math.max(_fit * 0.8, 14.0)).toDouble();
      // What is between the fingers stays there.
      final from = _onPhoto((before + other) / 2);
      _put((e.localPosition + other) / 2 - from * scale, scale);
      return;
    }
    _fingers[e.pointer] = e.localPosition;
    _brushed += (e.localPosition - before).distance;
    _live?.add(_onPhoto(e.localPosition));
    _moved.value++;
  }

  void _up(PointerEvent e) {
    if (_fingers.remove(e.pointer) == null) return;
    if (e is PointerUpEvent) _keep();
    _live = null;
    if (_fingers.isEmpty) _zooms = false;
    _moved.value++;
  }

  void _keep() {
    if (_live case final live?) _run(_cut!.add(live));
  }

  /// Shows why something didn't work, such as too little memory.
  Future<void> _run(Future<void> work) async {
    try {
      await work;
    } catch (e) {
      if (mounted) showMessage(context, 'That didn’t work', '$e');
    }
  }

  void _choose(CutTool tool) {
    setState(() => _tool = tool);
    _run(_cut!.evens(tool == CutTool.smooth));
  }

  Future<void> _use() async {
    final navigator = Navigator.of(context);
    setState(() => _finishing = true);
    try {
      final image = await _cut!.finish();
      if (!mounted) return image.dispose();
      navigator.pop(image);
    } catch (e) {
      if (!mounted) return;
      setState(() => _finishing = false);
      showMessage(context, 'Could not keep the changes', '$e');
    }
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    final leave = await confirm(
      context,
      title: 'Leave without these changes?',
      body: 'What you corrected by hand will be lost.',
      action: 'Leave',
      cancel: 'Keep editing',
      destructive: true,
    );
    if (leave && mounted) navigator.pop();
  }

  // -------------------------------------------------------------------- Screen

  bool get _isChanged => _cut?.isChanged ?? false;

  @override
  Widget build(BuildContext context) {
    final cut = _cut;
    return PopScope(
      canPop: !_isChanged || _finishing,
      onPopInvokedWithResult: (left, _) => left ? null : _leave(),
      child: AppScaffold(
        appBar: AppBar(
          title: const Text('Cut out by hand'),
          actions: [
            IconButton(
              onPressed: cut != null && cut.canUndo ? () => _run(cut.undo()) : null,
              icon: const Icon(Icons.undo),
              tooltip: 'Undo',
            ),
            IconButton(
              onPressed: cut != null && cut.canRedo ? () => _run(cut.redo()) : null,
              icon: const Icon(Icons.redo),
              tooltip: 'Redo',
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('$_error', textAlign: TextAlign.center)))
              : cut == null
                  ? const Center(child: CircularProgressIndicator())
                  : MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: _photo(cut))),
                          ..._controls(cut),
                        ],
                      ),
                    ),
        ),
      ),
    );
  }

  Widget _photo(HandCut cut) => ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: LayoutBuilder(
          builder: (_, box) {
            _start(box.biggest);
            return Stack(
              children: [
                Semantics(
                  label: 'The cut-out photo. Brush with one finger, zoom with two.',
                  child: Listener(
                    key: const ValueKey('cut-out'),
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: _down,
                    onPointerMove: _move,
                    onPointerUp: _up,
                    onPointerCancel: _up,
                    child: RepaintBoundary(child: CustomPaint(size: box.biggest, painter: _CutPainter(this, cut))),
                  ),
                ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: Column(
                    children: [
                      _round(Icons.contrast, 'Another color behind the person',
                          () => setState(() => _ground = (_ground + 1) % _grounds.length)),
                      const SizedBox(height: 8),
                      _round(Icons.fit_screen_outlined, 'Show the whole photo', _showAll),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );

  Widget _round(IconData icon, String name, VoidCallback onPressed) => IconButton.filledTonal(
        onPressed: onPressed,
        icon: Icon(icon),
        tooltip: name,
      );

  List<Widget> _controls(HandCut cut) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Segments<CutTool>(
            choices: {for (final tool in CutTool.values) tool: tool.label},
            selected: _tool,
            onChanged: _choose,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Text(
            switch (_tool) {
              CutTool.erase => 'Brush over what should go away. Zoom in with two fingers.',
              CutTool.restore => 'Brush over what should come back. The old photo shows through.',
              CutTool.smooth => 'Brush along an edge to make it smooth and even.',
            },
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: LabeledSlider(
                  'Size',
                  value: _size,
                  min: 6,
                  max: 120,
                  onSliding: (on) => setState(() => _sizing = on),
                  onChanged: (v) => setState(() => _size = v),
                ),
              ),
              Expanded(
                child: LabeledSlider(
                  'Soft edge',
                  value: _soft,
                  min: 0,
                  max: 1,
                  onSliding: (on) => setState(() => _sizing = on),
                  onChanged: (v) => setState(() => _soft = v),
                ),
              ),
              Expanded(
                child: LabeledSlider(
                  'Opacity',
                  value: _strength,
                  min: 0.1,
                  max: 1,
                  onSliding: (on) => setState(() => _sizing = on),
                  onChanged: (v) => setState(() => _strength = v),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _finishing ? null : () => _run(cut.startAgain()),
                  child: const Text('Start again'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _isChanged && !_finishing ? _use : null,
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ];
}

class _CutPainter extends CustomPainter {
  _CutPainter(this.screen, this.cut) : super(repaint: screen._moved);

  final _CutOutScreenState screen;
  final HandCut cut;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.clipRect(area);
    _scene(canvas, area);
    final finger = screen._live == null ? null : screen._fingers.values.firstOrNull;
    if (finger != null) {
      _ring(canvas, finger, screen._size / 2);
      _loupe(canvas, size, finger);
    } else if (screen._sizing) {
      _sample(canvas, area.center);
    }
  }

  void _scene(Canvas canvas, Rect area) {
    final ground = screen._grounds[screen._ground], portrait = screen.widget.portrait, look = screen.widget.look;
    if (ground == null) {
      paintCheckered(canvas, area);
    } else {
      canvas.drawRect(area, Paint()..color = ground);
    }
    canvas
      ..save()
      ..translate(screen._place.dx, screen._place.dy)
      ..scale(screen._scale);
    if (screen._tool == CutTool.restore) {
      canvas.drawImage(portrait.photo, Offset.zero, Paint()
        ..filterQuality = FilterQuality.medium
        ..color = const Color(0x55FFFFFF));
    }
    if (screen.widget.isDressed) {
      final head = portrait.head;
      canvas
        ..translate(head.chinX, head.chinY)
        ..rotate(head.lean)
        ..scale(head.size);
      dress(canvas, look.pictures!, look.fit, () {
        canvas
          ..save()
          ..scale(1 / head.size)
          ..rotate(-head.lean)
          ..translate(-head.chinX, -head.chinY);
        cut.paint(canvas, live: screen._live);
        canvas.restore();
      });
    } else {
      cut.paint(canvas, live: screen._live);
    }
    canvas.restore();
  }

  /// A ring that is seen on light and dark.
  static void _ring(Canvas canvas, Offset at, double radius) {
    final paint = Paint()..style = PaintingStyle.stroke;
    canvas
      ..drawCircle(at, radius, paint
        ..strokeWidth = 3
        ..color = const Color(0x99000000))
      ..drawCircle(at, radius, paint
        ..strokeWidth = 1.4
        ..color = const Color(0xFFFFFFFF));
  }

  /// What the finger covers, twice as large, in a corner away from it.
  void _loupe(Canvas canvas, Size size, Offset finger) {
    const radius = 58.0;
    final left = finger.dx > radius * 2 + 40 || finger.dy > radius * 2 + 60;
    final middle = Offset(left ? radius + 10 : size.width - radius - 10, radius + 10);
    canvas
      ..save()
      ..clipPath(Path()..addOval(Rect.fromCircle(center: middle, radius: radius)))
      ..translate(middle.dx, middle.dy)
      ..scale(2)
      ..translate(-finger.dx, -finger.dy);
    _scene(canvas, Rect.fromCircle(center: finger, radius: radius / 2 + 2));
    _ring(canvas, finger, screen._size / 2);
    canvas
      ..restore()
      ..drawCircle(middle, radius, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color(0xFFFFFFFF))
      ..drawCircle(middle, radius + 2, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x660B1E4A));
  }

  /// How the brush looks, while its sliders move.
  void _sample(Canvas canvas, Offset at) {
    final blur = screen._size * screen._soft * 0.2;
    canvas.drawCircle(
      at,
      screen._size / 2 * (1 - screen._soft * 0.45),
      Paint()
        ..color = Color.fromRGBO(8, 145, 178, screen._strength)
        ..maskFilter = blur < 0.3 ? null : MaskFilter.blur(BlurStyle.normal, blur),
    );
    _ring(canvas, at, screen._size / 2);
  }

  @override
  bool shouldRepaint(_CutPainter old) => true;
}
