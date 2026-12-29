import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The moving picture on the home page: a sheet of paper is scanned, joined by
/// more pages, and becomes the icon of the app. It is drawn by
/// `design/home-clip`, and `design/convert_clip.py` makes its files.
///
/// It must never slow the app down:
/// - Each picture is decoded beside the app's own work, which doesn't wait for it.
/// - Between two pictures nothing is drawn at all.
/// - It stands still while someone scrolls, while another tab, page or window is
///   open, when it is out of sight, and while ScanDoc is in the background.
/// - It plays [_plays] times. After that it is a picture like any other.
/// - A phone that can't keep up, or has animations turned off, shows that picture.
class HomeClip extends StatefulWidget {
  const HomeClip({super.key, this.heading = true, this.open = _openAsset});

  /// Whether the first picture has the heading of the card beside it.
  final bool heading;

  @visibleForTesting
  final Future<ui.Codec> Function({required bool large}) open;

  /// The small one is for screens that can't show more, and takes them half the work.
  static Future<ui.Codec> _openAsset({required bool large}) async {
    final buffer = await rootBundle.loadBuffer('assets/home/${large ? 'scan' : 'scan_small'}.webp');
    return ui.instantiateImageCodecFromBuffer(buffer);
  }

  @override
  State<HomeClip> createState() => _HomeClipState();
}

/// What the app writes beside the picture, from and to a time in milliseconds.
/// They are the times in `design/home-clip/scene.html`.
class _Words {
  const _Words(this.from, this.to, this.title, [this.text]);

  final int from, to;
  final String title;
  final String? text;
}

const _heading = _Words(0, 330, 'Put a page\nin view', 'ScanDoc finds the edges and straightens it.');
const _script = [
  _heading,
  _Words(700, 1900, 'Find the\nedges', 'At any angle, all by itself'),
  _Words(2450, 4250, 'Scan in\nseconds', 'Sharp, straight and ready to use'),
  _Words(4800, 6700, 'Add more\npages', 'Or stop at one. It’s up to you.'),
  _Words(7250, 8800, 'Done!', 'Saved on your phone'),
  _Words(9700, 11250, 'Scan it. Share it.'),
];

/// The clip ends as it began, so the heading is back before it starts again.
const _headingBack = 11950;

class _HomeClipState extends State<HomeClip> {
  static const _plays = 3;

  /// How long the first picture stays before the first play, and before the next.
  static const _before = Duration(milliseconds: 2400), _between = Duration(seconds: 5);

  /// How long it waits to go on after a pause.
  static const _pause = Duration(milliseconds: 250);

  /// The timer ends this much before a picture is due, so that the picture is
  /// ready for the screen's next turn and not the one after it.
  static const _early = Duration(milliseconds: 8);

  /// This phone couldn't keep up. It isn't asked again until ScanDoc starts again.
  static bool _tooSlow = false;

  final _picture = ValueNotifier<ui.Image?>(null);
  final _words = ValueNotifier<_Words?>(_heading);
  late final AppLifecycleListener _lifecycle;
  ScrollPosition? _scroll;

  ui.Codec? _codec;
  ui.FrameInfo? _next;
  Timer? _timer;
  bool _running = false, _decoding = false, _due = false;
  bool _still = false, _onTop = true, _awake = true, _done = false;

  /// The number and time of the next picture, and which play this is.
  int _index = 0, _at = 0, _play = 0;

  /// Rises with every picture that came too late, and falls with every other.
  int _late = 0;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _awake = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      // Whoever comes back to ScanDoc can see it again.
      onShow: () {
        _done = false;
        _play = math.min(_play, 1);
      },
      onStateChange: (state) {
        _awake = state == AppLifecycleState.resumed;
        _update();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _onTop = Visibility.of(context) && (ModalRoute.isCurrentOf(context) ?? true);
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.isScrollingNotifier.removeListener(_update);
      _scroll = scroll?..isScrollingNotifier.addListener(_update);
    }
    _update();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _scroll?.isScrollingNotifier.removeListener(_update);
    _free();
    _picture.dispose();
    _words.dispose();
    super.dispose();
  }

  /// Goes on or pauses, whenever something changed that matters for it.
  void _update() {
    final scrolling = _scroll?.isScrollingNotifier.value ?? false;
    final run = !_still && !_tooSlow && !_done && _onTop && _awake && !scrolling;
    if (run == _running) return;
    _running = run;
    _timer?.cancel();
    if (run) _timer = Timer(_index <= 1 ? _before : _pause, _advance);
  }

  bool get _inSight {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final middle = box.localToGlobal(box.size.center(Offset.zero)).dy;
    return middle > 0 && middle < MediaQuery.sizeOf(context).height;
  }

  /// Shows the next picture, and has the one after it decoded meanwhile.
  void _advance() {
    if (!_running) return;
    // Scrolling back to it starts it again.
    if (!_inSight) {
      _running = false;
      return;
    }
    final next = _next;
    if (next == null) {
      _due = true;
      _decode();
      return;
    }
    _due = false;
    _next = null;
    final before = _picture.value;
    _picture.value = next.image;
    before?.dispose();
    _words.value = _at >= _headingBack ? _heading : _script.where((w) => _at >= w.from && _at < w.to).firstOrNull;

    var wait = next.duration;
    if (_index == 0) {
      if (_play == _plays) return _finish();
      if (_play++ > 0) wait = _between;
    }
    _at += next.duration.inMilliseconds;
    if (++_index == _codec!.frameCount) _index = _at = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_running) return;
      _timer?.cancel();
      _timer = Timer(wait - _early, _advance);
    });
    _decode();
  }

  Future<void> _decode() async {
    if (_decoding || _next != null) return;
    _decoding = true;
    ui.FrameInfo? next;
    final watch = Stopwatch()..start();
    try {
      _codec ??= await widget.open(large: _large);
      if (mounted) next = await _codec!.getNextFrame();
    } catch (_) {
      _tooSlow = true;
    }
    _decoding = false;
    if (!mounted) {
      next?.image.dispose();
      return _free();
    }
    // The first one had to open the file too.
    if (_index > 1) _late = math.max(0, _late + (watch.elapsedMilliseconds > 33 ? 1 : -1));
    if (_late > 12) _tooSlow = true;
    _next = next;
    if (_tooSlow) return _finish();
    if (_due) _advance();
  }

  bool get _large => context.size!.width * MediaQuery.devicePixelRatioOf(context) > 720;

  /// Back to the first picture, to stay there.
  void _finish() {
    _running = false;
    _done = true;
    _index = _at = _play = 0;
    _words.value = _heading;
    _free();
    _picture.value = null;
  }

  void _free() {
    _timer?.cancel();
    _due = false;
    _picture.value?.dispose();
    _next?.image.dispose();
    _next = null;
    _codec?.dispose();
    _codec = null;
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 16 / 9,
        child: ExcludeSemantics(
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ValueListenableBuilder(
                  valueListenable: _picture,
                  builder: (_, image, first) => Stack(
                    fit: StackFit.expand,
                    children: [
                      Offstage(offstage: image != null, child: first),
                      if (image != null) RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                    ],
                  ),
                  child: Image.asset('assets/home/still.webp', fit: BoxFit.fill, gaplessPlayback: true),
                ),
                ValueListenableBuilder(
                  valueListenable: _words,
                  builder: (_, words, _) => AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    child: words == null || (!widget.heading && words == _heading)
                        ? const SizedBox.expand()
                        : _Caption(words, key: ObjectKey(words)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Written in the part of the picture that is empty at that time. Everything
/// grows with the picture, so the lines break at the same places on any phone.
class _Caption extends StatelessWidget {
  const _Caption(this.words, {super.key});

  final _Words words;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final (width, height, unit) = (box.maxWidth, box.maxHeight, box.maxWidth / 328);
          // Only a little larger with the phone's large text: there is no more room.
          final scale = unit * math.min(MediaQuery.textScalerOf(context).scale(10) / 10, 1.12);
          final text = words.text;
          final title = Text(
            words.title,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              color: Colors.white,
              fontSize: (text == null ? 17 : 21) * scale,
              fontWeight: FontWeight.w800,
              height: 1.12,
              letterSpacing: -0.4 * scale,
            ),
          );
          // Under the logo.
          if (text == null) return Padding(padding: EdgeInsets.only(top: height * 0.75), child: Center(child: title));
          final heading = words == _heading;
          final left = width * (heading ? 0.475 : 0.6), right = 12 * unit;
          return Padding(
            padding: EdgeInsets.fromLTRB(left, height * 0.06, right, height * 0.1),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: width - left - right,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title,
                    SizedBox(height: 6 * unit),
                    Text(
                      text,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(color: Colors.white, fontSize: 12.5 * scale, height: 1.3),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
}
