import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/introduction_picture.dart';
import '../widgets/wordmark.dart';

const _seenKey = 'scandoc.introductionSeen';

/// Whether to show the introduction before the home page. [used] is for people
/// who already have documents or an account here, from before it existed.
bool needsIntroduction(SharedPreferences prefs, {required bool used}) => !used && !(prefs.getBool(_seenKey) ?? false);

const _pages = [
  (
    title: 'Your phone is a scanner now',
    text: 'Point it at any page. ScanDoc finds the edges, straightens it and makes it clear.',
    time: Duration(milliseconds: 3400),
  ),
  (
    title: 'Sign without printing',
    text: 'Your finger is the pen. Highlight, write and sign, then share it as a PDF.',
    time: Duration(milliseconds: 2600),
  ),
  (
    title: 'Private stays private',
    text: 'Your scans stay on your phone, and you can lock them with a password. You don’t even need an account.',
    time: Duration(milliseconds: 1500),
  ),
];

/// Three pages that show what ScanDoc is for. One sheet of paper stays in sight
/// all the time: it is scanned, then signed, then locked.
class IntroductionScreen extends StatefulWidget {
  const IntroductionScreen({super.key, this.next});

  /// Takes the place of the introduction when it is over. Without it, this goes
  /// back to where it was opened.
  final Widget? next;

  @override
  State<IntroductionScreen> createState() => _IntroductionScreenState();
}

class _IntroductionScreenState extends State<IntroductionScreen> with TickerProviderStateMixin {
  final _swipe = PageController();
  late final _parts = [for (final page in _pages) AnimationController(vsync: this, duration: page.time)];
  int _page = 0;

  bool get _last => _page == _pages.length - 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _play();
  }

  @override
  void dispose() {
    _swipe.dispose();
    for (final part in _parts) {
      part.dispose();
    }
    super.dispose();
  }

  /// Each part plays once, when its page is first seen.
  void _play() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _parts[_page].value = 1;
    } else if (_parts[_page].isDismissed) {
      _parts[_page].forward();
    }
  }

  void _go(int page) {
    if (MediaQuery.disableAnimationsOf(context)) return _swipe.jumpToPage(page);
    _swipe.animateToPage(page, duration: const Duration(milliseconds: 420), curve: Curves.easeInOutCubic);
  }

  Future<void> _finish() async {
    final navigator = Navigator.of(context), next = widget.next;
    if (next == null) return navigator.pop();
    // The next start goes to the home page, also if saving this takes a moment.
    SharedPreferences.getInstance().then((prefs) => prefs.setBool(_seenKey, true)).ignore();
    await navigator.pushReplacement(PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 360),
      pageBuilder: (_, _, _) => next,
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    ));
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _page == 0,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _go(_page - 1);
        },
        // Dark for everyone, like the opening before it.
        child: Theme(
          data: darkTheme,
          child: AppScaffold(
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 12, 0),
                    child: SizedBox(
                      height: 48,
                      child: Row(
                        children: [
                          const Expanded(child: Wordmark(size: 23)),
                          if (!_last) TextButton(onPressed: _finish, child: const Text('Skip')),
                        ],
                      ),
                    ),
                  ),
                  Expanded(child: LayoutBuilder(builder: _story)),
                  _controls(),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _story(BuildContext context, BoxConstraints box) {
    final (width, height) = (box.maxWidth, box.maxHeight);
    final wide = width > height * 1.15, tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final usual = DefaultTextStyle.of(context).style, letters = MediaQuery.textScalerOf(context);
    final words = _Words(
      title: usual.merge(darkTheme.textTheme.headlineMedium).copyWith(
            fontSize: tablet ? 40 : (wide ? 26 : 30),
            height: 1.15,
            color: Colors.white,
          ),
      text: usual.copyWith(fontSize: tablet ? 19 : 16, height: 1.45, color: darkTheme.colorScheme.onSurfaceVariant),
      // A title is large already, also for people who need large letters.
      titleLetters: letters.clamp(maxScaleFactor: 1.3),
      letters: letters,
      align: wide ? TextAlign.start : TextAlign.center,
    );

    // The words get the room they need, and the picture the rest.
    const side = 28.0;
    final left = wide ? math.min(width * 0.5, height + 40) : 0.0;
    final most = math.min(tablet ? 560.0 : 440.0, width - left - 2 * side);
    final top = wide ? 0.0 : (height - words.heightAt(most) - 16).clamp(height * 0.25, height * 0.68);
    return Stack(
      children: [
        Positioned(
          left: 0,
          top: 0,
          width: wide ? left : width,
          height: wide ? height : top,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: IntroductionPicture(swipe: _swipe, scan: _parts[0], sign: _parts[1], lock: _parts[2]),
            ),
          ),
        ),
        // On top, so that people can swipe anywhere.
        PageView(
          controller: _swipe,
          onPageChanged: (page) {
            setState(() => _page = page);
            _play();
          },
          children: [
            for (final page in _pages)
              Padding(
                padding: EdgeInsets.only(left: left, top: top),
                child: Align(
                  alignment: wide ? Alignment.centerLeft : Alignment.topCenter,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: side, vertical: 8),
                    child: SizedBox(width: most, child: words.of(page.title, page.text)),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _controls() => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          children: [
            Semantics(
              label: 'Page ${_page + 1} of ${_pages.length}',
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < _pages.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOut,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: i == _page ? 26 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == _page ? Brand.scanCyan : Colors.white24,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: MediaQuery.sizeOf(context).height < 420 ? 12 : 20),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: FilledButton(
                onPressed: _last ? _finish : () => _go(_page + 1),
                child: Text(!_last ? 'Next' : (widget.next == null ? 'Done' : 'Get started')),
              ),
            ),
          ],
        ),
      );
}

/// How the words of a page look.
class _Words {
  const _Words({
    required this.title,
    required this.text,
    required this.titleLetters,
    required this.letters,
    required this.align,
  });

  final TextStyle title, text;
  final TextScaler titleLetters, letters;
  final TextAlign align;

  static const _between = 12.0;

  Widget of(String title, String text) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, textAlign: align, style: this.title, textScaler: titleLetters),
          const SizedBox(height: _between),
          Text(text, textAlign: align, style: this.text, textScaler: letters),
        ],
      );

  /// The height of the longest page, so that the picture stays in one place.
  double heightAt(double width) {
    double height(String words, TextStyle style, TextScaler letters) {
      final painter = TextPainter(
        text: TextSpan(text: words, style: style),
        textDirection: TextDirection.ltr,
        textScaler: letters,
      )..layout(maxWidth: width);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    return [
      for (final page in _pages) height(page.title, title, titleLetters) + _between + height(page.text, text, letters),
    ].reduce(math.max);
  }
}
