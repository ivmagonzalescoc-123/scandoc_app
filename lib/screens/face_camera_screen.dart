import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/device.dart';
import '../services/face.dart';
import '../services/face_camera.dart';
import '../services/id_photo.dart' show takePhoto;
import '../services/scanner.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum _Problem { denied, failed }

/// The camera for ID photos. It says what to do while people look at themselves,
/// and takes the photo by itself once everything is right. Pops with the photo,
/// or null when someone goes back.
class FaceCameraScreen extends StatefulWidget {
  const FaceCameraScreen({super.key, this.front = true, this.open = FaceCamera.open});

  /// Which camera to start with.
  final bool front;

  @visibleForTesting
  final Future<FaceCamera> Function({required bool front}) open;

  @override
  State<FaceCameraScreen> createState() => _FaceCameraScreenState();
}

class _FaceCameraScreenState extends State<FaceCameraScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late bool _front = widget.front;
  FaceCamera? _camera;
  _Problem? _problem;
  int _refused = 0;

  bool _opening = false;

  /// Whether ScanDoc is behind another app, which may need the camera.
  bool _away = false;

  /// Whether someone went to the phone's settings to allow the camera.
  bool _asked = false;

  /// What is shown, null when the phone can't look for a face. [_last] is what it
  /// saw just now.
  FaceAdvice? _advice = FaceAdvice.nobody, _last;
  FaceShape? _before;

  /// People first need a moment to see themselves.
  bool _ready = false;
  Timer? _settle;

  /// Fills while everything is right. It takes the photo when it is full.
  late final _hold = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
    reverseDuration: const Duration(milliseconds: 300),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) _take();
    });
  bool _taking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setPreferredOrientations(const []);
    _settle?.cancel();
    _hold.dispose();
    _camera?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android's question about the camera only makes the app inactive.
    if (state == AppLifecycleState.paused) {
      _away = true;
      _stop();
    } else if (state == AppLifecycleState.resumed && _away) {
      _away = false;
      if (_camera == null && (_problem == null || _asked)) _start();
    }
  }

  Future<void> _start() async {
    if (_opening) return;
    _opening = true;
    _asked = false;
    setState(() => _problem = null);
    try {
      final camera = await widget.open(front: _front);
      if (!mounted || _away) {
        await camera.close();
      } else {
        setState(() {
          _camera = camera;
          _advice = FaceAdvice.nobody;
        });
        _settle = Timer(const Duration(milliseconds: 1500), () => _ready = true);
        unawaited(camera.watch(_see));
      }
    } on CameraDeniedException {
      _refused++;
      if (mounted) setState(() => _problem = _Problem.denied);
    } catch (_) {
      if (mounted) setState(() => _problem = _Problem.failed);
    }
    _opening = false;
    // Someone came back while it was still opening.
    if (mounted && !_away && _camera == null && _problem == null) unawaited(_start());
  }

  void _stop() {
    _settle?.cancel();
    _ready = false;
    _before = _last = null;
    _hold.value = 0;
    _camera?.close();
    if (mounted) setState(() => _camera = null);
  }

  void _turn() {
    _stop();
    _front = !_front;
    _start();
  }

  void _see(FaceSight? sight) {
    if (!mounted || _taking || _camera == null) return;
    if (sight == null) return setState(() => _advice = null);
    final advice = adviseFace(sight.faces, sight.light, sight.size, before: _before);
    _before = sight.faces.firstOrNull;
    // Only what it sees twice, or the words would jump back and forth.
    if (advice == _last && advice != _advice) {
      setState(() => _advice = advice);
      if (advice == FaceAdvice.good) HapticFeedback.selectionClick();
    }
    _last = advice;
    final right = advice == FaceAdvice.good && _ready;
    if (right && _hold.status != AnimationStatus.forward) _hold.forward();
    if (!right && _hold.value > 0 && _hold.status != AnimationStatus.reverse) _hold.reverse();
  }

  Future<void> _take() async {
    final camera = _camera;
    if (camera == null || _taking) return;
    setState(() => _taking = true);
    HapticFeedback.mediumImpact();
    try {
      final photo = await camera.take();
      if (mounted) Navigator.of(context).pop(photo);
    } catch (_) {
      if (!mounted) return;
      _hold.value = 0;
      setState(() => _taking = false);
      showMessage(context, 'The photo could not be taken', 'Please try once more.');
    }
  }

  /// Takes a photo from somewhere else instead.
  Future<void> _useOther(Future<Uint8List?> Function() pick) async {
    try {
      final photo = await pick();
      if (photo != null && mounted) Navigator.of(context).pop(photo);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not open the photo', '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return Theme(
      data: darkTheme,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, title: const Text('ID photo')),
        body: SafeArea(
          top: false,
          child: _problem != null
              ? _trouble(_problem!)
              : Column(
                  children: [
                    SizedBox(height: 64, child: Center(child: _advise())),
                    Expanded(
                      child: Center(
                        child: camera == null
                            ? const CircularProgressIndicator()
                            : ClipRRect(
                                borderRadius: BorderRadius.circular(20),
                                child: camera.preview(
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      RepaintBoundary(
                                        child: CustomPaint(painter: _GuidePainter(_hold, _advice == FaceAdvice.good)),
                                      ),
                                      if (_taking) const _Flash(),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                    ),
                    _buttons(camera),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _advise() {
    final text = _taking
        ? 'Got it!'
        : _camera == null
            ? 'Starting the camera…'
            : _advice?.label ?? 'Tap the button to take the photo';
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: Text(
            text,
            key: ValueKey(text),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: _taking || _advice == FaceAdvice.good ? _green : Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buttons(FaceCamera? camera) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
        child: Row(
          children: [
            Expanded(
              child: Center(
                child: IconButton(
                  tooltip: 'Choose a photo instead',
                  onPressed: _taking ? null : () => _useOther(pickPhoto),
                  icon: const Icon(Icons.photo_library_outlined, size: 28),
                ),
              ),
            ),
            Semantics(
              button: true,
              label: 'Take the photo',
              child: InkResponse(
                radius: 44,
                onTap: camera == null || _taking ? null : _take,
                child: Container(
                  width: 74,
                  height: 74,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: camera == null || _taking ? Colors.white38 : Colors.white,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: camera?.canSwitch ?? false
                    ? IconButton(
                        tooltip: 'Use the other camera',
                        onPressed: _taking ? null : _turn,
                        icon: const Icon(Icons.cameraswitch_outlined, size: 28),
                      )
                    : null,
              ),
            ),
          ],
        ),
      );

  Widget _trouble(_Problem problem) {
    final denied = problem == _Problem.denied;
    // Android asks two times at most. After that, only its settings help.
    final settings = denied && _refused > 1;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            Icon(denied ? Icons.no_photography_outlined : Icons.videocam_off_outlined, size: 56, color: Colors.white70),
            const SizedBox(height: 16),
            Text(
              denied ? 'ScanDoc needs the camera for this' : 'The camera could not be opened',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
            ),
            const SizedBox(height: 10),
            Text(
              !denied
                  ? 'Another app may be using it. Close that app, then try again.'
                  : settings
                      ? 'Tap the button below, then Permissions (or App permissions), then Camera, and allow it.'
                      : 'It is only on while you take an ID photo. What it sees stays on your phone.',
              textAlign: TextAlign.center,
              style: const TextStyle(height: 1.4, color: Colors.white70),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () async {
                if (!settings) return _start();
                _asked = await openAppSettings();
              },
              child: Text(settings ? 'Open the settings' : denied ? 'Allow the camera' : 'Try again'),
            ),
            const SizedBox(height: 8),
            if (!denied)
              TextButton(
                onPressed: () => _useOther(() => takePhoto(selfie: _front)),
                child: const Text('Use the phone’s camera app'),
              ),
            TextButton(onPressed: () => _useOther(pickPhoto), child: const Text('Choose a photo instead')),
          ],
        ),
      ),
    );
  }
}

const _green = Color(0xFF4ADE80);

/// A short white light, so that people see when the photo was taken.
class _Flash extends StatelessWidget {
  const _Flash();

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.95, end: 0),
        duration: const Duration(milliseconds: 450),
        builder: (_, light, _) => ColoredBox(color: Colors.white.withValues(alpha: light)),
      );
}

/// The shape of a person to fit in, with everything around it a bit darker. Its
/// oval fills with a green line before the photo is taken.
class _GuidePainter extends CustomPainter {
  _GuidePainter(this.hold, this.good) : super(repaint: hold);

  final Animation<double> hold;
  final bool good;

  @override
  void paint(Canvas canvas, Size size) {
    final high = size.height, middle = size.width / 2;
    // A bit more room than the head itself takes.
    final head = Rect.fromCenter(
      center: Offset(middle, high * (headGuide.top + headGuide.chin) / 2),
      width: high * 0.32,
      height: high * (headGuide.chin - headGuide.top + 0.05),
    );
    final neck = high * 0.073, shoulder = high * 0.35, below = head.bottom + high * 0.047;
    final body = Path()
      ..moveTo(middle - neck, head.center.dy)
      ..lineTo(middle - neck, below)
      ..cubicTo(middle - neck, below + high * 0.06, middle - shoulder, below + high * 0.02, middle - shoulder, high * 1.02)
      ..lineTo(middle + shoulder, high * 1.02)
      ..cubicTo(middle + shoulder, below + high * 0.02, middle + neck, below + high * 0.06, middle + neck, below)
      ..lineTo(middle + neck, head.center.dy)
      ..close();
    final person = Path.combine(PathOperation.union, Path()..addOval(head), body);
    canvas
      ..drawPath(
        Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), person),
        Paint()..color = const Color(0x8C000000),
      )
      ..drawPath(
        person,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = good ? _green.withValues(alpha: 0.6) : Colors.white70,
      );
    if (hold.value == 0) return;
    canvas.drawArc(
      head,
      -math.pi / 2,
      math.pi * 2 * hold.value,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 6
        ..color = _green,
    );
  }

  @override
  bool shouldRepaint(_GuidePainter old) => old.good != good;
}
