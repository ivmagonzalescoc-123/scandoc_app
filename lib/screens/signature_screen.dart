import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../services/ink.dart';
import '../services/marks.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

/// The signature, and whether to keep it for the next document.
typedef NewSignature = ({Signature signature, bool save});

const inkColors = [
  (Signature.black, 'Black'),
  (0xFF1D4ED8, 'Blue'),
  (0xFFDC2626, 'Red'),
  (0xFF15803D, 'Green'),
];

/// A place to sign with a finger or a pen, upright or sideways. Everything about
/// the ink can be changed after signing too. Pops with a [NewSignature], or null.
class SignatureScreen extends StatefulWidget {
  const SignatureScreen({super.key});

  @override
  State<SignatureScreen> createState() => _SignatureScreenState();
}

class _SignatureScreenState extends State<SignatureScreen> {
  /// Someone who turned the screen once gets it that way again, until the app
  /// is closed.
  static bool _likesSideways = false;

  List<_Stroke> _strokes = [];
  final List<List<_Stroke>> _undo = [];
  bool _save = true;

  InkLine _line = InkLine.fountain;
  int _color = Signature.black;
  double _size = 0.017, _opacity = 1;

  // The line being drawn. It repaints the paper alone, to keep up with a finger.
  final _drawn = ValueNotifier(0);
  int? _finger;
  Offset _at = Offset.zero;
  Duration _time = Duration.zero;
  double _force = 1;

  /// Pixels in one height of the paper, the measure of all lines.
  double _scale = 1;
  Size _paper = Size.zero;

  /// How the screen was asked to turn, and whether it had the time to do so.
  Orientation? _wanted;
  bool _waited = false;
  Timer? _turning;

  @override
  void initState() {
    super.initState();
    if (_likesSideways) _ask(Orientation.landscape);
  }

  @override
  void dispose() {
    _turning?.cancel();
    _letGo();
    _drawn.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- Turning

  void _ask(Orientation wanted) {
    _wanted = wanted;
    _waited = false;
    _likesSideways = wanted == Orientation.landscape;
    SystemChrome.setPreferredOrientations(
      wanted == Orientation.landscape
          ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : const [DeviceOrientation.portraitUp],
    );
    // Tablets since Android 16 don't turn when an app asks. This screen then
    // turns itself.
    _turning?.cancel();
    _turning = Timer(const Duration(seconds: 1), () => setState(() => _waited = true));
  }

  /// The rest of the app follows the phone again.
  void _letGo() {
    if (_wanted == null) return;
    _wanted = null;
    SystemChrome.setPreferredOrientations(const []);
  }

  // ---------------------------------------------------------------- Signing

  Signature get _signature => Signature(
        strokes: [for (final s in _strokes) s.steadied.$1],
        color: Color(_color).withValues(alpha: _opacity).toARGB32(),
        ink: SignatureInk(line: _line, thickness: _size, forces: [for (final s in _strokes) s.steadied.$2]),
      );

  /// What everything is measured by, so a signature on a tablet looks the same.
  static double _unit(Size paper) => math.max(1, math.min(paper.height, paper.width * 0.75));

  /// Keeps what was signed on the paper when the screen turns.
  void _fit(Size paper) {
    if (paper == _paper) return;
    _paper = paper;
    var scale = _unit(paper);
    for (final s in _strokes) {
      for (var i = 0; i + 1 < s.points.length; i += 2) {
        if (s.points[i] > 0) scale = math.min(scale, paper.width * 0.97 / s.points[i]);
        if (s.points[i + 1] > 0) scale = math.min(scale, paper.height * 0.97 / s.points[i + 1]);
      }
    }
    _scale = scale;
  }

  void _touch(PointerEvent e) {
    final seconds = (e.timeStamp - _time).inMicroseconds / Duration.microsecondsPerSecond;
    final at = e.localPosition / _scale;
    if (seconds > 0) {
      final now = forceAt((at - _at).distance / seconds);
      _force += (now - _force) * (1 - math.exp(-seconds / 0.015));
    }
    _at = at;
    _time = e.timeStamp;
    var force = _force;
    final stylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    if (stylus && e.pressureMax > e.pressureMin) {
      final pressure = ((e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)).clamp(0.0, 1.0);
      force = 0.25 * force + 0.75 * math.pow(pressure, 0.6);
    }
    _strokes.last.add(at, force);
    _drawn.value++;
  }

  void _start(PointerDownEvent e) {
    if (_finger != null) return;
    _finger = e.pointer;
    if (_strokes.isEmpty) _scale = _unit(_paper);
    _at = e.localPosition / _scale;
    _time = e.timeStamp;
    _force = 1;
    setState(() {
      _undo.add(_strokes);
      _strokes = [..._strokes, _Stroke()];
    });
    _touch(e);
  }

  void _end(PointerEvent e) {
    if (e.pointer == _finger) _finger = null;
  }

  void _undoLast() => setState(() {
        _finger = null;
        _strokes = _undo.removeLast();
        _drawn.value++;
      });

  void _clear() => setState(() {
        _finger = null;
        _undo.add(_strokes);
        _strokes = [];
        _drawn.value++;
      });

  void _done() {
    final signature = trimSignature(_signature);
    if (signature != null) {
      _letGo();
      Navigator.pop<NewSignature>(context, (signature: signature, save: _save));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sign on the white paper first')));
    }
  }

  /// Signing close to the edge can look like going back to the phone.
  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    final leave = await confirm(
      context,
      title: 'Leave without this signature?',
      body: 'What you signed will be lost.',
      action: 'Leave',
      cancel: 'Keep signing',
      destructive: true,
    );
    if (!leave || !mounted) return;
    _letGo();
    navigator.pop();
  }

  // ----------------------------------------------------------------- Screen

  @override
  Widget build(BuildContext context) {
    final turnItself = _waited && _wanted != null && MediaQuery.orientationOf(context) != _wanted;
    return PopScope(
      canPop: _strokes.isEmpty,
      onPopInvokedWithResult: (left, _) => left ? _letGo() : _leave(),
      child: AppScaffold(
        body: SafeArea(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: RotatedBox(
              quarterTurns: turnItself ? 1 : 0,
              child: LayoutBuilder(
                builder: (_, box) => box.maxWidth > box.maxHeight ? _sideways(small: box.maxWidth < 680) : _upright(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _upright() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
            child: Row(
              children: [
                const CloseButton(),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'Your signature',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                _turnButton(sideways: false),
              ],
            ),
          ),
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _pad())),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(children: _corrections()),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [for (final line in InkLine.values) Expanded(child: _lineButton(line))]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: _colorButtons(48)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [Expanded(child: _sizeSlider()), Expanded(child: _opacitySlider())]),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: const Text('Save it to use again', style: TextStyle(fontSize: 15)),
            subtitle: const Text('Kept on this phone only'),
            value: _save,
            onChanged: (v) => setState(() => _save = v),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), child: _useButton()),
        ],
      );

  Widget _sideways({required bool small}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
            child: Row(
              children: [
                const CloseButton(),
                // Smaller when large letters leave no room.
                Expanded(
                  flex: 2,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(children: [
                      ..._corrections(small: small),
                      _turnButton(sideways: true, small: small),
                    ]),
                  ),
                ),
                const Expanded(
                  child: Text(
                    'Save it to use again',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(fontSize: 13, height: 1.2),
                  ),
                ),
                Tooltip(
                  message: 'Save it to use again, on this phone only',
                  child: Switch(value: _save, onChanged: (v) => setState(() => _save = v)),
                ),
                const SizedBox(width: 8),
                _useButton(small: true),
              ],
            ),
          ),
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: _pad())),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Row(
              children: [
                ..._colorButtons(small ? 32 : 36),
                const SizedBox(width: 4),
                for (final line in InkLine.values) SizedBox(width: small ? 54 : 62, child: _lineButton(line)),
                Expanded(child: _sizeSlider()),
                Expanded(child: _opacitySlider()),
              ],
            ),
          ),
        ],
      );

  Widget _pad() => Semantics(
        label: 'Sign here with your finger or a pen',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: LayoutBuilder(
            builder: (_, box) {
              _fit(box.biggest);
              return Listener(
                key: const ValueKey('pad'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: _start,
                onPointerMove: (e) => e.pointer == _finger ? _touch(e) : null,
                onPointerUp: _end,
                onPointerCancel: _end,
                child: RepaintBoundary(child: CustomPaint(size: box.biggest, painter: _PadPainter(this))),
              );
            },
          ),
        ),
      );

  /// Only an icon where there is no room for words.
  Widget _button(IconData icon, String label, VoidCallback? onPressed, {String? tooltip, bool small = false}) => small
      ? IconButton(onPressed: onPressed, icon: Icon(icon, size: 22), tooltip: tooltip ?? label)
      : Tooltip(
          message: tooltip ?? '',
          child: TextButton.icon(onPressed: onPressed, icon: Icon(icon, size: 20), label: Text(label)),
        );

  List<Widget> _corrections({bool small = false}) => [
        _button(Icons.undo, 'Undo', _undo.isEmpty ? null : _undoLast, small: small),
        _button(Icons.delete_outline, 'Clear', _strokes.isEmpty ? null : _clear, small: small),
      ];

  Widget _turnButton({required bool sideways, bool small = false}) => _button(
        Icons.screen_rotation_outlined,
        'Turn',
        () => setState(() => _ask(sideways ? Orientation.portrait : Orientation.landscape)),
        tooltip: sideways ? 'Turn the screen upright' : 'Turn the screen sideways, for more room',
        small: small,
      );

  Widget _useButton({bool small = false}) => FilledButton(
        onPressed: _strokes.isEmpty ? null : _done,
        style: small
            ? FilledButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 16),
              )
            : null,
        child: const Text('Use this signature'),
      );

  List<Widget> _colorButtons(double width) => [
        for (final (color, name) in inkColors)
          Semantics(
            button: true,
            selected: color == _color,
            label: name,
            child: InkResponse(
              radius: 22,
              onTap: () => setState(() => _color = color),
              child: SizedBox(
                width: width,
                height: 44,
                child: Center(
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Color(color),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: [
                        if (color == _color)
                          BoxShadow(color: Theme.of(context).colorScheme.primary, spreadRadius: 2.5)
                        else
                          const BoxShadow(color: Colors.black26, spreadRadius: 0.5),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ];

  Widget _lineButton(InkLine line) {
    final scheme = Theme.of(context).colorScheme;
    final selected = line == _line;
    return Semantics(
      button: true,
      selected: selected,
      label: line.label,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _line = line),
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: selected ? scheme.primary.withValues(alpha: 0.14) : null,
            border: Border.all(color: selected ? scheme.primary : Colors.transparent, width: 1.5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CustomPaint(size: const Size(44, 22), painter: _LineSample(line, scheme.onSurface)),
              const SizedBox(height: 2),
              FittedBox(child: Text(line.label, style: const TextStyle(fontSize: 11))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sizeSlider() => _LabeledSlider(
        'Size',
        value: _size,
        min: 0.008,
        max: 0.05,
        onChanged: (v) => setState(() => _size = v),
      );

  Widget _opacitySlider() => _LabeledSlider(
        'Opacity',
        value: _opacity,
        min: 0.2,
        max: 1,
        onChanged: (v) => setState(() => _opacity = v),
      );
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider(this.label, {required this.value, required this.min, required this.max, required this.onChanged});

  final String label;
  final double value, min, max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          SizedBox(
            height: 36,
            child: Semantics(
              label: label,
              child: Slider(
                value: value,
                min: min,
                max: max,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      );
}

/// One line as it was drawn, with its shape kept until something changes.
class _Stroke {
  final List<double> points = [], forces = [];
  (List<double>, List<double>)? _steadied;
  Path? _path;
  (InkLine, double, double)? _pen;

  void add(Offset at, double force) {
    points.addAll([at.dx, at.dy]);
    forces.add(force);
    _steadied = null;
    _path = null;
  }

  (List<double>, List<double>) get steadied => _steadied ??= steady(points, forces);

  Path path(InkLine line, double thickness, double scale) {
    final pen = (line, thickness, scale);
    if (_path != null && _pen == pen) return _path!;
    _pen = pen;
    final (points, forces) = steadied;
    final path = Path();
    addInk(path, points, forces, line, thickness, scale);
    return _path = path;
  }
}

class _PadPainter extends CustomPainter {
  _PadPainter(this.state) : super(repaint: state._drawn);

  final _SignatureScreenState state;

  static const _line = Color(0xFFB4C5D6);

  @override
  void paint(Canvas canvas, Size size) {
    final base = size.height * 0.74;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final line = Paint()
      ..color = _line
      ..strokeWidth = 1.5;
    canvas
      ..drawLine(Offset(24, base), Offset(size.width - 24, base), line)
      ..drawLine(Offset(28, base - 18), Offset(38, base - 8), line)
      ..drawLine(Offset(38, base - 18), Offset(28, base - 8), line);
    if (state._strokes.isEmpty) {
      TextPainter(
        text: const TextSpan(
          text: 'Sign here',
          style: TextStyle(fontFamily: 'Figtree', fontSize: 15, color: Color(0xFF5B7083)),
        ),
        textDirection: TextDirection.ltr,
      )
        ..layout()
        ..paint(canvas, Offset(24, base + 8))
        ..dispose();
      return;
    }
    // All lines as one shape: see-through ink is not darker where they cross.
    final ink = Path();
    for (final stroke in state._strokes) {
      ink.addPath(stroke.path(state._line, state._size, state._scale), Offset.zero);
    }
    canvas.drawPath(ink, Paint()..color = Color(state._color).withValues(alpha: state._opacity));
  }

  @override
  bool shouldRepaint(_PadPainter old) => true;
}

/// A short curl, to show what a pen does.
class _LineSample extends CustomPainter {
  _LineSample(this.line, this.color);

  final InkLine line;
  final Color color;

  static const _curl = [
    0.03, 0.40, 0.14, 0.22, 0.27, 0.07, 0.35, 0.12, 0.31, 0.28, 0.24, 0.41, //
    0.30, 0.45, 0.42, 0.30, 0.54, 0.17, 0.60, 0.22, 0.56, 0.36, 0.63, 0.41, 0.78, 0.30, 0.97, 0.14,
  ];
  static const _forces = [0.4, 0.4, 0.6, 0.85, 0.9, 0.9, 0.7, 0.45, 0.55, 0.85, 0.9, 0.75, 0.45, 0.3];

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    addInk(path, _curl, _forces, line, 0.075, size.width);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_LineSample old) => old.line != line || old.color != color;
}
