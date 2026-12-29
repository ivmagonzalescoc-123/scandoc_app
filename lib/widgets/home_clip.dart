import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The moving picture on the home page: a sheet of paper is scanned, joined by
/// more pages, and becomes the icon of the app. It is drawn by
/// `design/home-clip`, and `design/convert_clip.py` makes its files.
///
/// It loops for as long as someone looks at it, and must never slow the app down:
/// - Each picture is decoded beside the app's own work, which doesn't wait for it.
///   Some are ready ahead of time, for when the phone is busy.
/// - Between two pictures nothing is drawn at all.
/// - It stands still while someone scrolls, while another tab, page or window is
///   open, when it is out of sight, and while ScanDoc is in the background.
/// - A phone that can't open the large pictures fast enough gets the small ones. One
///   that can't do that either, or has animations turned off, shows a picture.
///
/// A picture that comes too late is waited for. It never stops halfway.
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

/// A decoded picture, and when it is shown: in the clip, and since the clip started.
class _Ready {
  const _Ready(this.image, {required this.index, required this.inClip, required this.at, required this.until});

  final ui.Image image;
  final int index, inClip, at, until;
}

class _HomeClipState extends State<HomeClip> {
  /// When it opens its file, so that the app has started by then, and when it plays.
  static const _warmUp = Duration(milliseconds: 700), _before = Duration(milliseconds: 900);

  /// How long the first picture stays before the next round, in milliseconds.
  static const _between = 2200;

  /// How long it waits to go on after a pause.
  static const _pause = Duration(milliseconds: 250);

  /// The timer ends this much before a picture is due, so that the picture is
  /// ready for the screen's next turn and not the one after it.
  static const _early = 8;

  /// How many pictures are ready ahead of time, which is at most 16 MB, and how many
  /// it takes to go on after waiting for one.
  static const _most = 8, _enough = 5;

  /// How many milliseconds a picture may take. Each is shown for 33.
  static const _largeLimit = 20, _smallLimit = 45;

  /// This phone couldn't keep up with the large pictures, or not with any. It isn't
  /// asked again until ScanDoc starts again.
  static bool _small = false, _tooSlow = false;

  final _picture = ValueNotifier<ui.Image?>(null);
  final _words = ValueNotifier<_Words?>(_heading);
  late final AppLifecycleListener _lifecycle;
  ScrollPosition? _scroll;
  Timer? _timer;
  bool _still = false, _onTop = true, _awake = true;
  bool _running = false;

  ui.Codec? _codec;
  final _ready = <_Ready>[];
  bool _filling = false;

  /// Rises when everything is thrown away, so that a picture that was still being
  /// decoded isn't used anymore.
  int _round = 0;

  /// The number and times of the picture that is decoded next.
  int _index = 0, _inClip = 0, _at = 0;

  /// How long the first ones took. Null when that is known well enough.
  List<int>? _took = [];

  /// Whether the next picture wasn't ready, and how often that happened this round.
  bool _waiting = false;
  int _waits = 0;

  /// The time of the screen at which the clip started. Null after a pause.
  int? _start;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _awake = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      // Android closes apps in the background that keep much memory.
      onHide: _rewind,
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
    _running = false;
    _lifecycle.dispose();
    _scroll?.isScrollingNotifier.removeListener(_update);
    _free();
    _picture.value?.dispose();
    _picture.dispose();
    _words.dispose();
    super.dispose();
  }

  /// Goes on or pauses, whenever something changed that matters for it.
  void _update() {
    final scrolling = _scroll?.isScrollingNotifier.value ?? false;
    final run = !_still && !_tooSlow && _onTop && _awake && !scrolling;
    if (run == _running) return;
    _running = run;
    _timer?.cancel();
    if (!run) return;
    if (_codec != null) {
      _timer = Timer(_pause, _go);
      return;
    }
    _timer = Timer(_warmUp, () {
      _fill();
      _timer = Timer(_before, _go);
    });
  }

  bool get _inSight {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final middle = box.localToGlobal(box.size.center(Offset.zero)).dy;
    return middle > 0 && middle < MediaQuery.sizeOf(context).height;
  }

  /// Starts, or goes on after a pause, once some pictures are ready.
  void _go() {
    if (!_running) return;
    // Scrolling back to it starts it again.
    if (!_inSight) {
      _running = false;
      return;
    }
    _start = null;
    _waiting = _ready.length < _enough;
    _fill();
    if (!_waiting) _show();
  }

  /// Shows the next picture.
  void _show() {
    if (!_running) return;
    if (!_inSight) {
      _running = false;
      return;
    }
    if (_ready.isEmpty) {
      // The last one stays until some are ready again.
      _waits++;
      _waiting = true;
      _fill();
      return;
    }
    final next = _ready.removeAt(0), old = _picture.value;
    if (next.index == 0 && _slowRound()) return next.image.dispose();
    _picture.value = next.image;
    old?.dispose();
    _words.value =
        next.inClip >= _headingBack ? _heading : _script.where((w) => next.inClip >= w.from && next.inClip < w.to).firstOrNull;
    WidgetsBinding.instance.addPostFrameCallback((screen) {
      if (!mounted || !_running) return;
      final now = screen.inMilliseconds;
      // A little late is made up for. After more than that, it goes on from here.
      if (_start == null || now - _start! - next.at > 150) _start = now - next.at;
      _timer?.cancel();
      _timer = Timer(Duration(milliseconds: math.max(0, next.until - (now - _start!) - _early)), _show);
    });
    _fill();
  }

  /// After a round that had to wait often, the next one starts with the small
  /// pictures, or not at all. That is only decided at the start, where nobody sees it.
  bool _slowRound() {
    final slow = _waits > (_usesSmall ? 8 : 2);
    _waits = 0;
    if (!slow) return false;
    _giveUp();
    return true;
  }

  void _giveUp() {
    _usesSmall ? _tooSlow = true : _small = true;
    _rewind();
    _running = false;
    _update();
  }

  bool get _usesSmall => _small || context.size!.width * MediaQuery.devicePixelRatioOf(context) <= 720;

  /// Decodes the next pictures, one after the other, until enough are ready.
  Future<void> _fill() async {
    if (_filling || !_running) return;
    _filling = true;
    final round = _round;
    try {
      while (_running && _ready.length < _most) {
        final codec = _codec ?? await widget.open(large: !_usesSmall);
        if (!mounted || round != _round) {
          codec.dispose();
          return;
        }
        // The first one had to open the file too.
        final counts = _codec != null;
        _codec = codec;
        final watch = Stopwatch()..start();
        final frame = await codec.getNextFrame();
        if (!mounted || round != _round) {
          frame.image.dispose();
          return;
        }
        final shown = _index == 0 && _at > 0 ? _between : frame.duration.inMilliseconds;
        _ready.add(_Ready(frame.image, index: _index, inClip: _inClip, at: _at, until: _at + shown));
        _at += shown;
        _inClip += frame.duration.inMilliseconds;
        if (++_index == codec.frameCount) _index = _inClip = 0;
        if (counts && _tooLong(watch.elapsedMilliseconds)) return _giveUp();
        if (_waiting && _ready.length >= _enough) {
          _waiting = false;
          _start = null;
          _timer?.cancel();
          _show();
        }
      }
    } catch (_) {
      // Also when it was freed meanwhile. Else the file can't be opened.
      if (mounted && round == _round) {
        _tooSlow = true;
        _rewind();
        _running = false;
      }
    } finally {
      _filling = false;
      // Everything was thrown away meanwhile, and it may play again already.
      if (mounted && round != _round && _codec == null && _waiting) _fill();
    }
  }

  /// Whether this phone needs too long for a picture, from how long most of the first
  /// ones took. One that is only busy for a moment doesn't count.
  bool _tooLong(int ms) {
    final took = _took;
    if (took == null) return false;
    took.add(ms);
    if (took.length < _enough) return false;
    _took = null;
    return (took..sort())[took.length ~/ 2] > (_usesSmall ? _smallLimit : _largeLimit);
  }

  /// Back to the first picture.
  void _rewind() {
    _free();
    _picture.value?.dispose();
    _picture.value = null;
    _words.value = _heading;
  }

  void _free() {
    _round++;
    _timer?.cancel();
    for (final next in _ready) {
      next.image.dispose();
    }
    _ready.clear();
    _codec?.dispose();
    _codec = null;
    _index = _inClip = _at = _waits = 0;
    _took = [];
    _start = null;
    _waiting = false;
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
                      if (image != null) RawImage(key: const ValueKey('clip'), image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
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
